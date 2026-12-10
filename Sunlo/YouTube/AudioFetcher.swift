import Foundation
import YouTubeKit

/// Finds and downloads a video's audio track (no video), using YouTubeKit.
enum AudioFetcher {
    /// The direct address of the best audio-only stream that iPhones can play.
    static func bestAudioURL(videoID: String) async throws -> URL {
        // Try on the phone first; if YouTube blocks that, fall back to
        // YouTubeKit's free helper server.
        let youtube = YouTube(videoID: videoID, methods: [.local, .remote])
        let streams = try await youtube.streams
        let audioOnly = streams.filterAudioOnly()
        let m4a = audioOnly.filter({ $0.fileExtension == .m4a })
        let playable = audioOnly.filter({ $0.isNativelyPlayable })

        guard let stream = m4a.highestAudioBitrateStream() ?? playable.highestAudioBitrateStream() else {
            throw YouTubeError.noAudio
        }
        try await stream.waitUntilAvailable()
        return stream.url
    }

    /// Downloads the audio in 5 MB pieces (YouTube slows down single large
    /// downloads), reporting progress from 0 to 1.
    static func download(from url: URL,
                         to destination: URL,
                         progress: @escaping @Sendable (Double) -> Void) async throws {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: destination)

        let totalText = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "clen" })?.value
        guard let total = Int(totalText ?? ""), total > 0 else {
            // Size unknown: plain download.
            let (temporary, response) = try await URLSession.shared.download(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw YouTubeError.audioDownloadFailed
            }
            try fileManager.moveItem(at: temporary, to: destination)
            progress(1)
            return
        }

        fileManager.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        let chunkSize = 5 * 1024 * 1024
        var offset = 0
        while offset < total {
            try Task.checkCancellation()
            let end = min(offset + chunkSize, total) - 1
            guard let chunkURL = URL(string: url.absoluteString + "&range=\(offset)-\(end)") else {
                throw YouTubeError.audioDownloadFailed
            }
            let data = try await fetchChunk(chunkURL)
            try handle.write(contentsOf: data)
            offset += data.count
            progress(min(Double(offset) / Double(total), 1))
        }
    }

    private static func fetchChunk(_ url: URL) async throws -> Data {
        var lastError: Error = YouTubeError.audioDownloadFailed
        for attempt in 0..<3 {
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty {
                    return data
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
            try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 700_000_000)
        }
        throw lastError
    }
}
