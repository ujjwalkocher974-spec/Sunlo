import AVFoundation
import Observation

/// A simple audio player for the transcript screen. Tapping a timestamp
/// jumps here. (The full podcast-style player comes in Phase 2.)
@MainActor
@Observable
final class AudioPlayer {
    private(set) var isPlaying = false
    private(set) var isLoading = false
    private(set) var hasStarted = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var errorMessage: String?

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var loadedVideoID: String?

    func toggle(videoID: String) {
        if isPlaying {
            player?.pause()
            isPlaying = false
        } else {
            play(videoID: videoID, from: nil)
        }
    }

    func play(videoID: String, from seconds: Double?) {
        Task { await start(videoID: videoID, from: seconds) }
    }

    func skip(_ delta: Double) {
        guard let player else { return }
        let target = max(0, currentTime + delta)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        currentTime = target
    }

    func stop() {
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

    private func start(videoID: String, from seconds: Double?) async {
        if loadedVideoID != videoID || player == nil {
            guard await load(videoID: videoID) else { return }
        }
        guard let player else { return }
        if let seconds {
            _ = await player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                                  toleranceBefore: .zero, toleranceAfter: .zero)
            currentTime = seconds
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        player.play()
        isPlaying = true
        hasStarted = true
    }

    private func load(videoID: String) async -> Bool {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let url = try await AudioFetcher.bestAudioURL(videoID: videoID)
            stop()
            let item = AVPlayerItem(url: url)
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
        } catch {
            errorMessage = "Couldn't load the audio. Check your internet and try again."
            return false
        }
    }
}
