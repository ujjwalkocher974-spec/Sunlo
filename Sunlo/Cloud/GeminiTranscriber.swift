import Foundation

enum GeminiError: LocalizedError {
    case noKey
    case badKey
    case dailyLimit
    case rateLimited
    case videoNotReadable(String)
    case server(String)

    var errorDescription: String? {
        switch self {
        case .noKey: "No Gemini key saved. Add one in Settings → Gemini."
        case .badKey: "Your Gemini key isn't working. Check it in Settings → Gemini."
        case .dailyLimit: "Gemini's free daily limit is used up. It resets tomorrow."
        case .rateLimited: "Gemini is busy right now."
        case .videoNotReadable(let reason): "Gemini couldn't read this video. \(reason)"
        case .server(let reason): "Gemini had a problem: \(reason)"
        }
    }
}

/// Transcribes a YouTube video with Google's Gemini (free tier), straight
/// from its link. Long videos are sent in 20-minute parts, and every part
/// is checked so missing stretches are found and marked.
enum GeminiTranscriber {
    private static let base = "https://generativelanguage.googleapis.com/v1beta"
    private static let partLength = 20 * 60

    struct Part: Sendable {
        var start: Int
        var end: Int?        // nil = up to the end of the video
    }

    // MARK: - Finding the model names for this key

    static func findModels(key: String) async throws -> (main: String, lite: String?) {
        var request = URLRequest(url: URL(string: "\(base)/models?pageSize=1000")!)
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if [400, 401, 403].contains(status) { throw GeminiError.badKey }
        guard status == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GeminiError.server(errorMessage(from: data) ?? "HTTP \(status)")
        }
        let names: [String] = (root["models"] as? [[String: Any]] ?? []).compactMap { model in
            guard let name = model["name"] as? String,
                  (model["supportedGenerationMethods"] as? [String] ?? []).contains("generateContent")
            else { return nil }
            return name.replacingOccurrences(of: "models/", with: "")
        }
        let excluded = ["image", "tts", "live", "audio", "embedding", "exp", "8b"]
        func usable(_ name: String) -> Bool {
            name.hasPrefix("gemini-") && name.contains("flash") && !excluded.contains { name.contains($0) }
        }
        let flash = names.filter { usable($0) && !$0.contains("lite") }
        let lite = names.filter { usable($0) && $0.contains("lite") }
        let mainName = names.contains("gemini-flash-latest") ? "gemini-flash-latest" : best(flash)
        let liteName = names.contains("gemini-flash-lite-latest") ? "gemini-flash-lite-latest" : best(lite)
        guard let chosen = mainName ?? liteName else {
            throw GeminiError.server("No Gemini Flash model is available for this key.")
        }
        return (chosen, liteName == chosen ? nil : liteName)
    }

    /// Highest version wins; finished models beat previews.
    private static func best(_ names: [String]) -> String? {
        names.max { score($0) < score($1) }
    }

    private static func score(_ name: String) -> Double {
        var version = 0.0
        if let range = name.range(of: #"gemini-\d+(\.\d+)?"#, options: .regularExpression) {
            version = Double(name[range].dropFirst("gemini-".count)) ?? 0
        }
        return version * 100 + (name.contains("preview") ? 0 : 10)
    }

    // MARK: - Transcribing

    /// Switches to the lighter model if the main one's daily limit runs out.
    private actor ModelChoice {
        private(set) var current: String
        private let lite: String?
        private(set) var switched = false

        init(main: String, lite: String?) {
            current = main
            self.lite = lite
        }

        func switchToLite() -> Bool {
            guard !switched, let lite, lite != current else { return false }
            current = lite
            switched = true
            return true
        }
    }

    static func transcribe(videoID: String,
                           durationSeconds: Int,
                           mode: TranscriptMode,
                           onProgress: @escaping @Sendable (_ done: Int, _ total: Int, _ preview: String) -> Void)
    async throws -> (segments: [TranscriptSegment], model: String) {
        guard let key = GeminiSettings.apiKey else { throw GeminiError.noKey }
        var main = GeminiSettings.mainModel
        var lite = GeminiSettings.liteModel
        if main == nil {
            let found = try await findModels(key: key)
            GeminiSettings.saveModels(main: found.main, lite: found.lite)
            main = found.main
            lite = found.lite
        }
        let choice = ModelChoice(main: main ?? "gemini-flash-latest", lite: lite)

        var parts: [Part] = []
        if durationSeconds > 0 {
            var start = 0
            while start < durationSeconds {
                let end = min(start + partLength, durationSeconds)
                // Don't leave a tiny last part; fold it into this one.
                let finalEnd = durationSeconds - end < 120 ? durationSeconds : end
                parts.append(Part(start: start, end: finalEnd))
                start = finalEnd
            }
        } else {
            parts = [Part(start: 0, end: nil)]
        }

        var results: [Int: [TranscriptSegment]] = [:]
        var done = 0
        let total = parts.count
        onProgress(0, total, "")

        try await withThrowingTaskGroup(of: (Int, [TranscriptSegment]).self) { group in
            var next = 0
            let parallel = 2
            while next < min(parallel, parts.count) {
                let index = next
                let part = parts[index]
                group.addTask { (index, try await transcribePart(part, videoID: videoID, mode: mode, key: key, choice: choice)) }
                next += 1
            }
            while let finished = try await group.next() {
                results[finished.0] = finished.1
                done += 1
                let preview = finished.1.suffix(3).map(\.text).joined(separator: " ")
                onProgress(done, total, preview)
                if next < parts.count {
                    let index = next
                    let part = parts[index]
                    group.addTask { (index, try await transcribePart(part, videoID: videoID, mode: mode, key: key, choice: choice)) }
                    next += 1
                }
            }
        }

        let all = (0..<parts.count).flatMap { results[$0] ?? [] }.sorted { $0.start < $1.start }
        let usedModel = await choice.current
        return (all, usedModel)
    }

    private static func transcribePart(_ part: Part, videoID: String, mode: TranscriptMode,
                                       key: String, choice: ModelChoice) async throws -> [TranscriptSegment] {
        var segments = try await request(part, videoID: videoID, mode: mode, key: key, choice: choice)
        if segments.isEmpty {
            // One more try; an empty answer is usually a hiccup.
            segments = try await request(part, videoID: videoID, mode: mode, key: key, choice: choice)
        }

        // If the answer stops well before the end of the part, ask again for
        // just the missing stretch.
        if let end = part.end, let last = segments.last, Double(end) - last.end > 150 {
            let tail = Part(start: Int(last.end), end: end)
            if let more = try? await request(tail, videoID: videoID, mode: mode, key: key, choice: choice) {
                segments += more.filter { $0.start > last.start + 1 }
            }
        }
        return segments
    }

    private static func request(_ part: Part, videoID: String, mode: TranscriptMode,
                                key: String, choice: ModelChoice) async throws -> [TranscriptSegment] {
        var useFrameRate = true
        var lastError: Error = GeminiError.rateLimited
        for attempt in 0..<5 {
            try Task.checkCancellation()
            let model = await choice.current
            do {
                return try await call(part, videoID: videoID, mode: mode, key: key, model: model, useFrameRate: useFrameRate)
            } catch GeminiError.dailyLimit {
                if await choice.switchToLite() { continue }
                throw GeminiError.dailyLimit
            } catch GeminiError.rateLimited {
                lastError = GeminiError.rateLimited
                try await Task.sleep(nanoseconds: UInt64(15 + attempt * 15) * 1_000_000_000)
            } catch GeminiError.videoNotReadable(let reason) where useFrameRate && reason.lowercased().contains("fps") {
                useFrameRate = false
            }
        }
        throw lastError
    }

    private static func call(_ part: Part, videoID: String, mode: TranscriptMode,
                             key: String, model: String, useFrameRate: Bool) async throws -> [TranscriptSegment] {
        var videoMetadata: [String: Any] = [:]
        if useFrameRate { videoMetadata["fps"] = 0.2 }   // we only need the sound, so very few frames
        if part.start > 0 || part.end != nil {
            videoMetadata["startOffset"] = "\(part.start)s"
            if let end = part.end { videoMetadata["endOffset"] = "\(end)s" }
        }
        var videoPart: [String: Any] = [
            "fileData": ["fileUri": "https://www.youtube.com/watch?v=\(videoID)"]
        ]
        if !videoMetadata.isEmpty { videoPart["videoMetadata"] = videoMetadata }

        let body: [String: Any] = [
            "contents": [[
                "role": "user",
                "parts": [videoPart, ["text": prompt(for: mode, part: part)]],
            ]],
            "generationConfig": [
                "responseMimeType": "application/json",
                "responseSchema": [
                    "type": "ARRAY",
                    "items": [
                        "type": "OBJECT",
                        "properties": [
                            "start": ["type": "STRING"],
                            "text": ["type": "STRING"],
                        ],
                        "required": ["start", "text"],
                    ],
                ],
                "mediaResolution": "MEDIA_RESOLUTION_LOW",
                "maxOutputTokens": 60000,
            ],
        ]

        guard let url = URL(string: "\(base)/models/\(model):generateContent") else {
            throw GeminiError.server("Bad model name \(model)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 900
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let message = errorMessage(from: data) ?? "HTTP \(status)"

        switch status {
        case 200:
            break
        case 429:
            let lower = message.lowercased()
            if lower.contains("per day") || lower.contains("perday") || lower.contains("daily") {
                throw GeminiError.dailyLimit
            }
            throw GeminiError.rateLimited
        case 500, 502, 503, 504:
            throw GeminiError.rateLimited
        case 401, 403:
            throw GeminiError.badKey
        case 400:
            if message.lowercased().contains("api key") { throw GeminiError.badKey }
            throw GeminiError.videoNotReadable(message)
        case 404:
            // The model was renamed; look the names up again next time.
            UserDefaults.standard.removeObject(forKey: GeminiSettings.mainModelKey)
            throw GeminiError.server("The Gemini model \(model) isn't available any more. Try again.")
        default:
            throw GeminiError.server(message)
        }

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GeminiError.server("Unreadable answer.")
        }
        if let feedback = root["promptFeedback"] as? [String: Any], let reason = feedback["blockReason"] as? String {
            throw GeminiError.videoNotReadable("It was blocked (\(reason)).")
        }
        let candidate = (root["candidates"] as? [[String: Any]])?.first
        let textParts = ((candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? []
        let text = textParts.compactMap { $0["text"] as? String }.joined()
        return segments(fromJSON: text, part: part)
    }

    // MARK: - Reading the answer

    private static func segments(fromJSON text: String, part: Part) -> [TranscriptSegment] {
        var items = decodeItems(text)
        if items == nil, let lastBrace = text.lastIndex(of: "}") {
            // The answer was cut off: keep everything up to the last full line.
            var salvaged = String(text[...lastBrace])
            if !salvaged.trimmingCharacters(in: .whitespaces).hasPrefix("[") { salvaged = "[" + salvaged }
            items = decodeItems(salvaged + "]")
        }
        guard let items, !items.isEmpty else { return [] }

        var raw: [(start: Double, text: String)] = items.compactMap { item in
            guard let startText = item["start"] as? String,
                  let start = parseTime(startText),
                  let text = item["text"] as? String else { return nil }
            let cleaned = CaptionFetcher.collapseSpaces(text.trimmingCharacters(in: .whitespacesAndNewlines))
            return cleaned.isEmpty ? nil : (start, cleaned)
        }
        guard !raw.isEmpty else { return [] }

        // Some answers count time from the start of the part, not the video.
        if part.start > 0, let first = raw.first?.start, first < Double(part.start) - 30 {
            raw = raw.map { (start: $0.start + Double(part.start), text: $0.text) }
        }
        raw.sort { $0.start < $1.start }

        var result: [TranscriptSegment] = []
        for (index, line) in raw.enumerated() {
            let words = line.text.split(separator: " ").count
            let estimated = line.start + max(4, Double(words) * 0.5 + 2)
            var end = estimated
            if index + 1 < raw.count { end = min(estimated, raw[index + 1].start) }
            if let partEnd = part.end { end = min(end, Double(partEnd)) }
            result.append(TranscriptSegment(start: line.start, end: max(end, line.start + 1), text: line.text))
        }
        return result
    }

    private static func decodeItems(_ text: String) -> [[String: Any]]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
    }

    /// "1:02:03", "02:03", "123", "123.5s" → seconds.
    static func parseTime(_ text: String) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]()s"))
        let pieces = cleaned.split(separator: ":").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard !pieces.isEmpty, pieces.allSatisfy({ $0 != nil }) else { return nil }
        return pieces.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    private static func errorMessage(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = root["error"] as? [String: Any] else { return nil }
        return error["message"] as? String
    }

    // MARK: - Instructions sent to Gemini

    private static func prompt(for mode: TranscriptMode, part: Part) -> String {
        let scriptRule: String
        switch mode {
        case .hindi:
            scriptRule = "Write the transcript in Hindi, in Devanagari script."
        case .english:
            scriptRule = "Write the transcript in English, in Latin letters. If the speaker uses Hindi words, write them in Latin letters as they sound."
        case .mixed:
            scriptRule = """
            The speaker mixes Hindi and English. Write every word in its own script: Hindi words in Devanagari, \
            English words (including English terms, names, acronyms and numbers used inside Hindi sentences) in \
            Latin letters. Never transliterate an English word into Devanagari, and never translate. \
            Example: "आज हम discuss करेंगे कि Supreme Court ने government की new policy पर क्या judgment दिया।"
            """
        }

        var range = ""
        if let end = part.end {
            range = """
             This request covers only the part of the video from \(TimeFormat.clock(Double(part.start))) \
            to \(TimeFormat.clock(Double(end))). Transcribe all of it, from its first second to its last. \
            Timestamps must be positions in the FULL video (between \(TimeFormat.clock(Double(part.start))) \
            and \(TimeFormat.clock(Double(end)))), not counted from the start of this part.
            """
        }

        return """
        Transcribe the speech in this video word for word.\(range)

        Rules:
        - This is a verbatim transcript, not a summary. Every sentence that is spoken must appear, in order. \
        Do not shorten, paraphrase, merge, skip or "clean up" anything, even if it repeats.
        - \(scriptRule)
        - Split the text into lines of about one sentence each (roughly 5–20 seconds of speech).
        - "start" is when the line begins, formatted H:MM:SS.
        - Skip music and silence. Do not add speaker names, descriptions or notes.
        """
    }
}
