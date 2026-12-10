import SwiftUI

/// Phase 2: paste a link and listen. Also "Continue listening" and the
/// audio saved on the phone.
struct ListenView: View {
    @State private var link = ""
    @State private var resolving = false
    @State private var errorText: String?
    @State private var saved: [AudioLibrary.SavedAudio] = []
    @State private var confirmDelete: AudioLibrary.SavedAudio?
    @FocusState private var linkFocused: Bool
    private let player = AudioPlayer.shared
    private let history = PlaybackHistory.shared

    private var videoID: String? { YouTubeLink.videoID(from: link) }

    var body: some View {
        NavigationStack {
            List {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    linkField
                    Button {
                        listen()
                    } label: {
                        HStack(spacing: 8) {
                            if resolving {
                                ProgressView().tint(.white)
                                Text("Opening…")
                            } else {
                                Image(systemName: "play.fill")
                                Text("Play audio")
                            }
                        }
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Color.accentColor.opacity(videoID == nil ? 0.35 : 1),
                                    in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(videoID == nil || resolving)
                    .sensoryFeedback(.impact, trigger: resolving)
                    if !link.isEmpty, videoID == nil {
                        Label("That isn't a YouTube video link. Copy the link from YouTube's Share button.",
                              systemImage: "exclamationmark.circle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    Text("Starts in a few seconds and keeps playing with the screen off.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
                .plainRow(top: 8)

                if !history.entries.isEmpty {
                    SectionTitle("Continue listening")
                        .plainRow(top: 12)
                    ForEach(history.entries.prefix(20)) { entry in
                        HistoryRow(entry: entry, isCurrent: player.isCurrent(entry.videoID), isPlaying: player.isCurrent(entry.videoID) && player.isPlaying)
                            .onTapGesture { play(entry.videoID, title: entry.title, channel: entry.channel) }
                            .plainRow()
                            .swipeActions {
                                Button("Remove", role: .destructive) { history.remove(entry.videoID) }
                            }
                    }
                }

                if !saved.isEmpty {
                    SectionTitle("Saved audio")
                        .plainRow(top: 12)
                    ForEach(saved) { audio in
                        SavedAudioRow(audio: audio, isPlaying: player.isCurrent(audio.videoID) && player.isPlaying)
                            .onTapGesture {
                                let channel = history.entry(for: audio.videoID)?.channel ?? ""
                                play(audio.videoID, title: audio.title, channel: channel)
                            }
                            .plainRow()
                            .swipeActions {
                                Button("Delete", role: .destructive) { confirmDelete = audio }
                            }
                    }
                    Text("Swipe left to delete. Saved audio is also in the Files app: On My iPhone → Sunlo → Audio.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .plainRow(top: 4)
                }

                if history.entries.isEmpty && saved.isEmpty {
                    ContentUnavailableView("Nothing here yet",
                                           systemImage: "headphones",
                                           description: Text("Paste a YouTube link above to listen to it as audio."))
                        .plainRow(top: 24)
                }

                Color.clear.frame(height: 20).plainRow()
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .appScreen()
            .navigationTitle("Listen")
            .task { refreshSaved() }
            .onChange(of: player.isLoading) { _, _ in refreshSaved() }
            .onChange(of: player.savedVersion) { _, _ in refreshSaved() }
            .confirmationDialog("Delete this audio?",
                                isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                                titleVisibility: .visible,
                                presenting: confirmDelete) { audio in
                Button("Delete \(ByteFormat.string(audio.size))", role: .destructive) {
                    if player.isCurrent(audio.videoID) { player.stop() }
                    AudioLibrary.delete(videoID: audio.videoID)
                    refreshSaved()
                }
            } message: { _ in
                Text("Transcripts are kept. The audio downloads again if you play it.")
            }
        }
    }

    private var linkField: some View {
        HStack(spacing: 10) {
            Image(systemName: "link")
                .foregroundStyle(Theme.textSecondary)
            TextField("Paste a YouTube link", text: $link)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.go)
                .focused($linkFocused)
                .onSubmit { listen() }
            if !link.isEmpty {
                Button {
                    link = ""
                    errorText = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
            }
            PasteButton(payloadType: String.self) { strings in
                let pasted = strings.first ?? ""
                DispatchQueue.main.async {
                    link = pasted
                    errorText = nil
                }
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

    /// Opens the player straight away; the title fills in a moment later.
    private func listen() {
        guard let id = videoID, !resolving else { return }
        linkFocused = false
        errorText = nil
        resolving = true
        let known = history.entry(for: id)
        play(id, title: known?.title ?? "Loading…", channel: known?.channel ?? "")
        link = ""
        resolving = false
        Task {
            do {
                let info = try await YouTubePage.fetchInfo(videoID: id)
                if info.isLive {
                    if player.isCurrent(id) { player.stop() }
                    errorText = "Live streams can't be played here. Try again after the stream has ended."
                    return
                }
                player.updateDetails(PlayItem(videoID: id, title: info.title, channel: info.channel))
            } catch let error as YouTubeError {
                if case .videoUnavailable(let reason) = error {
                    if player.isCurrent(id) { player.stop() }
                    errorText = reason
                } else if known == nil {
                    player.updateDetails(PlayItem(videoID: id, title: "YouTube video", channel: ""))
                }
            } catch {
                if known == nil {
                    player.updateDetails(PlayItem(videoID: id, title: "YouTube video", channel: ""))
                }
            }
        }
    }

    private func play(_ videoID: String, title: String, channel: String) {
        player.play(PlayItem(videoID: videoID, title: title, channel: channel), from: nil)
        player.showFullPlayer = true
    }

    private func refreshSaved() {
        saved = AudioLibrary.allSaved()
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry
    let isCurrent: Bool
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            ZStack(alignment: .bottomLeading) {
                VideoThumbnail(url: URL(string: "https://i.ytimg.com/vi/\(entry.videoID)/mqdefault.jpg"))
                    .frame(width: 104, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 104 * entry.progress, height: 3)
                    .padding(.bottom, 1)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if isPlaying {
                        Image(systemName: "waveform")
                            .symbolEffect(.variableColor.iterative)
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(entry.remainingText)
                    if !entry.channel.isEmpty {
                        Text("· \(entry.channel)").lineLimit(1)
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

private struct SavedAudioRow: View {
    let audio: AudioLibrary.SavedAudio
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: isPlaying ? "waveform" : "music.note")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .symbolEffect(.variableColor.iterative, isActive: isPlaying)
                .frame(width: 40, height: 40)
                .glassEffect(.regular, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(audio.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                Text(ByteFormat.string(audio.size))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .glassCard(padding: 10, radius: 18)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

extension View {
    /// A list row with no background or separator, for glass layouts.
    func plainRow(top: CGFloat = 5) -> some View {
        self
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: top, leading: 16, bottom: 5, trailing: 16))
    }
}
