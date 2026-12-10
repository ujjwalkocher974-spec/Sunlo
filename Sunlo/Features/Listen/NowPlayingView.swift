import SwiftUI
import UIKit

/// The big player: artwork, slider, ±15 s, speed, sleep timer, Save to Files.
struct NowPlayingView: View {
    private let player = AudioPlayer.shared
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0
    @State private var exportURL: URL?
    @State private var mp3Progress: Double?
    @State private var mp3Task: Task<Void, Never>?
    @State private var exportError: String?

    var body: some View {
        ZStack {
            AppBackground()
            if let item = player.item {
                content(item)
            } else {
                ContentUnavailableView("Nothing playing", systemImage: "headphones",
                                       description: Text("Paste a link in the Listen tab."))
            }
        }
        .sheet(isPresented: Binding(get: { exportURL != nil }, set: { if !$0 { exportURL = nil } })) {
            if let exportURL {
                DocumentExporter(url: exportURL)
                    .ignoresSafeArea()
            }
        }
        .onDisappear { mp3Task?.cancel() }
    }

    private func content(_ item: PlayItem) -> some View {
        let duration = max(player.duration, 1)
        let time = scrubbing ? scrubValue : player.currentTime

        return ScrollView {
            VStack(spacing: Theme.Space.xl) {
                // Artwork
                ZStack {
                    VideoThumbnail(url: URL(string: "https://i.ytimg.com/vi/\(item.videoID)/hqdefault.jpg"))
                        .aspectRatio(16 / 9, contentMode: .fill)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                        .scaleEffect(player.isPlaying ? 1 : 0.94)
                        .animation(Theme.motionSlow, value: player.isPlaying)
                    if player.isLoading {
                        VStack(spacing: 8) {
                            ProgressView().tint(.white)
                            if let progress = player.loadProgress {
                                Text("Getting the audio… \(Int(progress * 100))%")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding()
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }
                .padding(.top, Theme.Space.xl)

                // Title
                VStack(spacing: 6) {
                    Text(item.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                    if !item.channel.isEmpty {
                        Text(item.channel)
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                // Slider
                VStack(spacing: 4) {
                    Slider(value: Binding(get: { min(time, duration) }, set: { scrubValue = $0 }),
                           in: 0...duration) { editing in
                        if editing {
                            scrubValue = player.currentTime
                            scrubbing = true
                        } else {
                            player.seek(to: scrubValue)
                            scrubbing = false
                        }
                    }
                    .tint(Color.accentColor)
                    .disabled(!player.hasStarted)
                    HStack {
                        Text(TimeFormat.clock(time))
                        Spacer()
                        Text("-" + TimeFormat.clock(max(0, player.duration - time)))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                }

                // Main controls
                HStack(spacing: 44) {
                    Button { player.skip(-15) } label: {
                        Image(systemName: "gobackward.15").font(.system(size: 30))
                    }
                    Button { player.toggle(item) } label: {
                        ZStack {
                            Circle().fill(Color.accentColor)
                            if player.isLoading {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 32))
                                    .foregroundStyle(.white)
                                    .contentTransition(.symbolEffect(.replace))
                            }
                        }
                        .frame(width: 78, height: 78)
                    }
                    Button { player.skip(15) } label: {
                        Image(systemName: "goforward.15").font(.system(size: 30))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.textPrimary)

                // Speed, sleep timer, save
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        speedMenu
                        if player.canUseSleepTimer { sleepMenu }
                        saveMenu(item)
                    }
                }

                if let mp3Progress {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Making the MP3…")
                            Spacer()
                            Text("\(Int(mp3Progress * 100))%").monospacedDigit()
                            Button("Cancel") {
                                mp3Task?.cancel()
                            }
                            .buttonStyle(.glass)
                        }
                        .font(.footnote.weight(.semibold))
                        ProgressView(value: mp3Progress).tint(Color.accentColor)
                    }
                    .glassCard(padding: 12)
                }
                if let exportError {
                    Text(exportError)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                if let error = player.errorMessage {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, Theme.Space.xl)
            .padding(.bottom, Theme.Space.xxl)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var speedMenu: some View {
        Menu {
            ForEach(AudioPlayer.speeds, id: \.self) { speed in
                Button {
                    player.setRate(speed)
                } label: {
                    if speed == player.rate {
                        Label(Self.speedLabel(speed), systemImage: "checkmark")
                    } else {
                        Text(Self.speedLabel(speed))
                    }
                }
            }
        } label: {
            pill(symbol: "gauge.with.dots.needle.50percent", text: Self.speedLabel(player.rate))
        }
    }

    private var sleepMenu: some View {
        Menu {
            ForEach(SleepChoice.all, id: \.self) { choice in
                Button {
                    player.setSleepTimer(choice)
                } label: {
                    if choice == player.sleepChoice {
                        Label(choice.label, systemImage: "checkmark")
                    } else {
                        Text(choice.label)
                    }
                }
            }
            if player.sleepChoice != nil {
                Button("Turn off timer", role: .destructive) { player.setSleepTimer(nil) }
            }
        } label: {
            if let remaining = player.sleepRemaining {
                pill(symbol: "moon.zzz.fill", text: TimeFormat.clock(remaining), active: true)
            } else if player.sleepChoice == .endOfVideo {
                pill(symbol: "moon.zzz.fill", text: "End", active: true)
            } else {
                pill(symbol: "moon.zzz", text: "Sleep")
            }
        }
    }

    private func saveMenu(_ item: PlayItem) -> some View {
        Menu {
            Button {
                exportM4A(item)
            } label: {
                Label("Original M4A (≈1 MB/min)", systemImage: "doc")
            }
            Button {
                exportMP3(item)
            } label: {
                Label("MP3, 320 kbps (≈2.4 MB/min)", systemImage: "music.note")
            }
        } label: {
            pill(symbol: "square.and.arrow.down", text: "Save")
        }
        .disabled(player.isLoading || AudioLibrary.file(for: item.videoID) == nil || mp3Progress != nil)
    }

    private func pill(symbol: String, text: String, active: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(text).monospacedDigit()
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(active ? Color.white : Theme.textPrimary)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(active ? Glass.regular.tint(Color.accentColor).interactive() : Glass.regular.interactive(),
                     in: Capsule())
    }

    static func speedLabel(_ speed: Float) -> String {
        String(format: "%g×", speed)
    }

    // MARK: - Save to Files

    private func exportM4A(_ item: PlayItem) {
        exportError = nil
        guard let source = AudioLibrary.file(for: item.videoID) else { return }
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(MP3Encoder.safeName(item.title)).m4a")
        try? FileManager.default.removeItem(at: copy)
        do {
            try FileManager.default.copyItem(at: source, to: copy)
            exportURL = copy
        } catch {
            exportError = "Couldn't prepare the file: \(error.localizedDescription)"
        }
    }

    private func exportMP3(_ item: PlayItem) {
        exportError = nil
        guard let source = AudioLibrary.file(for: item.videoID) else { return }
        mp3Progress = 0
        mp3Task = Task {
            do {
                let output = try await MP3Encoder.encode(input: source, title: item.title) { fraction in
                    Task { @MainActor in
                        if mp3Progress != nil { mp3Progress = fraction }
                    }
                }
                mp3Progress = nil
                exportURL = output
            } catch is CancellationError {
                mp3Progress = nil
            } catch {
                mp3Progress = nil
                exportError = (error as? LocalizedError)?.errorDescription ?? "Couldn't make the MP3."
            }
        }
    }
}

/// The small glass "now playing" bar above the tabs.
struct MiniPlayerBar: View {
    /// Show even on screens that have their own controls.
    var alwaysShow = false
    /// What tapping the bar does (default: open the big player).
    var onOpen: (() -> Void)?
    private let player = AudioPlayer.shared

    var body: some View {
        if let item = player.item, alwaysShow || player.screensWithOwnControls == 0 {
            HStack(spacing: Theme.Space.m) {
                VideoThumbnail(url: URL(string: "https://i.ytimg.com/vi/\(item.videoID)/mqdefault.jpg"))
                    .frame(width: 54, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Group {
                        if let progress = player.loadProgress {
                            Text("Getting the audio… \(Int(progress * 100))%")
                        } else if let remaining = player.sleepRemaining {
                            Text("Sleep in \(TimeFormat.clock(remaining))")
                        } else {
                            Text(item.channel.isEmpty ? TimeFormat.clock(player.currentTime) : item.channel)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button { player.toggle(item) } label: {
                    Group {
                        if player.isLoading {
                            ProgressView()
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .font(.title3)
                    .frame(width: 36, height: 36)
                }
                Button { player.skip(15) } label: {
                    Image(systemName: "goforward.15")
                        .font(.title3)
                        .frame(width: 36, height: 36)
                }
                .disabled(!player.hasStarted)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.textPrimary)
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
            .overlay(alignment: .bottom) {
                GeometryReader { geo in
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: geo.size.width * (player.duration > 0 ? min(player.currentTime / player.duration, 1) : 0),
                               height: 2)
                }
                .frame(height: 2)
                .padding(.horizontal, 22)
            }
            .glassEffect(.regular.interactive(), in: Capsule())
            .contentShape(Capsule())
            .onTapGesture {
                if let onOpen { onOpen() } else { player.showFullPlayer = true }
            }
            .padding(.horizontal, Theme.Space.m)
            .padding(.bottom, Theme.Space.xs)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// Apple's "Save to Files" screen for a file.
struct DocumentExporter: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
