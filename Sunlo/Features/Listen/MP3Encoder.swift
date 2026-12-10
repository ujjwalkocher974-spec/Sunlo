import AVFoundation
import Foundation
import LAME

/// Converts saved audio to MP3 at 320 kbps on the phone, using LAME
/// (the standard free MP3 encoder).
enum MP3Encoder {
    enum Failure: LocalizedError {
        case cannotRead
        case encoderFailed

        var errorDescription: String? {
            switch self {
            case .cannotRead: "Couldn't read the saved audio. Try deleting it and playing the video again."
            case .encoderFailed: "The MP3 encoder stopped unexpectedly. Try again, or save as M4A."
            }
        }
    }

    static func safeName(_ title: String) -> String {
        let cleaned = title
            .components(separatedBy: CharacterSet(charactersIn: "/\\?%*|\"<>:[]"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let short = String(cleaned.prefix(80))
        return short.isEmpty ? "YouTube audio" : short
    }

    static func encode(input: URL,
                       title: String,
                       progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName(title)).mp3")
        // Runs away from the screen's thread; "Cancel" stops it.
        let work = Task.detached(priority: .userInitiated) { () throws -> URL in
            guard let file = try? AVAudioFile(forReading: input) else { throw Failure.cannotRead }
            let format = file.processingFormat           // 32-bit float, one buffer per channel
            let channels = Int(format.channelCount)
            let total = max(file.length, 1)
            let frameCapacity: AVAudioFrameCount = 32_768
            guard channels > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCapacity) else {
                throw Failure.cannotRead
            }

            try? FileManager.default.removeItem(at: output)
            FileManager.default.createFile(atPath: output.path, contents: nil)
            let handle = try FileHandle(forWritingTo: output)
            defer { try? handle.close() }

            guard let lame = lame_init() else { throw Failure.encoderFailed }
            defer { lame_close(lame) }
            lame_set_in_samplerate(lame, Int32(format.sampleRate))
            lame_set_out_samplerate(lame, Int32(format.sampleRate))
            lame_set_num_channels(lame, Int32(min(channels, 2)))
            lame_set_brate(lame, 320)
            lame_set_quality(lame, 2)                   // 2 = high quality
            guard lame_init_params(lame) >= 0 else { throw Failure.encoderFailed }

            let mp3Capacity = Int(frameCapacity) * 5 / 4 + 7200
            var mp3 = [UInt8](repeating: 0, count: mp3Capacity)
            var done: AVAudioFramePosition = 0

            while file.framePosition < file.length {
                try Task.checkCancellation()
                do {
                    try file.read(into: buffer, frameCount: frameCapacity)
                } catch {
                    break   // end of a slightly short file
                }
                let frames = Int32(buffer.frameLength)
                if frames == 0 { break }
                guard let data = buffer.floatChannelData else { throw Failure.encoderFailed }
                let left = data[0]
                let right = channels > 1 ? data[1] : data[0]
                let written = mp3.withUnsafeMutableBufferPointer { out in
                    lame_encode_buffer_ieee_float(lame, left, right, frames, out.baseAddress, Int32(mp3Capacity))
                }
                if written < 0 { throw Failure.encoderFailed }
                if written > 0 { try handle.write(contentsOf: Data(mp3[0..<Int(written)])) }
                done += AVAudioFramePosition(frames)
                progress(min(Double(done) / Double(total), 1))
            }

            let flushed = mp3.withUnsafeMutableBufferPointer { out in
                lame_encode_flush(lame, out.baseAddress, Int32(mp3Capacity))
            }
            if flushed > 0 { try handle.write(contentsOf: Data(mp3[0..<Int(flushed)])) }
            progress(1)
            return output
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }
}
