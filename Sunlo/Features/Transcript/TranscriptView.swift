import SwiftData
import SwiftUI

struct TranscriptView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var allTranscripts: [Transcript]
    @State private var transcript: Transcript
    @State private var chatTarget: ChatTarget?
    @State private var segments: [TranscriptSegment] = []
    private let player = AudioPlayer.shared
    @State private var exportURL: URL?
    @State private var showRetranscribe = false
    @State private var confirmDelete = false
    @State private var copied = false
    @State private var audioBytes: Int64 = 0

    init(transcript: Transcript) {
        _transcript = State(initialValue: transcript)
    }

    private var fullText: String { transcript.plainText(segments: segments) }

    private var playItem: PlayItem {
        PlayItem(videoID: transcript.videoID, title: transcript.title, channel: transcript.channel)
    }

    private var activeIndex: Int? {
        guard player.hasStarted, player.isCurrent(transcript.videoID) else { return nil }
        return segments.lastIndex(where: { $0.start <= player.currentTime + 0.25 })
    }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                TranscriptHeader(transcript: transcript)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                    SegmentRow(segment: segment, isActive: index == activeIndex) {
                        player.play(playItem, from: segment.start)
                    }
                    .id(index)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
                }

                Color.clear
                    .frame(height: 110)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .appScreen()
            .onChange(of: activeIndex) { _, index in
                guard let index, player.isPlaying else { return }
                withAnimation(Theme.motionSlow) { proxy.scrollTo(index, anchor: .center) }
            }
        }
        .navigationTitle("Transcript")
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottom) {
            MiniPlayer(player: player,
                       item: playItem,
                       fallbackDuration: Double(transcript.durationSeconds))
                .padding(.horizontal, Theme.Space.m)
                .padding(.bottom, Theme.Space.s)
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = fullText
                    withAnimation(Theme.motion) { copied = true }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
                .accessibilityLabel("Copy transcript")
                moreMenu
            }
        }
        .onAppear { player.screensWithOwnControls += 1 }
        .onDisappear { player.screensWithOwnControls = max(0, player.screensWithOwnControls - 1) }
        .task(id: transcript.id) {
            segments = transcript.segments
            exportURL = writeExportFile()
            copied = false
            audioBytes = AudioLibrary.size(of: transcript.videoID)
        }
        .onChange(of: player.isLoading) { _, _ in
            audioBytes = AudioLibrary.size(of: transcript.videoID)
        }
        .sheet(isPresented: $showRetranscribe) {
            RetranscribeSheet(videoID: transcript.videoID, initialMode: transcript.mode) { newTranscript in
                transcript = newTranscript
            }
        }
        .sheet(item: $chatTarget) { target in
            ChatView(target: target)
        }
        .confirmationDialog("Delete this transcript?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete transcript", role: .destructive) { deleteTranscript() }
        } message: {
            Text("This can't be undone. You can always transcribe the video again.")
        }
    }

    private var moreMenu: some View {
        Menu {
            Button {
                chatTarget = ChatTarget(playItem)
            } label: {
                Label("Ask AI about this video", systemImage: "sparkles")
            }
            Divider()
            ShareLink(item: fullText) {
                Label("Share text", systemImage: "square.and.arrow.up")
            }
            if let exportURL {
                ShareLink(item: exportURL) {
                    Label("Export as TXT file", systemImage: "doc.plaintext")
                }
            }
            Divider()
            Button {
                showRetranscribe = true
            } label: {
                Label("Transcribe again…", systemImage: "arrow.clockwise")
            }
            Link(destination: transcript.youtubeURL) {
                Label("Open in YouTube", systemImage: "play.rectangle")
            }
            Divider()
            if audioBytes > 0 {
                Button(role: .destructive) {
                    if player.isCurrent(transcript.videoID) { player.stop() }
                    AudioLibrary.delete(videoID: transcript.videoID)
                    audioBytes = 0
                } label: {
                    Label("Delete saved audio (\(ByteFormat.string(audioBytes)))", systemImage: "waveform.slash")
                }
            }
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Label("Delete transcript", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }

    private func writeExportFile() -> URL? {
        let safeTitle = transcript.title
            .components(separatedBy: CharacterSet(charactersIn: "/\\?%*|\"<>:"))
            .joined(separator: "-")
            .prefix(80)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeTitle) (\(transcript.mode.shortLabel)).txt")
        do {
            try fullText.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    private func deleteTranscript() {
        let toDelete = transcript
        let videoID = transcript.videoID
        let othersUseAudio = allTranscripts.contains { $0.videoID == videoID && $0.id != toDelete.id }
        if !othersUseAudio, player.isCurrent(videoID) { player.stop() }
        dismiss()
        // Delete after the screen has closed so nothing reads a deleted item.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            context.delete(toDelete)
            try? context.save()
            if !othersUseAudio { AudioLibrary.delete(videoID: videoID) }
        }
    }
}

private struct TranscriptHeader: View {
    let transcript: Transcript

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VideoThumbnail(url: transcript.thumbnailURL)
                .frame(maxWidth: .infinity)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(transcript.title)
                .font(.title3.weight(.bold))
                .foregroundStyle(Theme.textPrimary)
            HStack(spacing: 6) {
                if !transcript.channel.isEmpty { Text(transcript.channel) }
                if transcript.durationSeconds > 0 {
                    Text("· \(TimeFormat.clock(Double(transcript.durationSeconds)))")
                }
            }
            .font(.subheadline)
            .foregroundStyle(Theme.textSecondary)
            HStack(spacing: 6) {
                ModeChip(mode: transcript.mode)
                Text(transcript.sourceDescription)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            if transcript.gapCount > 0 {
                Label("\(transcript.gapCount) stretch\(transcript.gapCount == 1 ? "" : "es") with no text. Check the ⚠ lines before relying on this transcript.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }
            Text("Tap any line to play from that moment.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary.opacity(0.8))
        }
        .glassCard(padding: 12)
    }
}

/// One line of the transcript. Tapping anywhere on it plays from its time.
private struct SegmentRow: View {
    let segment: TranscriptSegment
    let isActive: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                Text(TimeFormat.clock(segment.start))
                    .font(.footnote.monospacedDigit().weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(isActive ? Color.accentColor : Color.accentColor.opacity(0.16), in: Capsule())
                    .foregroundStyle(isActive ? Color.white : Color.accentColor)

                if segment.gap {
                    Label(segment.gapLabel, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .multilineTextAlignment(.leading)
                } else {
                    Text(segment.text)
                        .font(.body)
                        .foregroundStyle(isActive ? Theme.textPrimary : Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 8)
            .background {
                if isActive {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.accentColor.opacity(0.12))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Theme.motion, value: isActive)
    }
}

/// The floating glass player at the bottom of the transcript.
private struct MiniPlayer: View {
    let player: AudioPlayer
    let item: PlayItem
    let fallbackDuration: Double

    var body: some View {
        let current = player.isCurrent(item.videoID)
        let duration = current && player.duration > 0 ? player.duration : fallbackDuration
        let time = current ? player.currentTime : 0
        let playing = current && player.isPlaying
        let loading = current && player.isLoading

        VStack(spacing: 8) {
            if current, let progress = player.loadProgress {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Getting the audio…")
                        Spacer()
                        Text("\(Int(progress * 100))%").monospacedDigit()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    ProgressView(value: progress)
                        .tint(Color.accentColor)
                }
            } else {
                ProgressView(value: duration > 0 ? min(time / duration, 1) : 0)
                    .tint(Color.accentColor)
            }
            HStack(spacing: 20) {
                Button { player.skip(-15) } label: {
                    Image(systemName: "gobackward.15")
                }
                .disabled(!(current && player.hasStarted))

                Button { player.toggle(item) } label: {
                    ZStack {
                        Circle().fill(Color.accentColor)
                        if loading && player.loadProgress == nil {
                            ProgressView().tint(.white)
                        } else if loading {
                            Image(systemName: "arrow.down")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.white)
                        } else {
                            Image(systemName: playing ? "pause.fill" : "play.fill")
                                .font(.title3)
                                .foregroundStyle(.white)
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .frame(width: 48, height: 48)
                }

                Button { player.skip(15) } label: {
                    Image(systemName: "goforward.15")
                }
                .disabled(!(current && player.hasStarted))

                Spacer()

                Text("\(TimeFormat.clock(time)) / \(TimeFormat.clock(duration))")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)

                if current && player.hasStarted {
                    Button { player.showFullPlayer = true } label: {
                        Image(systemName: "chevron.up.circle")
                    }
                    .accessibilityLabel("Open player: speed, sleep timer, save")
                }
            }
            .font(.title3)
            .buttonStyle(.plain)
            .foregroundStyle(Theme.textPrimary)

            if current, let error = player.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.m)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

/// "Transcribe again": forces an on-iPhone transcription, in any mode.
private struct RetranscribeSheet: View {
    let videoID: String
    let onFinish: (Transcript) -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var job = TranscribeJob()
    @State private var modeRaw: String
    @State private var useGemini = GeminiSettings.hasKey

    init(videoID: String, initialMode: TranscriptMode, onFinish: @escaping (Transcript) -> Void) {
        self.videoID = videoID
        self.onFinish = onFinish
        _modeRaw = State(initialValue: initialMode.rawValue)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    ModePicker(selection: $modeRaw)
                    if GeminiSettings.hasKey {
                        Picker("Engine", selection: $useGemini) {
                            Text("Gemini (cloud)").tag(true)
                            Text("On iPhone").tag(false)
                        }
                        .pickerStyle(.segmented)
                    }
                    Text(useGemini
                         ? "Gemini transcribes it in the cloud from the YouTube link. Best for Hindi and Hindi + English. The current transcript is kept."
                         : "Sunlo transcribes the audio on your iPhone with the \(ModelManager.shared.selected.title) model, even if YouTube has captions. The current transcript is kept. Change the model in Settings.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                    Button {
                        job.start(link: videoID,
                                  mode: TranscriptMode(rawValue: modeRaw) ?? .mixed,
                                  engine: useGemini ? .gemini : .onDevice,
                                  context: context)
                    } label: {
                        Label(useGemini ? "Transcribe with Gemini" : "Transcribe on iPhone", systemImage: "waveform")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .primaryButton()
                    .disabled(job.isWorking)

                    JobStatusView(job: job)
                }
                .padding()
            }
            .appScreen()
            .navigationTitle("Transcribe again")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        job.cancel()
                        dismiss()
                    }
                }
            }
            .modifier(ModelDownloadAlert(job: job))
            .onChange(of: job.phase) { _, phase in
                if phase == .finished, let transcript = job.result {
                    onFinish(transcript)
                    dismiss()
                }
            }
            .interactiveDismissDisabled(job.isWorking)
        }
    }
}
