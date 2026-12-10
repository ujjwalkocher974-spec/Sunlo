import SwiftData
import SwiftUI

struct TranscribeView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Transcript.createdAt, order: .reverse) private var transcripts: [Transcript]
    @State private var job = TranscribeJob()
    @State private var link = ""
    @State private var path: [Transcript] = []
    @AppStorage("transcriptMode") private var modeRaw = TranscriptMode.mixed.rawValue
    @FocusState private var linkFocused: Bool

    private var mode: TranscriptMode { TranscriptMode(rawValue: modeRaw) ?? .mixed }
    private var videoID: String? { YouTubeLink.videoID(from: link) }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    linkField

                    if let videoID {
                        Color.clear
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .frame(maxWidth: .infinity)
                            .overlay { VideoThumbnail(url: URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg")) }
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    }

                    ModePicker(selection: $modeRaw)

                    Button {
                        linkFocused = false
                        job.start(link: link, mode: mode, context: context)
                    } label: {
                        Label("Transcribe", systemImage: "waveform")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .primaryButton()
                    .disabled(videoID == nil || job.isWorking)

                    JobStatusView(job: job)

                    if !transcripts.isEmpty {
                        recentSection
                    }
                }
                .padding()
                .animation(Theme.motion, value: videoID)
                .animation(Theme.motion, value: job.phase)
            }
            .scrollDismissesKeyboard(.interactively)
            .appScreen()
            .navigationTitle("Transcribe")
            .navigationDestination(for: Transcript.self) { transcript in
                TranscriptView(transcript: transcript)
            }
            .modifier(ModelDownloadAlert(job: job))
            .onChange(of: job.phase) { _, phase in
                if phase == .finished, let transcript = job.result {
                    path.append(transcript)
                    job.reset()
                    link = ""
                }
            }
            .onAppear { startPendingTranscribe() }
            .onChange(of: AppRouter.shared.pendingTranscribe?.videoID) { _, _ in startPendingTranscribe() }
        }
    }

    /// The Transcribe button on a channel video lands here.
    private func startPendingTranscribe() {
        guard let pending = AppRouter.shared.pendingTranscribe else { return }
        AppRouter.shared.pendingTranscribe = nil
        guard !job.isWorking else {
            link = "https://youtu.be/\(pending.videoID)"
            return
        }
        // Already transcribed? Open it instead of doing it again.
        if let existing = transcripts.first(where: { $0.videoID == pending.videoID }) {
            path = [existing]
            return
        }
        path = []
        link = "https://youtu.be/\(pending.videoID)"
        job.start(link: link, mode: mode, context: context)
    }

    private var linkField: some View {
        HStack(spacing: 10) {
            Image(systemName: "link")
                .foregroundStyle(Theme.textSecondary)
            TextField("Paste a YouTube link", text: $link)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.done)
                .focused($linkFocused)
            if !link.isEmpty {
                Button {
                    link = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
            }
            PasteButton(payloadType: String.self) { strings in
                let pasted = strings.first ?? ""
                DispatchQueue.main.async { link = pasted }
            }
            .labelStyle(.iconOnly)
            .buttonBorderShape(.capsule)
            .tint(Color.accentColor)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .glassEffect(.regular.interactive(), in: Capsule())
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            SectionTitle("Recent")
            ForEach(transcripts.prefix(5)) { transcript in
                NavigationLink(value: transcript) {
                    TranscriptRow(transcript: transcript)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The Hindi / English / Hindi + English switch, with the script rule under it.
struct ModePicker: View {
    @Binding var selection: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.xs) {
                ForEach(TranscriptMode.allCases) { mode in
                    let selected = selection == mode.rawValue
                    Button {
                        withAnimation(Theme.motion) { selection = mode.rawValue }
                    } label: {
                        Text(mode.label)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .foregroundStyle(selected ? Color.white : Theme.textPrimary)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(selected ? Glass.regular.tint(Color.accentColor).interactive() : Glass.regular.interactive(),
                                 in: Capsule())
                }
            }
            Text((TranscriptMode(rawValue: selection) ?? .mixed).scriptHint)
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
                .padding(.leading, Theme.Space.xs)
        }
    }
}

/// Progress, timer, live preview and errors for a running transcription.
struct JobStatusView: View {
    let job: TranscribeJob

    var body: some View {
        switch job.phase {
        case .idle, .finished:
            EmptyView()

        case .working(let message):
            VStack(alignment: .leading, spacing: 10) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            if job.progress == nil { ProgressView() }
                            Text(message)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            if let progress = job.progress {
                                Text("\(Int(progress * 100))%")
                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        if let progress = job.progress {
                            ProgressView(value: progress)
                                .tint(Color.accentColor)
                        }
                        HStack {
                            Text("Running for \(TimeFormat.clock(context.date.timeIntervalSince(job.phaseStartedAt)))")
                            Spacer()
                            if let left = job.timeLeftText(now: context.date) {
                                Text(left)
                            }
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                    }
                }
                if let notice = job.notice {
                    Label(notice, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if !job.livePreview.isEmpty {
                    Text(job.livePreview)
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(3)
                }
                footer
            }
            .glassCard()

        case .downloadingModel(let model):
            VStack(alignment: .leading, spacing: 10) {
                let status = ModelManager.shared.status(model)
                HStack {
                    Text("Downloading the \(model.title) speech model…")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if case .downloading(let fraction) = status {
                        Text("\(Int(fraction * 100))%")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                if case .downloading(let fraction) = status {
                    ProgressView(value: fraction)
                        .tint(Color.accentColor)
                } else {
                    ProgressView()
                }
                Text("This happens once. Afterwards Sunlo can transcribe without downloading it again.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                footer
            }
            .glassCard()

        case .failed(let message):
            VStack(alignment: .leading, spacing: 10) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                Button("OK") { job.reset() }
                    .buttonStyle(.glass)
            }
            .glassCard()
        }
    }

    private var footer: some View {
        HStack {
            Text("Keep Sunlo open. The screen stays on until it's done.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Button("Cancel", role: .cancel) { job.cancel() }
                .buttonStyle(.glass)
                .font(.subheadline)
        }
    }
}

/// Asks before downloading a speech model.
struct ModelDownloadAlert: ViewModifier {
    let job: TranscribeJob

    func body(content: Content) -> some View {
        let model = job.modelPrompt
        return content.alert("Download the speech model?", isPresented: .constant(model != nil), presenting: model) { model in
            Button("Download \(model.sizeLabel)") { job.confirmModelDownload() }
            Button("Not now", role: .cancel) { job.declineModelDownload() }
        } message: { model in
            Text("This video has no YouTube captions for the language you picked, so Sunlo will transcribe it on your iPhone. That needs the \(model.title) speech model (\(model.sizeLabel)), downloaded once. Use Wi-Fi and keep Sunlo open while it downloads.")
        }
    }
}

/// A transcript as a glass card, in Recent and in the Library.
struct TranscriptRow: View {
    let transcript: Transcript

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            VideoThumbnail(url: transcript.thumbnailURL)
                .frame(width: 112, height: 63)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(transcript.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    ModeChip(mode: transcript.mode)
                    if transcript.durationSeconds > 0 {
                        Text(TimeFormat.clock(Double(transcript.durationSeconds)))
                            .monospacedDigit()
                    }
                    if !transcript.channel.isEmpty {
                        Text("· \(transcript.channel)").lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .glassCard(padding: 10, radius: 18)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct ModeChip: View {
    let mode: TranscriptMode

    var body: some View {
        Text(mode.shortLabel)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.2), in: Capsule())
            .foregroundStyle(Color.accentColor)
    }
}

struct VideoThumbnail: View {
    let url: URL?

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Rectangle()
                    .fill(Theme.border)
                    .overlay {
                        Image(systemName: "play.rectangle")
                            .foregroundStyle(Theme.textSecondary)
                    }
            }
        }
    }
}
