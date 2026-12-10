import SwiftData
import SwiftUI
import UIKit

/// Phase 4: ask questions about one video. Gemini answers from the
/// transcript and cites timestamps; tap one to hear that moment.
struct ChatView: View {
    let target: ChatTarget

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var messages: [ChatMessage] = []
    @State private var context: VideoContext?
    @State private var loadingContext = true
    @State private var question = ""
    @State private var thinking = false
    @State private var errorText: String?
    @State private var askTask: Task<Void, Never>?
    @State private var showPlayer = false
    @State private var handoffURL: URL?
    @FocusState private var inputFocused: Bool
    private let player = AudioPlayer.shared

    private var item: PlayItem { target.item }
    private var hasKey: Bool { GeminiSettings.hasKey }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.Space.m) {
                        header
                        if !hasKey { noKeyCard }
                        if messages.isEmpty && hasKey { quickPrompts }
                        ForEach(messages) { message in
                            MessageBubble(message: message, onSeek: seek)
                                .id(message.id)
                        }
                        if thinking {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text(context?.source == .video ? "Watching the video and thinking…" : "Thinking…")
                                    .font(.footnote)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .padding(.vertical, 6)
                            .id("thinking")
                        }
                        if let errorText {
                            Label(errorText, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                        if !messages.isEmpty && hasKey && !thinking { quickPrompts }
                        Color.clear.frame(height: 8).id("bottom")
                    }
                    .padding()
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messages.count) { _, _ in
                    withAnimation(Theme.motion) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: thinking) { _, value in
                    if value { withAnimation(Theme.motion) { proxy.scrollTo("thinking", anchor: .bottom) } }
                }
            }
            .appScreen()
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 6) {
                    if player.isCurrent(item.videoID) {
                        MiniPlayerBar(alwaysShow: true) { showPlayer = true }
                    }
                    if hasKey { inputBar }
                }
                .padding(.bottom, 6)
            }
            .navigationTitle("Ask AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        if let handoffURL {
                            ShareLink(item: handoffURL) {
                                Label("Continue in Claude (share file)", systemImage: "arrow.up.forward.app")
                            }
                        }
                        Button {
                            UIPasteboard.general.string = GeminiChat.claudeHandoff(item: item, context: context, messages: messages)
                        } label: {
                            Label("Copy everything for Claude", systemImage: "doc.on.doc")
                        }
                        if !messages.isEmpty {
                            Divider()
                            Button(role: .destructive) {
                                askTask?.cancel()
                                messages = []
                                ChatStore.save([], for: item.videoID)
                                prepareHandoff()
                            } label: {
                                Label("Clear this chat", systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showPlayer) {
                NowPlayingView().presentationDragIndicator(.visible)
            }
            .environment(\.openURL, OpenURLAction { url in
                if url.scheme == "sunlo", url.host == "seek",
                   let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                       .queryItems?.first(where: { $0.name == "t" })?.value,
                   let seconds = Double(value) {
                    seek(seconds)
                    return .handled
                }
                return .systemAction
            })
            .task { await loadContext() }
            .onDisappear { askTask?.cancel() }
        }
    }

    // MARK: - Pieces

    private var header: some View {
        HStack(spacing: Theme.Space.m) {
            VideoThumbnail(url: URL(string: "https://i.ytimg.com/vi/\(item.videoID)/mqdefault.jpg"))
                .frame(width: 96, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                Group {
                    if loadingContext {
                        Text("Reading the transcript…")
                    } else if let context {
                        Text(context.label)
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            }
        }
        .glassCard(padding: 10, radius: 18)
    }

    private var noKeyCard: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Label("Add your free Gemini key", systemImage: "key.fill")
                .font(.headline)
            Text("Ask AI uses Google's free Gemini. Add a key in Settings → Gemini (it takes 2 minutes and costs nothing).")
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
            Text("You can still use Continue in Claude in the ••• menu: it hands the transcript to the Claude app.")
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
        }
        .glassCard()
    }

    private var quickPrompts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(GeminiChat.quickPrompts, id: \.self) { prompt in
                        Button {
                            send(prompt.prompt, shown: prompt.title)
                        } label: {
                            Label(prompt.title, systemImage: prompt.symbol)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(thinking || loadingContext)
                    }
                }
            }
        }
        .scrollClipDisabled()
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask about this video…", text: $question, axis: .vertical)
                .lineLimit(1...5)
                .focused($inputFocused)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            Button {
                if thinking {
                    askTask?.cancel()
                } else {
                    send(question, shown: nil)
                }
            } label: {
                Image(systemName: thinking ? "stop.fill" : "arrow.up")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.accentColor, in: Circle())
            }
            .disabled(!thinking && (question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || loadingContext))
        }
        .padding(.horizontal, Theme.Space.m)
    }

    // MARK: - Actions

    private func loadContext() async {
        messages = ChatStore.load(item.videoID)
        let id = item.videoID
        var descriptor = FetchDescriptor<Transcript>(predicate: #Predicate { $0.videoID == id },
                                                     sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        descriptor.fetchLimit = 1
        if let transcript = try? modelContext.fetch(descriptor).first {
            context = .from(segments: transcript.segments, source: .transcript)
        } else if let captions = await VideoContext.captions(videoID: id) {
            context = captions
        } else {
            context = VideoContext(source: .video, lines: "", lineCount: 0)
        }
        loadingContext = false
        prepareHandoff()
    }

    private func send(_ text: String, shown: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !thinking, let context else { return }
        inputFocused = false
        errorText = nil
        let history = messages
        // Quick prompts show their short name; the full instruction is sent.
        messages.append(ChatMessage(role: .user, text: shown ?? trimmed))
        if shown == nil { question = "" }
        thinking = true
        askTask = Task {
            do {
                let answer = try await GeminiChat.ask(question: trimmed, history: history, context: context, item: item)
                messages.append(ChatMessage(role: .model, text: answer))
                ChatStore.save(messages, for: item.videoID)
                prepareHandoff()
            } catch is CancellationError {
                if messages.last?.role == .user { messages.removeLast() }
            } catch {
                errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                if messages.last?.role == .user, let last = messages.popLast(), shown == nil {
                    question = last.text       // give the question back to retry
                }
            }
            thinking = false
        }
    }

    private func seek(_ seconds: Double) {
        player.play(item, from: seconds)
    }

    /// The text file shared to Claude (title, link, chat, full transcript).
    private func prepareHandoff() {
        let text = GeminiChat.claudeHandoff(item: item, context: context, messages: messages)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(MP3Encoder.safeName(item.title)) - for Claude.txt")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            handoffURL = url
        } catch {
            handoffURL = nil
        }
    }
}

private struct MessageBubble: View {
    let message: ChatMessage
    let onSeek: (Double) -> Void

    var body: some View {
        if message.role == .user {
            HStack {
                Spacer(minLength: 48)
                Text(message.text)
                    .font(.body)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        } else {
            Text(Self.render(message.text))
                .font(.body)
                .foregroundStyle(Theme.textPrimary)
                .tint(Color.accentColor)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(padding: 14, radius: 20)
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = message.text
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    ShareLink(item: message.text)
                }
        }
    }

    /// Markdown (bold, italics) plus timestamps like [4:05] turned into
    /// tappable links that play that moment.
    static func render(_ text: String) -> AttributedString {
        let pattern = #"\[(\d{1,2}:\d{2}(?::\d{2})?)(?:\s*[–-]\s*\d{1,2}:\d{2}(?::\d{2})?)?\]"#
        var linked = text
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range).reversed() {
                guard let whole = Range(match.range, in: linked),
                      let timeRange = Range(match.range(at: 1), in: linked) else { continue }
                let label = String(linked[whole]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                guard let seconds = GeminiTranscriber.parseTime(String(linked[timeRange])) else { continue }
                linked.replaceSubrange(whole, with: "[▶ \(label)](sunlo://seek?t=\(Int(seconds)))")
            }
        }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var result = (try? AttributedString(markdown: linked, options: options)) ?? AttributedString(text)
        let linkRanges = result.runs.filter { $0.link != nil }.map(\.range)
        for range in linkRanges {
            result[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return result
    }
}
