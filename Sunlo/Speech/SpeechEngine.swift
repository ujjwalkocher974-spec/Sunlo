import Foundation
import WhisperKit

/// Runs Whisper on the iPhone's Neural Engine to turn audio into text.
@MainActor
final class SpeechEngine {
    static let shared = SpeechEngine()

    private var kit: WhisperKit?
    private var loadedModel: SpeechModel?

    /// A short sample of the mixed style we want. Whisper copies the style of
    /// this "previous text", so English words tend to stay in English letters.
    static let mixedPrompt =
        "नमस्कार दोस्तों, आज हम discuss करेंगे कि Supreme Court ने government की new policy पर क्या judgment दिया और UPSC exam के लिए इसका importance क्या है।"

    func isLoaded(_ model: SpeechModel) -> Bool { kit != nil && loadedModel == model }

    func unload() {
        kit = nil
        loadedModel = nil
    }

    private func load(_ model: SpeechModel, folder: URL) async throws -> WhisperKit {
        if let kit, loadedModel == model { return kit }
        unload()
        let config = WhisperKitConfig(
            modelFolder: folder.path,
            verbose: false,
            prewarm: true,
            load: true,
            download: false
        )
        let newKit = try await WhisperKit(config)
        kit = newKit
        loadedModel = model
        return newKit
    }

    func transcribe(audioURL: URL,
                    mode: TranscriptMode,
                    model: SpeechModel,
                    folder: URL,
                    onStart: @escaping @MainActor () -> Void,
                    onProgress: @escaping @MainActor (Double) -> Void,
                    onPreview: @escaping @MainActor (String) -> Void) async throws -> [TranscriptSegment] {
        let kit = try await load(model, folder: folder)
        onStart()

        var promptTokens: [Int]?
        if mode == .mixed, let tokenizer = kit.tokenizer {
            let tokens = tokenizer.encode(text: " " + Self.mixedPrompt)
                .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
            promptTokens = tokens.isEmpty ? nil : tokens
        }

        let options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: mode.whisperLanguage,
            temperature: 0,
            usePrefillPrompt: true,
            detectLanguage: false,
            skipSpecialTokens: true,
            withoutTimestamps: false,
            wordTimestamps: false,
            promptTokens: promptTokens,
            chunkingStrategy: .vad
        )

        kit.segmentDiscoveryCallback = { segments in
            let text = segments.map { $0.text }.joined(separator: " ")
            Task { @MainActor in
                onPreview(SpeechEngine.clean(text))
            }
        }

        let poller = Task { @MainActor in
            while !Task.isCancelled {
                let fraction = kit.progress.fractionCompleted
                if fraction > 0 { onProgress(min(fraction, 1)) }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        defer {
            poller.cancel()
            kit.segmentDiscoveryCallback = nil
        }

        let results = try await kit.transcribe(audioPath: audioURL.path, decodeOptions: options)

        return results
            .flatMap { $0.segments }
            .map { TranscriptSegment(start: Double($0.start), end: Double($0.end), text: Self.clean($0.text)) }
            .filter { !$0.text.isEmpty && !Self.isPromptEcho($0.text) }
            .sorted { $0.start < $1.start }
    }

    /// Removes leftover Whisper control tokens like <|0.00|> and extra spaces.
    nonisolated static func clean(_ text: String) -> String {
        let stripped = text.replacingOccurrences(of: #"<\|[^|]*\|>"#, with: "", options: .regularExpression)
        return CaptionFetcher.collapseSpaces(stripped.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Whisper sometimes repeats the style prompt during silence; drop those lines.
    nonisolated private static func isPromptEcho(_ text: String) -> Bool {
        text.contains("UPSC exam के लिए इसका importance") || text.contains("new policy पर क्या judgment")
    }
}
