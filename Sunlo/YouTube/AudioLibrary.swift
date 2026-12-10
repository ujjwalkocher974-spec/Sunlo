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

    /// Returns the saved audio, downloading it first if needed.
    static func ensure(videoID: String,
                       title: String,
                       progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        if let existing = file(for: videoID) {
            progress(1)
            return existing
        }
        let streamURL = try await AudioFetcher.bestAudioURL(videoID: videoID)
        let partial = folder.appendingPathComponent(".\(videoID).part")
        try await AudioFetcher.download(from: streamURL, to: partial, progress: progress)
        try Task.checkCancellation()

        let final = folder.appendingPathComponent("\(safeName(title)) [\(videoID)].m4a")
        try? FileManager.default.removeItem(at: final)
        try FileManager.default.moveItem(at: partial, to: final)
        return final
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
