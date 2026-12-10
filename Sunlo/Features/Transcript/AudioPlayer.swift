import AVFoundation
import Observation

/// The audio player on the transcript screen. It plays the audio saved on
/// the phone, so it starts instantly and tapping a timestamp jumps exactly.
/// (Lock-screen controls, speed and the sleep timer come in Phase 2.)
@MainActor
@Observable
final class AudioPlayer {
    private(set) var isPlaying = false
    private(set) var isLoading = false
    /// Download progress of the audio, while it's being saved.
    private(set) var loadProgress: Double?
    private(set) var hasStarted = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var errorMessage: String?

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var loadedVideoID: String?
    /// A timestamp tapped while the audio is still downloading.
    @ObservationIgnored private var pendingSeek: Double?
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    func toggle(videoID: String, title: String) {
        if isPlaying {
            player?.pause()
            isPlaying = false
        } else {
            play(videoID: videoID, title: title, from: nil)
        }
    }

    func play(videoID: String, title: String, from seconds: Double?) {
        if isLoading {
            // Remember the latest tap; it's used once the audio is ready.
            if let seconds { pendingSeek = seconds }
            return
        }
        loadTask = Task { await start(videoID: videoID, title: title, from: seconds) }
    }

    func skip(_ delta: Double) {
        guard let player else { return }
        var target = max(0, currentTime + delta)
        if duration > 0 { target = min(target, duration - 0.5) }
        currentTime = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        tearDown()
        isLoading = false
        loadProgress = nil
        pendingSeek = nil
    }

    private func tearDown() {
        player?.pause()
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        timeObserver = nil
        endObserver = nil
        player = nil
        loadedVideoID = nil
        isPlaying = false
    }

    private func start(videoID: String, title: String, from seconds: Double?) async {
        pendingSeek = seconds
        if loadedVideoID != videoID || player == nil {
            guard await load(videoID: videoID, title: title) else { return }
        }
        guard let player, !Task.isCancelled else { return }

        if let target = pendingSeek {
            pendingSeek = nil
            currentTime = target
            _ = await player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                                  toleranceBefore: .zero, toleranceAfter: .zero)
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        player.play()
        isPlaying = true
        hasStarted = true
    }

    private func load(videoID: String, title: String) async -> Bool {
        isLoading = true
        loadProgress = AudioLibrary.file(for: videoID) == nil ? 0 : nil
        errorMessage = nil
        defer {
            isLoading = false
            loadProgress = nil
        }
        do {
            let file = try await AudioLibrary.ensure(videoID: videoID, title: title) { fraction in
                Task { @MainActor [weak self] in
                    guard let self, self.isLoading else { return }
                    self.loadProgress = fraction
                }
            }
            try Task.checkCancellation()
            tearDown()
            let item = AVPlayerItem(url: file)
            let newPlayer = AVPlayer(playerItem: item)
            timeObserver = newPlayer.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                queue: .main
            ) { [weak self] time in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.currentTime = time.seconds.isFinite ? time.seconds : 0
                    if let total = self.player?.currentItem?.duration.seconds, total.isFinite, total > 0 {
                        self.duration = total
                    }
                }
            }
            // No autoplay: when the audio ends, playback simply stops.
            endObserver = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification,
                object: item,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.isPlaying = false }
            }
            player = newPlayer
            loadedVideoID = videoID
            return true
        } catch is CancellationError {
            return false
        } catch {
            if !Task.isCancelled {
                errorMessage = "Couldn't get the audio. Check your internet and try again."
            }
            return false
        }
    }
}
