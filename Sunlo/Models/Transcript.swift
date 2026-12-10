import Foundation
import SwiftData

/// The three language choices on the Transcribe screen.
enum TranscriptMode: String, Codable, CaseIterable, Identifiable {
    case hindi
    case english
    case mixed

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hindi: "Hindi"
        case .english: "English"
        case .mixed: "Hindi + English"
        }
    }

    var shortLabel: String {
        switch self {
        case .hindi: "Hindi"
        case .english: "English"
        case .mixed: "Mixed"
        }
    }

    /// Shown under the picker so the script rule is clear.
    var scriptHint: String {
        switch self {
        case .hindi: "Written in देवनागरी."
        case .english: "Written in English letters."
        case .mixed: "हिंदी words in देवनागरी, English words in English."
        }
    }

    /// The language code the speech model is told to expect.
    var whisperLanguage: String { self == .english ? "en" : "hi" }
}

/// Where a transcript's text came from.
enum TranscriptSource: String, Codable {
    case youtubeCaptions
    case youtubeAutoCaptions
    case onDevice
    case gemini

    var label: String {
        switch self {
        case .youtubeCaptions: "YouTube captions"
        case .youtubeAutoCaptions: "YouTube auto-captions"
        case .onDevice: "Transcribed on iPhone"
        case .gemini: "Gemini (cloud)"
        }
    }
}

/// One timestamped line of a transcript. A "gap" line marks a stretch
/// where no text came back, so missing parts are never silent.
struct TranscriptSegment: Codable, Hashable {
    var start: Double
    var end: Double
    var text: String
    var isGap: Bool? = nil

    var gap: Bool { isGap == true }

    var gapLabel: String {
        "No text for \(TimeFormat.clock(start))–\(TimeFormat.clock(end)). It may be music or silence, or speech that was skipped. Tap to listen."
    }
}

enum GapFinder {
    /// Adds a gap line wherever more than `threshold` seconds have no text.
    static func markGaps(_ segments: [TranscriptSegment], duration: Double, threshold: Double = 30) -> [TranscriptSegment] {
        let lines = segments.filter { !$0.gap }.sorted { $0.start < $1.start }
        guard !lines.isEmpty else {
            return duration > 0 ? [TranscriptSegment(start: 0, end: duration, text: "", isGap: true)] : []
        }
        var result: [TranscriptSegment] = []
        if lines[0].start > max(threshold, 60) {
            result.append(TranscriptSegment(start: 0, end: lines[0].start, text: "", isGap: true))
        }
        for (index, line) in lines.enumerated() {
            result.append(line)
            if index + 1 < lines.count {
                let next = lines[index + 1]
                if next.start - line.end > threshold {
                    result.append(TranscriptSegment(start: line.end, end: next.start, text: "", isGap: true))
                }
            }
        }
        if let last = lines.last, duration > 0, duration - last.end > max(threshold, 60) {
            result.append(TranscriptSegment(start: last.end, end: duration, text: "", isGap: true))
        }
        return result
    }
}

/// A saved transcript. Stored on the phone with SwiftData so nothing is redone.
@Model
final class Transcript {
    var id: UUID
    var videoID: String
    var title: String
    var channel: String
    var durationSeconds: Int
    var modeRaw: String
    var sourceRaw: String
    var modelName: String?
    var createdAt: Date
    @Attribute(.externalStorage) var segmentsData: Data

    init(videoID: String,
         title: String,
         channel: String,
         durationSeconds: Int,
         mode: TranscriptMode,
         source: TranscriptSource,
         modelName: String?,
         segments: [TranscriptSegment]) {
        self.id = UUID()
        self.videoID = videoID
        self.title = title
        self.channel = channel
        self.durationSeconds = durationSeconds
        self.modeRaw = mode.rawValue
        self.sourceRaw = source.rawValue
        self.modelName = modelName
        self.createdAt = .now
        self.segmentsData = (try? JSONEncoder().encode(segments)) ?? Data()
    }

    var mode: TranscriptMode { TranscriptMode(rawValue: modeRaw) ?? .hindi }
    var source: TranscriptSource { TranscriptSource(rawValue: sourceRaw) ?? .onDevice }

    var segments: [TranscriptSegment] {
        (try? JSONDecoder().decode([TranscriptSegment].self, from: segmentsData)) ?? []
    }

    var youtubeURL: URL { URL(string: "https://youtu.be/\(videoID)")! }
    var thumbnailURL: URL { URL(string: "https://i.ytimg.com/vi/\(videoID)/mqdefault.jpg")! }

    var sourceDescription: String {
        if source == .onDevice || source == .gemini, let modelName { return "\(source.label) · \(modelName)" }
        return source.label
    }

    var gapCount: Int { segments.filter(\.gap).count }

    /// The whole transcript as plain text, for copying, sharing and TXT export.
    func plainText(segments: [TranscriptSegment]) -> String {
        var lines: [String] = [title]
        lines.append(channel.isEmpty ? youtubeURL.absoluteString : "\(channel) · \(youtubeURL.absoluteString)")
        lines.append("\(mode.label) · \(sourceDescription)")
        lines.append("")
        for segment in segments {
            if segment.gap {
                lines.append("[\(TimeFormat.clock(segment.start))–\(TimeFormat.clock(segment.end))] (no text here: music, silence, or speech that was skipped)")
            } else {
                lines.append("[\(TimeFormat.clock(segment.start))] \(segment.text)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
