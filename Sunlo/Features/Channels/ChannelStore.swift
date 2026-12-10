import Foundation
import Observation

struct Channel: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var avatarURL: String?
    var addedAt: Date
    /// The last refresh where this channel's feed failed (shown as a warning).
    var lastError: String?
}

struct FeedVideo: Codable, Identifiable, Hashable {
    var id: String            // the video ID
    var channelID: String
    var channelTitle: String
    var title: String
    var published: Date
    var durationSeconds: Int?
    var isShort: Bool
    var isNew: Bool

    var thumbnailURL: URL? { URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg") }
    var playItem: PlayItem { PlayItem(videoID: id, title: title, channel: channelTitle) }
}

/// Your channels and their latest videos. Saved on the phone. Only
/// changes when you tap Refresh; refreshing never transcribes anything.
@MainActor
@Observable
final class ChannelStore {
    static let shared = ChannelStore()

    private(set) var channels: [Channel] = []
    /// Every known video (Shorts excluded), newest first.
    private(set) var videos: [FeedVideo] = []
    private(set) var lastRefresh: Date?
    private(set) var isRefreshing = false
    private(set) var refreshDone = 0

    private struct Saved: Codable {
        var channels: [Channel]
        var videos: [FeedVideo]
        var lastRefresh: Date?
    }

    private static var fileURL: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("channels.json")
    }

    private static let perChannelLimit = 30

    private init() {
        if let data = try? Data(contentsOf: Self.fileURL),
           let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            channels = saved.channels
            videos = saved.videos
            lastRefresh = saved.lastRefresh
        }
    }

    var newCount: Int { videos.filter(\.isNew).count }

    func contains(_ channelID: String) -> Bool { channels.contains { $0.id == channelID } }

    // MARK: - Adding and removing

    /// Adds a channel and loads its latest videos (videos from the last
    /// 2 days are marked NEW).
    @discardableResult
    func add(link: String) async throws -> Channel {
        let info = try await ChannelFeed.resolve(link)
        if let existing = channels.first(where: { $0.id == info.id }) { return existing }
        let channel = Channel(id: info.id, title: info.title, avatarURL: info.avatarURL, addedAt: .now)
        channels.append(channel)
        save()
        await load(channel, markNewSince: Date.now.addingTimeInterval(-2 * 24 * 3600))
        save()
        return channel
    }

    func remove(_ channelID: String) {
        channels.removeAll { $0.id == channelID }
        videos.removeAll { $0.channelID == channelID }
        save()
    }

    func markAllSeen() {
        for index in videos.indices { videos[index].isNew = false }
        save()
    }

    // MARK: - Refresh (only when you tap the button)

    func refresh() async {
        guard !isRefreshing, !channels.isEmpty else { return }
        isRefreshing = true
        refreshDone = 0
        defer { isRefreshing = false }

        // What was NEW last time is now seen; new arrivals get the mark.
        for index in videos.indices { videos[index].isNew = false }

        let list = channels
        await withTaskGroup(of: (String, Result<(String?, [FeedEntry]), Error>, [String: Int]).self) { group in
            var next = 0
            while next < list.count || !group.isEmpty {
                // Up to 4 channels at a time.
                while next < list.count, next - refreshDone < 4 {
                    let channelID = list[next].id
                    next += 1
                    group.addTask { await Self.fetch(channelID) }
                }
                guard let finished = await group.next() else { break }
                apply(channelID: finished.0, result: finished.1, lengths: finished.2, markNewSince: nil)
                refreshDone += 1
            }
        }
        lastRefresh = .now
        save()
    }

    private func load(_ channel: Channel, markNewSince: Date) async {
        let fetched = await Self.fetch(channel.id)
        apply(channelID: fetched.0, result: fetched.1, lengths: fetched.2, markNewSince: markNewSince)
    }

    private nonisolated static func fetch(_ channelID: String)
    async -> (String, Result<(String?, [FeedEntry]), Error>, [String: Int]) {
        let result: Result<(String?, [FeedEntry]), Error>
        do {
            let feed = try await ChannelFeed.feed(channelID: channelID)
            result = .success((feed.title, feed.entries))
        } catch {
            result = .failure(error)
        }
        let lengths = await ChannelFeed.durations(channelID: channelID)
        return (channelID, result, lengths)
    }

    /// markNewSince == nil: anything not seen before is NEW.
    private func apply(channelID: String,
                       result: Result<(String?, [FeedEntry]), Error>,
                       lengths: [String: Int],
                       markNewSince: Date?) {
        guard let channelIndex = channels.firstIndex(where: { $0.id == channelID }) else { return }
        switch result {
        case .failure(let error):
            channels[channelIndex].lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        case .success(let value):
            let title = value.0
            let entries = value.1
            channels[channelIndex].lastError = nil
            if let title, !title.isEmpty { channels[channelIndex].title = title }
            let channelTitle = channels[channelIndex].title
            let known = Set(videos.map(\.id))
            for entry in entries {
                let length = lengths[entry.videoID]
                if let index = videos.firstIndex(where: { $0.id == entry.videoID }) {
                    videos[index].title = entry.title
                    videos[index].channelTitle = channelTitle
                    if let length { videos[index].durationSeconds = length }
                    continue
                }
                // Hide Shorts (the feed links them as /shorts/).
                if entry.isShort { continue }
                let isNew: Bool
                if let markNewSince {
                    isNew = entry.published >= markNewSince
                } else {
                    isNew = !known.contains(entry.videoID)
                }
                videos.append(FeedVideo(id: entry.videoID, channelID: channelID, channelTitle: channelTitle,
                                        title: entry.title, published: entry.published,
                                        durationSeconds: length, isShort: false, isNew: isNew))
            }
        }
        // Newest first, and keep only the latest few per channel.
        videos.sort { $0.published > $1.published }
        var perChannel: [String: Int] = [:]
        videos = videos.filter { video in
            perChannel[video.channelID, default: 0] += 1
            return perChannel[video.channelID]! <= Self.perChannelLimit
        }
    }

    private func save() {
        let saved = Saved(channels: channels, videos: videos, lastRefresh: lastRefresh)
        if let data = try? JSONEncoder().encode(saved) {
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }
}

/// Lets one tab ask another to do something (e.g. Channels → Transcribe).
@MainActor
@Observable
final class AppRouter {
    static let shared = AppRouter()

    enum TabID: Hashable { case transcribe, listen, channels, library, settings }

    var tab: TabID = .transcribe
    /// A video the Transcribe tab should start on as soon as it appears.
    var pendingTranscribe: PlayItem?

    func transcribe(_ item: PlayItem) {
        pendingTranscribe = item
        tab = .transcribe
    }
}
