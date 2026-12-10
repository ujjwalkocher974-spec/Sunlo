import SwiftData
import SwiftUI

struct TranscriptView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var allTranscripts: [Transcript]
    @State private var transcript: Transcript
    @State private var segments: [TranscriptSegment] = []
    @State private var player = AudioPlayer()
    @State private var exportURL: URL?
    @State private var showRetranscribe = false
    @State private var confirmDelete = false
    @State private var copied = false
    @State private var audioBytes: Int64 = 0

    init(transcript: Transcript) {
        _transcript = State(initialValue: transcript)
    }

    private var fullText: String { transcript.plainText(segments: segments) }

    private var activeIndex: Int? {
        guard player.hasStarted else { return nil }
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
                        player.play(videoID: transcript.videoID, title: transcript.title, from: segment.start)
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
                       videoID: transcript.videoID,
                       title: transcript.title,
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
        .task(id: transcript.id) {
            segments = transcript.segments
            exportURL = writeExportFile()
            copied = false
            audioBytes = AudioLibrary.size(of: transcript.videoID)
        }
        .onChange(of: player.isLoading) { _, _ in
            audioBytes = AudioLibrary.size(of: transcript.videoID)
        }
        .onDisappear { player.stop() }
        .sheet(isPresented: $showRetranscribe) {
            RetranscribeSheet(videoID: transcript.videoID, initialMode: transcript.mode) { newTranscript in
                player.stop()
                transcript = newTranscript
            }
        }
        .confirmationDialog("Delete this transcript?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete transcript", role: .destructive) { deleteTranscript() }
        } message: {
            Text("This can't be undone. You can always transcribe the video again.")
        }
    }

    private var moreMenu: some View {
        Menu {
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
                    player.stop()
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
        player.stop()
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

                Text(segment.text)
                    .font(.body)
                    .foregroundStyle(isActive ? Theme.textPrimary : Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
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
    let videoID: String
    let title: String
    let fallbackDuration: Double

    var body: some View {
        let duration = player.duration > 0 ? player.duration : fallbackDuration
        VStack(spacing: 8) {
            if let progress = player.loadProgress {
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
                ProgressView(value: duration > 0 ? min(player.currentTime / duration, 1) : 0)
                    .tint(Color.accentColor)
            }
            HStack(spacing: 20) {
                Button { player.skip(-15) } label: {
                    Image(systemName: "gobackward.15")
                }
                .disabled(!player.hasStarted)

                Button { player.toggle(videoID: videoID, title: title) } label: {
                    ZStack {
                        Circle().fill(Color.accentColor)
                        if player.isLoading && player.loadProgress == nil {
                            ProgressView().tint(.white)
                        } else if player.isLoading {
                            Image(systemName: "arrow.down")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.white)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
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
                .disabled(!player.hasStarted)

                Spacer()

                Text("\(TimeFormat.clock(player.currentTime)) / \(TimeFormat.clock(duration))")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }
            .font(.title3)
            .buttonStyle(.plain)
            .foregroundStyle(Theme.textPrimary)

            if let error = player.errorMessage {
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
                    Text("Sunlo will transcribe the audio on your iPhone with the \(ModelManager.shared.selected.title) model, even if YouTube has captions. The current transcript is kept. Change the model in Settings.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                    Button {
                        job.start(link: videoID,
                                  mode: TranscriptMode(rawValue: modeRaw) ?? .mixed,
                                  forceOnDevice: true,
                                  context: context)
                    } label: {
                        Label("Transcribe on iPhone", systemImage: "waveform")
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
