import SwiftData
import SwiftUI

struct TranscriptView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var transcript: Transcript
    @State private var segments: [TranscriptSegment] = []
    @State private var player = AudioPlayer()
    @State private var exportURL: URL?
    @State private var showRetranscribe = false
    @State private var confirmDelete = false
    @State private var copied = false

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
                Section {
                    TranscriptHeader(transcript: transcript, onPlay: {
                        player.toggle(videoID: transcript.videoID)
                    })
                    .listRowSeparator(.hidden)
                }
                Section {
                    ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                        SegmentRow(segment: segment, isActive: index == activeIndex) {
                            player.play(videoID: transcript.videoID, from: segment.start)
                        }
                        .id(index)
                    }
                }
            }
            .listStyle(.plain)
            .onChange(of: activeIndex) { _, index in
                guard let index, player.isPlaying else { return }
                withAnimation { proxy.scrollTo(index, anchor: .center) }
            }
        }
        .navigationTitle("Transcript")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            MiniPlayer(player: player,
                       videoID: transcript.videoID,
                       fallbackDuration: Double(transcript.durationSeconds))
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = fullText
                    copied = true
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
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Label("Delete", systemImage: "trash")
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
        player.stop()
        dismiss()
        // Delete after the screen has closed so nothing reads a deleted item.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            context.delete(toDelete)
            try? context.save()
        }
    }
}

private struct TranscriptHeader: View {
    let transcript: Transcript
    let onPlay: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VideoThumbnail(url: transcript.thumbnailURL)
                .frame(maxWidth: .infinity)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(transcript.title)
                .font(.title3.weight(.semibold))
            HStack(spacing: 6) {
                if !transcript.channel.isEmpty { Text(transcript.channel) }
                if transcript.durationSeconds > 0 {
                    Text("· \(TimeFormat.clock(Double(transcript.durationSeconds)))")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ModeChip(mode: transcript.mode)
                Text(transcript.sourceDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("Tap a time to play from that moment.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }
}

private struct SegmentRow: View {
    let segment: TranscriptSegment
    let isActive: Bool
    let onTap: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button(action: onTap) {
                Text(TimeFormat.clock(segment.start))
                    .font(.footnote.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(isActive ? Color.accentColor : Color.accentColor.opacity(0.12), in: Capsule())
                    .foregroundStyle(isActive ? Color.white : Color.accentColor)
            }
            .buttonStyle(.borderless)

            Text(segment.text)
                .font(.body)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .listRowBackground(isActive ? Color.accentColor.opacity(0.07) : Color.clear)
    }
}

private struct MiniPlayer: View {
    let player: AudioPlayer
    let videoID: String
    let fallbackDuration: Double

    var body: some View {
        let duration = player.duration > 0 ? player.duration : fallbackDuration
        VStack(spacing: 8) {
            ProgressView(value: duration > 0 ? min(player.currentTime / duration, 1) : 0)
                .tint(Color.accentColor)
            HStack(spacing: 22) {
                Button { player.skip(-15) } label: {
                    Image(systemName: "gobackward.15")
                }
                .disabled(!player.hasStarted)

                Button { player.toggle(videoID: videoID) } label: {
                    ZStack {
                        if player.isLoading {
                            ProgressView()
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.title2)
                        }
                    }
                    .frame(width: 44, height: 44)
                }

                Button { player.skip(15) } label: {
                    Image(systemName: "goforward.15")
                }
                .disabled(!player.hasStarted)

                Spacer()

                Text("\(TimeFormat.clock(player.currentTime)) / \(TimeFormat.clock(duration))")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .font(.title3)
            if let error = player.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(.bar)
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
                VStack(alignment: .leading, spacing: 20) {
                    ModePicker(selection: $modeRaw)
                    Text("Sunlo will transcribe the audio on your iPhone with the \(ModelManager.shared.selected.title) model, even if YouTube has captions. The current transcript is kept.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(job.isWorking)

                    JobStatusView(job: job)
                }
                .padding()
            }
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
