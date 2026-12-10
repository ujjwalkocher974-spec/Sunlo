import SwiftUI

/// Phase 3: your channels. Paste a channel link to add it; tap Refresh to
/// see what's new. Nothing refreshes or transcribes by itself.
struct ChannelsView: View {
    private let store = ChannelStore.shared
    private let player = AudioPlayer.shared
    private let router = AppRouter.shared
    @State private var link = ""
    @State private var adding = false
    @State private var addError: String?
    @State private var filter: String?          // a channel ID, or nil for all
    @State private var showManage = false
    @State private var chatTarget: ChatTarget?
    @FocusState private var linkFocused: Bool

    private var shown: [FeedVideo] {
        guard let filter else { return store.videos }
        return store.videos.filter { $0.channelID == filter }
    }

    var body: some View {
        NavigationStack {
            List {
                addSection.plainRow(top: 8)

                if !store.channels.isEmpty {
                    channelChips
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    refreshLine.plainRow(top: 4)
                }

                let newVideos = shown.filter(\.isNew)
                let earlier = shown.filter { !$0.isNew }

                if !newVideos.isEmpty {
                    HStack {
                        SectionTitle("New (\(newVideos.count))")
                        Spacer()
                        Button("Mark all seen") { store.markAllSeen() }
                            .font(.footnote.weight(.semibold))
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                    }
                    .plainRow(top: 12)
                    ForEach(newVideos) { videoRow($0) }
                }

                if !earlier.isEmpty {
                    SectionTitle(newVideos.isEmpty ? "Latest videos" : "Earlier")
                        .plainRow(top: 12)
                    ForEach(earlier) { videoRow($0) }
                }

                if store.channels.isEmpty {
                    ContentUnavailableView {
                        Label("No channels yet", systemImage: "dot.radiowaves.left.and.right")
                    } description: {
                        Text("Paste a channel link above, like youtube.com/@channelname, or a link to any of its videos. Shorts are hidden.")
                    }
                    .plainRow(top: 24)
                }

                Color.clear.frame(height: 20).plainRow()
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .appScreen()
            .navigationTitle("Channels")
            .toolbar {
                if !store.channels.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            showManage = true
                        } label: {
                            Label("Your channels", systemImage: "list.bullet")
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await store.refresh() }
                        } label: {
                            if store.isRefreshing {
                                ProgressView()
                            } else {
                                Label("Refresh", systemImage: "arrow.clockwise")
                            }
                        }
                        .disabled(store.isRefreshing)
                    }
                }
            }
            .sheet(isPresented: $showManage) {
                ManageChannelsView()
                    .presentationDetents([.medium, .large])
            }
            .sheet(item: $chatTarget) { target in
                ChatView(target: target)
            }
        }
    }

    // MARK: - Pieces

    private var addSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .foregroundStyle(Theme.textSecondary)
                TextField("Paste a channel link", text: $link)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.done)
                    .focused($linkFocused)
                    .onSubmit { add() }
                if adding {
                    ProgressView().padding(.horizontal, 8)
                } else if link.isEmpty {
                    PasteButton(payloadType: String.self) { strings in
                        let pasted = strings.first ?? ""
                        DispatchQueue.main.async {
                            link = pasted
                            add()
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.capsule)
                    .tint(Color.accentColor)
                } else {
                    Button("Add") { add() }
                        .buttonStyle(.glassProminent)
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .glassEffect(.regular.interactive(), in: Capsule())

            if let addError {
                Label(addError, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var channelChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "All", avatar: nil, selected: filter == nil) { filter = nil }
                ForEach(store.channels) { channel in
                    chip(title: channel.title, avatar: channel.avatarURL, selected: filter == channel.id,
                         warning: channel.lastError != nil) {
                        filter = filter == channel.id ? nil : channel.id
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func chip(title: String, avatar: String?, selected: Bool, warning: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let avatar, let url = URL(string: avatar) {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Circle().fill(Theme.border)
                    }
                    .frame(width: 22, height: 22)
                    .clipShape(Circle())
                }
                Text(title).lineLimit(1)
                if warning {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(selected ? Color.white : Theme.textPrimary)
            .padding(.leading, avatar == nil ? 14 : 6)
            .padding(.trailing, 14)
            .padding(.vertical, 7)
            .glassEffect(selected ? Glass.regular.tint(Color.accentColor).interactive() : Glass.regular.interactive(),
                         in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var refreshLine: some View {
        Group {
            if store.isRefreshing {
                Text("Checking \(store.refreshDone) of \(store.channels.count) channels…")
            } else if let last = store.lastRefresh {
                Text("Last refreshed \(last.formatted(.relative(presentation: .named))). Tap ↻ to check for new videos.")
            } else {
                Text("Tap ↻ to check your channels for new videos.")
            }
        }
        .font(.footnote)
        .foregroundStyle(Theme.textSecondary)
    }

    private func videoRow(_ video: FeedVideo) -> some View {
        FeedVideoRow(
            video: video,
            isPlaying: player.isCurrent(video.id) && player.isPlaying,
            onTranscribe: { router.transcribe(video.playItem) },
            onAudio: {
                player.play(video.playItem, from: nil)
                player.showFullPlayer = true
            },
            onAsk: { chatTarget = ChatTarget(video.playItem) }
        )
        .plainRow()
    }

    private func add() {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !adding else { return }
        linkFocused = false
        addError = nil
        adding = true
        Task {
            do {
                let channel = try await store.add(link: text)
                link = ""
                filter = nil
                if let error = store.channels.first(where: { $0.id == channel.id })?.lastError {
                    addError = "Added \(channel.title), but: \(error)"
                }
            } catch {
                addError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            adding = false
        }
    }
}

private struct FeedVideoRow: View {
    let video: FeedVideo
    let isPlaying: Bool
    let onTranscribe: () -> Void
    let onAudio: () -> Void
    let onAsk: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(alignment: .top, spacing: Theme.Space.m) {
                ZStack(alignment: .bottomTrailing) {
                    VideoThumbnail(url: video.thumbnailURL)
                        .frame(width: 128, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    if let seconds = video.durationSeconds {
                        Text(TimeFormat.clock(Double(seconds)))
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                            .padding(4)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(video.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(3)
                    HStack(spacing: 6) {
                        if video.isNew {
                            Text("NEW")
                                .font(.caption2.weight(.heavy))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor, in: Capsule())
                        }
                        Text(video.published.formatted(.relative(presentation: .named)))
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    Text(video.channelTitle)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    action("Transcribe", symbol: "text.quote", run: onTranscribe)
                    action(isPlaying ? "Playing" : "Audio", symbol: isPlaying ? "waveform" : "headphones", run: onAudio)
                    action("Ask AI", symbol: "sparkles", run: onAsk)
                }
            }
        }
        .glassCard(padding: 12, radius: 20)
    }

    private func action(_ title: String, symbol: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: symbol)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .foregroundStyle(Theme.textPrimary)
                .glassEffect(.regular.interactive(), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The list of channels you follow, with swipe to remove.
private struct ManageChannelsView: View {
    private let store = ChannelStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.channels) { channel in
                    HStack(spacing: Theme.Space.m) {
                        AsyncImage(url: URL(string: channel.avatarURL ?? "")) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Circle().fill(Theme.border)
                        }
                        .frame(width: 40, height: 40)
                        .clipShape(Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(channel.title).font(.body.weight(.semibold))
                            if let error = channel.lastError {
                                Text(error).font(.caption).foregroundStyle(.orange)
                            } else {
                                Text("\(store.videos.filter { $0.channelID == channel.id }.count) videos")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    .swipeActions {
                        Button("Remove", role: .destructive) { store.remove(channel.id) }
                    }
                }
                Text("Swipe left on a channel to remove it.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .listRowBackground(Color.clear)
            }
            .navigationTitle("Your channels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
