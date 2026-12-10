import AVFoundation
import Foundation

/// Audio saved on the phone, one file per video, in Documents/Audio.
/// (Visible in the Files app under On My iPhone → Sunlo.)
/// Saving the audio means playback starts instantly, tapping a timestamp
/// jumps exactly, and transcribing again doesn't download it twice.
enum AudioLibrary {
    static var folder: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func allFiles() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
    }

    struct SavedAudio: Identifiable, Hashable {
        var videoID: String
        var title: String
        var size: Int64
        var url: URL
        var date: Date
        var id: String { videoID }
    }

    /// Every saved audio file, newest first.
    static func allSaved() -> [SavedAudio] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        return allFiles().compactMap { url -> SavedAudio? in
            let name = url.lastPathComponent
            guard name.hasSuffix("].m4a"), let open = name.lastIndex(of: "[") else { return nil }
            let videoID = String(name[name.index(after: open)..<name.index(name.endIndex, offsetBy: -5)])
            let title = String(name[..<open]).trimmingCharacters(in: .whitespaces)
            let values = try? url.resourceValues(forKeys: keys)
            return SavedAudio(videoID: videoID,
                              title: title.isEmpty ? "YouTube audio" : title,
                              size: Int64(values?.fileSize ?? 0),
                              url: url,
                              date: values?.contentModificationDate ?? .distantPast)
        }
        .sorted { $0.date > $1.date }
    }

    /// The saved audio for a video, if it's fully downloaded.
    static func file(for videoID: String) -> URL? {
        allFiles().first { $0.lastPathComponent.hasSuffix("[\(videoID)].m4a") }
    }

    static func size(of videoID: String) -> Int64 {
        guard let file = file(for: videoID) else { return 0 }
        return Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    static func totalSize() -> Int64 {
        allFiles().reduce(Int64(0)) { total, file in
            total + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    static func delete(videoID: String) {
        for file in allFiles() where file.lastPathComponent.contains("[\(videoID)]") {
            try? FileManager.default.removeItem(at: file)
        }
    }

    static func deleteAll() {
        for file in allFiles() {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Returns the saved audio, downloading it first if needed. If the
    /// same video is already downloading (e.g. the player is saving it
    /// while you transcribe), this waits for that download instead.
    static func ensure(videoID: String,
                       title: String,
                       streamURL: URL? = nil,
                       progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        if let existing = file(for: videoID) {
            progress(1)
            return existing
        }
        return try await inflight.run(videoID) {
            if let existing = file(for: videoID) { return existing }
            let source: URL
            if let streamURL {
                source = streamURL
            } else {
                source = try await AudioFetcher.bestAudioURL(videoID: videoID)
            }
            let partial = folder.appendingPathComponent(".\(videoID).part")
            try await AudioFetcher.download(from: source, to: partial, progress: progress)
            try Task.checkCancellation()

            let final = folder.appendingPathComponent("\(safeName(title)) [\(videoID)].m4a")
            try? FileManager.default.removeItem(at: final)
            try FileManager.default.moveItem(at: partial, to: final)
            await makeSeekable(final)
            return final
        }
    }

    private static let inflight = InflightDownloads()

    private actor InflightDownloads {
        private var tasks: [String: Task<URL, Error>] = [:]

        func run(_ videoID: String, _ work: @escaping @Sendable () async throws -> URL) async throws -> URL {
            if let running = tasks[videoID] { return try await running.value }
            let task = Task { try await work() }
            tasks[videoID] = task
            defer { tasks[videoID] = nil }
            return try await task.value
        }
    }

    /// YouTube's audio comes as many small pieces ("fragmented"), which the
    /// iPhone's player can't jump around in reliably (sliding to the end
    /// froze). This rewrites it as one normal file. No re-encoding, so no
    /// quality loss; takes a few seconds once per file.
    static func makeSeekable(_ file: URL) async {
        guard isFragmented(file) else { return }
        let temporary = folder.appendingPathComponent(".remux-\(UUID().uuidString).m4a")
        let asset = AVURLAsset(url: file)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { return }
        do {
            try await session.export(to: temporary, as: .m4a)
            _ = try FileManager.default.replaceItemAt(file, withItemAt: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
        }
    }

    private static func isFragmented(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 256 * 1024) else { return false }
        return head.range(of: Data("moof".utf8)) != nil || head.range(of: Data("sidx".utf8)) != nil
    }

    private static func safeName(_ title: String) -> String {
        let cleaned = title
            .components(separatedBy: CharacterSet(charactersIn: "/\\?%*|\"<>:[]"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let short = String(cleaned.prefix(80))
        return short.isEmpty ? "YouTube audio" : short
    }
}
