import Foundation
import Observation

/// One video you've listened to, and where you stopped.
struct HistoryEntry: Codable, Identifiable, Equatable {
    var videoID: String
    var title: String
    var channel: String
    var duration: Double
    var position: Double
    var lastPlayed: Date

    var id: String { videoID }

    var progress: Double { duration > 0 ? min(position / duration, 1) : 0 }

    var isFinished: Bool { duration > 0 && position >= duration - 15 }

    var remainingText: String {
        if isFinished { return "Finished" }
        guard duration > 0 else { return "" }
        let left = max(0, duration - position)
        let minutes = Int((left / 60).rounded())
        if minutes < 1 { return "Less than a minute left" }
        if minutes < 60 { return "\(minutes) min left" }
        return "\(minutes / 60) h \(minutes % 60) min left"
    }
}

/// "Continue listening": remembers your place in every video (latest 60).
@MainActor
@Observable
final class PlaybackHistory {
    static let shared = PlaybackHistory()

    private(set) var entries: [HistoryEntry] = []
    private static let storageKey = "playbackHistory"

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            entries = saved.sorted { $0.lastPlayed > $1.lastPlayed }
        }
    }

    func entry(for videoID: String) -> HistoryEntry? {
        entries.first { $0.videoID == videoID }
    }

    /// Where to resume, if it's worth resuming.
    func resumePosition(for videoID: String) -> Double? {
        guard let entry = entry(for: videoID), entry.position > 5, !entry.isFinished else { return nil }
        return entry.position
    }

    func record(_ item: PlayItem, position: Double, duration: Double) {
        var entry = entry(for: item.videoID)
            ?? HistoryEntry(videoID: item.videoID, title: item.title, channel: item.channel,
                            duration: duration, position: 0, lastPlayed: .now)
        entry.title = item.title
        entry.channel = item.channel
        if duration > 0 { entry.duration = duration }
        entry.position = max(0, position)
        entry.lastPlayed = .now
        entries.removeAll { $0.videoID == item.videoID }
        entries.insert(entry, at: 0)
        if entries.count > 60 { entries.removeLast(entries.count - 60) }
        save()
    }

    func remove(_ videoID: String) {
        entries.removeAll { $0.videoID == videoID }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}
