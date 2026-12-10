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

    /// Downloads the audio in 4 MB pieces, four at a time (YouTube slows
    /// down single large downloads), reporting progress from 0 to 1.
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

        let chunkSize = 4 * 1024 * 1024
        let starts = Array(stride(from: 0, to: total, by: chunkSize))
        let parallel = 4
        var written = 0

        try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            var next = 0
            while next < min(parallel, starts.count) {
                let start = starts[next]
                group.addTask { try await Self.piece(of: url, from: start, total: total, chunkSize: chunkSize) }
                next += 1
            }
            while let piece = try await group.next() {
                try Task.checkCancellation()
                try handle.seek(toOffset: UInt64(piece.0))
                try handle.write(contentsOf: piece.1)
                written += piece.1.count
                progress(min(Double(written) / Double(total), 1))
                if next < starts.count {
                    let start = starts[next]
                    group.addTask { try await Self.piece(of: url, from: start, total: total, chunkSize: chunkSize) }
                    next += 1
                }
            }
        }
    }

    private static func piece(of url: URL, from start: Int, total: Int, chunkSize: Int) async throws -> (Int, Data) {
        let end = min(start + chunkSize, total) - 1
        guard let chunkURL = URL(string: url.absoluteString + "&range=\(start)-\(end)") else {
            throw YouTubeError.audioDownloadFailed
        }
        let data = try await fetchChunk(chunkURL)
        guard data.count == end - start + 1 else { throw YouTubeError.audioDownloadFailed }
        return (start, data)
    }

    /// Bytes start...end (inclusive) of the stream.
    static func range(of url: URL, from start: Int, to end: Int) async throws -> Data {
        guard let rangeURL = URL(string: url.absoluteString + "&range=\(start)-\(end)") else {
            throw YouTubeError.audioDownloadFailed
        }
        return try await fetchChunk(rangeURL)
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
