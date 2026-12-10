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
                VStack(alignment: .leading, spacing: 20) {
                    linkField

                    if let videoID {
                        VideoThumbnail(url: URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg"))
                            .frame(maxWidth: .infinity)
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .transition(.opacity)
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
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(videoID == nil || job.isWorking)

                    JobStatusView(job: job)

                    if !transcripts.isEmpty {
                        recentSection
                    }
                }
                .padding()
                .animation(.default, value: videoID)
            }
            .scrollDismissesKeyboard(.interactively)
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
        }
    }

    private var linkField: some View {
        HStack(spacing: 10) {
            Image(systemName: "link")
                .foregroundStyle(.secondary)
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
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
            PasteButton(payloadType: String.self) { strings in
                let pasted = strings.first ?? ""
                DispatchQueue.main.async { link = pasted }
            }
            .labelStyle(.iconOnly)
            .buttonBorderShape(.capsule)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recent")
                .font(.title3.weight(.semibold))
                .padding(.top, 8)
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
        VStack(alignment: .leading, spacing: 8) {
            Picker("Language", selection: $selection) {
                ForEach(TranscriptMode.allCases) { mode in
                    Text(mode.label).tag(mode.rawValue)
                }
            }
            .pickerStyle(.segmented)
            Text((TranscriptMode(rawValue: selection) ?? .mixed).scriptHint)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// Progress, live preview and errors for a running transcription.
struct JobStatusView: View {
    let job: TranscribeJob

    var body: some View {
        switch job.phase {
        case .idle, .finished:
            EmptyView()

        case .working(let message):
            card {
                HStack(spacing: 10) {
                    if job.progress == nil { ProgressView() }
                    Text(message).font(.subheadline.weight(.medium))
                    Spacer()
                    if let progress = job.progress {
                        Text("\(Int(progress * 100))%")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                if let progress = job.progress {
                    ProgressView(value: progress)
                }
                if !job.livePreview.isEmpty {
                    Text(job.livePreview)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                footer
            }

        case .downloadingModel(let model):
            card {
                let status = ModelManager.shared.status(model)
                HStack {
                    Text("Downloading the \(model.title) speech model…")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    if case .downloading(let fraction) = status {
                        Text("\(Int(fraction * 100))%")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                if case .downloading(let fraction) = status {
                    ProgressView(value: fraction)
                } else {
                    ProgressView()
                }
                Text("This happens once. Afterwards Sunlo can transcribe without downloading it again.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                footer
            }

        case .failed(let message):
            card {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                Button("OK") { job.reset() }
                    .buttonStyle(.bordered)
            }
        }
    }

    private var footer: some View {
        HStack {
            Text("Keep Sunlo open. The screen stays on until it's done.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", role: .cancel) { job.cancel() }
                .font(.subheadline)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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

/// A row in Recent and in the Library.
struct TranscriptRow: View {
    let transcript: Transcript

    var body: some View {
        HStack(spacing: 12) {
            VideoThumbnail(url: transcript.thumbnailURL)
                .frame(width: 112, height: 63)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(transcript.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    ModeChip(mode: transcript.mode)
                    if transcript.durationSeconds > 0 {
                        Text(TimeFormat.clock(Double(transcript.durationSeconds)))
                    }
                    if !transcript.channel.isEmpty {
                        Text("· \(transcript.channel)").lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

struct ModeChip: View {
    let mode: TranscriptMode

    var body: some View {
        Text(mode.shortLabel)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.14), in: Capsule())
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
                    .fill(.quaternary)
                    .overlay {
                        Image(systemName: "play.rectangle")
                            .foregroundStyle(.tertiary)
                    }
            }
        }
    }
}
