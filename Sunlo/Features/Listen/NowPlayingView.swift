import SwiftUI
import UIKit

/// The big player, laid out like Spotify's: blurred artwork background,
/// artwork, title, progress bar, then the controls. Everything stays
/// inside the screen edges.
struct NowPlayingView: View {
    private let player = AudioPlayer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0
    @State private var exportURL: URL?
    @State private var mp3Progress: Double?
    @State private var mp3Task: Task<Void, Never>?
    @State private var exportError: String?

    var body: some View {
        ZStack {
            background
            if let item = player.item {
                content(item)
            } else {
                ContentUnavailableView("Nothing playing", systemImage: "headphones",
                                       description: Text("Paste a link in the Listen tab."))
            }
        }
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: Binding(get: { exportURL != nil }, set: { if !$0 { exportURL = nil } })) {
            if let exportURL {
                DocumentExporter(url: exportURL)
                    .ignoresSafeArea()
            }
        }
        .onDisappear { mp3Task?.cancel() }
    }

    /// Overlays never change the layout size, so the blurred picture can't
    /// push anything off the screen.
    private var background: some View {
        Color.black
            .overlay {
                if let item = player.item {
                    VideoThumbnail(url: URL(string: "https://i.ytimg.com/vi/\(item.videoID)/hqdefault.jpg"))
                        .blur(radius: 70)
                        .opacity(0.75)
                        .scaleEffect(1.4)
                }
            }
            .overlay {
                LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.85)],
                               startPoint: .top, endPoint: .bottom)
            }
            .clipped()
            .ignoresSafeArea()
    }

    private func content(_ item: PlayItem) -> some View {
        let total = max(player.duration, 1)
        let time = scrubbing ? scrubValue : player.currentTime

        return VStack(spacing: 0) {
            // Top bar
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down")
                        .font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                Spacer()
                VStack(spacing: 1) {
                    Text("NOW PLAYING")
                        .font(.caption2.weight(.bold))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.7))
                    Text(item.channel.isEmpty ? "YouTube audio" : item.channel)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                }
                Spacer()
                moreMenu(item)
            }
            .foregroundStyle(.white)
            .padding(.top, 8)

            Spacer(minLength: 16)

            // Artwork: always 16:9 and always inside the margins.
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    VideoThumbnail(url: URL(string: "https://i.ytimg.com/vi/\(item.videoID)/hqdefault.jpg"))
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
                .scaleEffect(player.isPlaying || player.isLoading ? 1 : 0.92)
                .animation(Theme.motionSlow, value: player.isPlaying)

            Spacer(minLength: 16)

            // Title and status
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(item.channel.isEmpty ? " " : item.channel)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                statusLine
            }

            // Progress bar
            VStack(spacing: 2) {
                Slider(value: Binding(get: { min(time, total) }, set: { scrubValue = $0 }),
                       in: 0...total) { editing in
                    if editing {
                        scrubValue = player.currentTime
                        scrubbing = true
                    } else {
                        player.seek(to: scrubValue)
                        scrubbing = false
                    }
                }
                .tint(.white)
                .disabled(!player.hasStarted)
                HStack {
                    Text(TimeFormat.clock(time))
                    Spacer()
                    Text("-" + TimeFormat.clock(max(0, player.duration - time)))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.7))
            }
            .padding(.top, 14)

            // Controls: speed · back 15 · play · forward 15 · sleep
            HStack {
                speedMenu
                Spacer()
                Button { player.skip(-15) } label: {
                    Image(systemName: "gobackward.15").font(.system(size: 30, weight: .medium))
                }
                .disabled(!player.hasStarted)
                Spacer()
                Button { player.toggle(item) } label: {
                    ZStack {
                        Circle().fill(.white)
                        if player.isLoading {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(.black)
                                .offset(x: player.isPlaying ? 0 : 2)
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .frame(width: 72, height: 72)
                }
                Spacer()
                Button { player.skip(15) } label: {
                    Image(systemName: "goforward.15").font(.system(size: 30, weight: .medium))
                }
                .disabled(!player.hasStarted)
                Spacer()
                sleepMenu
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.top, 10)

            // Save / converting
            VStack(spacing: 8) {
                if let mp3Progress {
                    HStack(spacing: 10) {
                        ProgressView(value: mp3Progress).tint(.white)
                        Text("MP3 \(Int(mp3Progress * 100))%").monospacedDigit()
                        Button("Cancel") { mp3Task?.cancel() }
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                } else {
                    saveButton(item)
                }
                if let message = exportError ?? player.errorMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(minHeight: 44)
            .padding(.top, 14)

            Spacer(minLength: 12)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var statusLine: some View {
        if let status = player.statusText {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini).tint(.white)
                if let progress = player.loadProgress {
                    Text("\(status) \(Int(progress * 100))%")
                } else {
                    Text(status)
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.top, 2)
        } else if let saving = player.backgroundSaveProgress {
            Text("Saving to your phone for offline · \(Int(saving * 100))%")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
                .padding(.top, 2)
        } else if let remaining = player.sleepRemaining {
            Label("Stops in \(TimeFormat.clock(remaining))", systemImage: "moon.zzz.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.top, 2)
        }
    }

    private func moreMenu(_ item: PlayItem) -> some View {
        Menu {
            Link(destination: URL(string: "https://youtu.be/\(item.videoID)")!) {
                Label("Open in YouTube", systemImage: "play.rectangle")
            }
            ShareLink(item: URL(string: "https://youtu.be/\(item.videoID)")!) {
                Label("Share link", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button(role: .destructive) {
                player.stop()
                dismiss()
            } label: {
                Label("Stop and close", systemImage: "xmark")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.title3.weight(.semibold))
                .frame(width: 44, height: 44)
        }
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
            Text(Self.speedLabel(player.rate))
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(player.rate == 1 ? .white : Color.accentColor)
                .frame(width: 48, height: 44)
        }
    }

    @ViewBuilder
    private var sleepMenu: some View {
        if player.canUseSleepTimer {
            Menu {
                Section("Sleep timer") {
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
                }
                if player.sleepChoice != nil {
                    Button("Turn off timer", role: .destructive) { player.setSleepTimer(nil) }
                }
            } label: {
                Image(systemName: player.sleepChoice == nil ? "moon.zzz" : "moon.zzz.fill")
                    .font(.title3)
                    .foregroundStyle(player.sleepChoice == nil ? .white : Color.accentColor)
                    .frame(width: 48, height: 44)
            }
        } else {
            // Keeps the controls centred; the timer is for videos over 20 min.
            Color.clear.frame(width: 48, height: 44)
        }
    }

    private func saveButton(_ item: PlayItem) -> some View {
        let ready = !player.isLoading && AudioLibrary.file(for: item.videoID) != nil
        _ = player.savedVersion            // refresh when a file finishes saving
        return Menu {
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
            Label(ready ? "Save to Files" : "Save to Files (after it's saved)", systemImage: "square.and.arrow.down")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .glassEffect(.regular.interactive(), in: Capsule())
        }
        .disabled(!ready)
        .opacity(ready ? 1 : 0.5)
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
                        if let status = player.statusText {
                            Text(player.loadProgress.map { "\(status) \(Int($0 * 100))%" } ?? status)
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
