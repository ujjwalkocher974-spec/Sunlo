import Foundation
import Observation
import SwiftData
import UIKit
import YouTubeKit

/// Runs one transcription from start to finish:
/// saved transcript? → YouTube captions? → download audio → transcribe on iPhone → save.
@MainActor
@Observable
final class TranscribeJob {
    /// Who does the transcribing.
    enum Engine: Equatable {
        case auto       // saved → captions → Gemini (if set up) → iPhone
        case gemini     // "Transcribe again" with Gemini
        case onDevice   // "Transcribe again" on the iPhone
    }

    enum Phase: Equatable {
        case idle
        case working(String)
        case downloadingModel(SpeechModel)
        case finished
        case failed(String)
    }

    private(set) var phase: Phase = .idle {
        didSet { if phase != oldValue { phaseStartedAt = .now } }
    }
    private(set) var progress: Double?
    /// When the current step began (for the running timer).
    private(set) var phaseStartedAt = Date.now
    /// When the actual transcribing began (for "about X min left").
    private(set) var transcribeStartedAt: Date?
    private(set) var livePreview = ""
    private(set) var result: Transcript?
    /// When set, the screen asks whether to download this speech model.
    private(set) var modelPrompt: SpeechModel?
    /// A note shown under the progress, e.g. why Gemini wasn't used.
    private(set) var notice: String?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var pending: (videoID: String, mode: TranscriptMode, engine: Engine)?
    @ObservationIgnored private var context: ModelContext?

    var isWorking: Bool {
        switch phase {
        case .working, .downloadingModel: return true
        default: return false
        }
    }

    // MARK: - Actions

    func start(link: String, mode: TranscriptMode, engine: Engine = .auto, context: ModelContext) {
        guard !isWorking else { return }
        guard let videoID = YouTubeLink.videoID(from: link) else {
            phase = .failed(YouTubeError.badLink.errorDescription ?? "")
            return
        }
        self.context = context
        result = nil
        livePreview = ""
        notice = nil
        run(videoID: videoID, mode: mode, engine: engine)
    }

    func cancel() {
        task?.cancel()
        task = nil
        reset()
        setScreenAwake(false)
    }

    func reset() {
        phase = .idle
        progress = nil
        livePreview = ""
        result = nil
        notice = nil
    }

    func confirmModelDownload() {
        guard let model = modelPrompt, let pending else { return }
        modelPrompt = nil
        phase = .downloadingModel(model)
        task = Task { [weak self] in
            await ModelManager.shared.download(model)
            guard let self, !Task.isCancelled else { return }
            if ModelManager.shared.isDownloaded(model) {
                self.run(videoID: pending.videoID, mode: pending.mode, engine: pending.engine)
            } else {
                self.phase = .failed("The speech model didn't finish downloading. Check your internet (Wi-Fi is best) and try again.")
            }
        }
    }

    func declineModelDownload() {
        modelPrompt = nil
        pending = nil
        phase = .idle
    }

    // MARK: - The steps

    private func run(videoID: String, mode: TranscriptMode, engine: Engine) {
        task = Task { [weak self] in
            guard let self else { return }
            self.setScreenAwake(true)
            do {
                try await self.perform(videoID: videoID, mode: mode, engine: engine)
            } catch is CancellationError {
                self.phase = .idle
            } catch {
                if Task.isCancelled {
                    self.phase = .idle
                } else {
                    self.phase = .failed(Self.message(for: error))
                }
            }
            self.progress = nil
            self.transcribeStartedAt = nil
            self.setScreenAwake(false)
        }
    }

    private func perform(videoID: String, mode: TranscriptMode, engine: Engine) async throws {
        guard let context else { return }

        // 1. Already transcribed in this mode? Open it instead of redoing it.
        if engine == .auto, let existing = existingTranscript(videoID: videoID, mode: mode, in: context) {
            result = existing
            phase = .finished
            return
        }

        // 2. Video details and caption list.
        phase = .working("Reading the video…")
        progress = nil
        var info = VideoInfo.fallback(videoID)
        do {
            info = try await YouTubePage.fetchInfo(videoID: videoID)
        } catch let error as YouTubeError {
            if case .videoUnavailable = error { throw error }
        } catch {
            // Keep going without details; the audio may still work.
        }
        try Task.checkCancellation()
        if info.isLive { throw YouTubeError.liveNotSupported }

        let useGemini = engine == .gemini || (engine == .auto && GeminiSettings.shouldUse(for: mode))

        // 3. YouTube's own captions, if they suit the chosen mode. Creator-made
        //    captions always win; auto-captions only when Gemini isn't set up.
        if engine == .auto, let track = CaptionFetcher.pick(for: mode, from: info.captionTracks),
           !(track.isAutoGenerated && useGemini) {
            phase = .working("Fetching YouTube captions…")
            if let segments = try? await CaptionFetcher.fetch(track), !segments.isEmpty {
                let source: TranscriptSource = track.isAutoGenerated ? .youtubeAutoCaptions : .youtubeCaptions
                result = save(info: info, mode: mode, source: source, modelName: nil, segments: applyScriptRule(segments, mode: mode))
                phase = .finished
                return
            }
        }
        try Task.checkCancellation()

        // 4. Gemini (free, in the cloud): best for Hindi and mixed speech.
        if useGemini {
            phase = .working("Transcribing with Gemini…")
            progress = 0
            transcribeStartedAt = .now
            do {
                let answer = try await GeminiTranscriber.transcribe(
                    videoID: videoID,
                    durationSeconds: info.durationSeconds,
                    mode: mode
                ) { done, total, preview in
                    Task { @MainActor [weak self] in
                        guard let self, self.phase == .working("Transcribing with Gemini…") else { return }
                        self.progress = total > 0 ? Double(done) / Double(total) : nil
                        if !preview.isEmpty { self.livePreview = preview }
                    }
                }
                try Task.checkCancellation()
                if !answer.segments.isEmpty {
                    let duration = Double(max(info.durationSeconds, Int(answer.segments.last?.end ?? 0)))
                    let lines = GapFinder.markGaps(applyScriptRule(answer.segments, mode: mode), duration: duration)
                    result = save(info: info, mode: mode, source: .gemini, modelName: answer.model, segments: lines)
                    phase = .finished
                    return
                }
                if engine == .gemini { throw GeminiError.server("It returned no text for this video.") }
                notice = "Gemini returned no text for this video, so Sunlo is transcribing it on your iPhone."
            } catch {
                if error is CancellationError || Task.isCancelled || engine == .gemini { throw error }
                notice = "\(Self.message(for: error)) Transcribing on your iPhone instead."
            }
            transcribeStartedAt = nil
            livePreview = ""
        }

        // 5. Transcribe on the iPhone. Needs a speech model.
        let model = ModelManager.shared.selected
        guard let folder = ModelManager.shared.folder(for: model) else {
            pending = (videoID, mode, engine)
            modelPrompt = model
            phase = .idle
            return
        }

        // The audio is kept on the phone, so playback is instant later and
        // "Transcribe again" doesn't download it twice.
        if AudioLibrary.file(for: videoID) == nil {
            phase = .working("Downloading the audio…")
            progress = 0
        }
        let file = try await AudioLibrary.ensure(videoID: videoID, title: info.title) { fraction in
            Task { @MainActor [weak self] in
                guard let self, self.phase == .working("Downloading the audio…") else { return }
                self.progress = fraction
            }
        }
        try Task.checkCancellation()

        phase = .working(SpeechEngine.shared.isLoaded(model)
                         ? "Starting…"
                         : "Preparing the speech model… The first time can take a few minutes.")
        progress = nil

        let segments = try await SpeechEngine.shared.transcribe(
            audioURL: file,
            mode: mode,
            model: model,
            folder: folder,
            onStart: { [weak self] in
                self?.phase = .working("Transcribing on your iPhone…")
                self?.progress = 0
                self?.transcribeStartedAt = .now
            },
            onProgress: { [weak self] fraction in self?.progress = fraction },
            onPreview: { [weak self] text in self?.livePreview = text }
        )
        try Task.checkCancellation()
        guard !segments.isEmpty else { throw YouTubeError.noSpeech }

        let duration = Double(max(info.durationSeconds, Int(segments.last?.end ?? 0)))
        result = save(info: info, mode: mode, source: .onDevice, modelName: model.title,
                      segments: GapFinder.markGaps(applyScriptRule(segments, mode: mode), duration: duration))
        phase = .finished
    }

    // MARK: - Helpers

    /// "About 4 min left", once there's enough progress to estimate.
    func timeLeftText(now: Date) -> String? {
        guard let started = transcribeStartedAt, let progress, progress > 0.03, progress < 1 else { return nil }
        let elapsed = now.timeIntervalSince(started)
        guard elapsed > 10 else { return nil }
        let left = elapsed * (1 - progress) / progress
        if left < 60 { return "Less than a minute left" }
        let minutes = Int((left / 60).rounded())
        if minutes < 60 { return "About \(minutes) min left" }
        return "About \(minutes / 60) h \(minutes % 60) min left"
    }

    private func applyScriptRule(_ segments: [TranscriptSegment], mode: TranscriptMode) -> [TranscriptSegment] {
        guard mode == .mixed else { return segments }
        return segments.map { segment in
            var fixed = segment
            fixed.text = ScriptFixer.fixMixed(segment.text)
            return fixed
        }
    }

    private func existingTranscript(videoID: String, mode: TranscriptMode, in context: ModelContext) -> Transcript? {
        let modeRaw = mode.rawValue
        var descriptor = FetchDescriptor<Transcript>(
            predicate: #Predicate { $0.videoID == videoID && $0.modeRaw == modeRaw },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func save(info: VideoInfo, mode: TranscriptMode, source: TranscriptSource,
                      modelName: String?, segments: [TranscriptSegment]) -> Transcript {
        let lastEnd = Int(segments.filter { !$0.gap }.last?.end ?? 0)
        let transcript = Transcript(
            videoID: info.videoID,
            title: info.title,
            channel: info.channel,
            durationSeconds: max(info.durationSeconds, lastEnd),
            mode: mode,
            source: source,
            modelName: modelName,
            segments: segments
        )
        context?.insert(transcript)
        try? context?.save()
        return transcript
    }

    private func setScreenAwake(_ awake: Bool) {
        UIApplication.shared.isIdleTimerDisabled = awake
    }

    static func message(for error: Error) -> String {
        if let geminiError = error as? GeminiError {
            return geminiError.errorDescription ?? "Gemini had a problem."
        }
        if let youtubeError = error as? YouTubeError {
            return youtubeError.errorDescription ?? "Something went wrong."
        }
        if let kitError = error as? YouTubeKitError {
            switch kitError {
            case .videoPrivate: return "This video is private."
            case .membersOnly: return "This video is for channel members only."
            case .videoAgeRestricted: return "This video is age-restricted, so Sunlo can't read it."
            case .videoRegionBlocked: return "This video isn't available in your region."
            case .liveStreamError: return YouTubeError.liveNotSupported.errorDescription ?? ""
            case .videoUnavailable: return "This video is unavailable."
            default: return "YouTube didn't let Sunlo read this video right now. Try again in a minute."
            }
        }
        if let urlError = error as? URLError, urlError.code == .notConnectedToInternet {
            return "You're offline. Connect to the internet and try again."
        }
        return "Something went wrong: \(error.localizedDescription)"
    }
}
