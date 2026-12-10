import AVFoundation
import MediaPlayer
import Observation
import UIKit

/// What's playing: shown on the lock screen and in Control Center.
struct PlayItem: Equatable {
    var videoID: String
    var title: String
    var channel: String
}

/// One audio player for the whole app. It plays the audio saved on the
/// phone, keeps going with the screen off, and shows lock-screen and
/// Control Center controls (play/pause, ±15 s, scrubbing).
@MainActor
@Observable
final class AudioPlayer {
    static let shared = AudioPlayer()

    private(set) var item: PlayItem?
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
    @ObservationIgnored private var artwork: MPMediaItemArtwork?
    @ObservationIgnored private var commandsReady = false

    private init() {}

    /// True when this video is the one loaded in the player.
    func isCurrent(_ videoID: String) -> Bool { item?.videoID == videoID }

    func toggle(_ item: PlayItem) {
        if isCurrent(item.videoID), isPlaying {
            pause()
        } else {
            play(item, from: nil)
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func play(_ newItem: PlayItem, from seconds: Double?) {
        if isLoading, isCurrent(newItem.videoID) {
            // Remember the latest tap; it's used once the audio is ready.
            if let seconds { pendingSeek = seconds }
            return
        }
        if !isCurrent(newItem.videoID) {
            stop()
            item = newItem
            currentTime = seconds ?? 0
            duration = 0
            hasStarted = false
        }
        loadTask = Task { await start(newItem, from: seconds) }
    }

    func skip(_ delta: Double) {
        seek(to: currentTime + delta)
    }

    func seek(to seconds: Double) {
        guard let player else { return }
        var target = max(0, seconds)
        if duration > 0 { target = min(target, duration - 0.5) }
        currentTime = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.updateNowPlaying() }
        }
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        tearDown()
        isLoading = false
        loadProgress = nil
        pendingSeek = nil
        hasStarted = false
        item = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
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

    private func start(_ item: PlayItem, from seconds: Double?) async {
        if let seconds { pendingSeek = seconds }
        if loadedVideoID != item.videoID || player == nil {
            guard await load(item) else { return }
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
        setUpRemoteCommands()
        player.play()
        isPlaying = true
        hasStarted = true
        updateNowPlaying()
    }

    private func load(_ item: PlayItem) async -> Bool {
        isLoading = true
        loadProgress = AudioLibrary.file(for: item.videoID) == nil ? 0 : nil
        errorMessage = nil
        defer {
            isLoading = false
            loadProgress = nil
        }
        do {
            let file = try await AudioLibrary.ensure(videoID: item.videoID, title: item.title) { fraction in
                Task { @MainActor [weak self] in
                    guard let self, self.isLoading else { return }
                    self.loadProgress = fraction
                }
            }
            try Task.checkCancellation()
            tearDown()
            let playerItem = AVPlayerItem(url: file)
            let newPlayer = AVPlayer(playerItem: playerItem)
            timeObserver = newPlayer.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                queue: .main
            ) { [weak self] time in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.currentTime = time.seconds.isFinite ? time.seconds : 0
                    if let total = self.player?.currentItem?.duration.seconds, total.isFinite, total > 0,
                       self.duration != total {
                        self.duration = total
                        self.updateNowPlaying()
                    }
                }
            }
            // No autoplay: when the audio ends, playback simply stops.
            endObserver = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification,
                object: playerItem,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isPlaying = false
                    self?.updateNowPlaying()
                }
            }
            player = newPlayer
            loadedVideoID = item.videoID
            loadArtwork(videoID: item.videoID)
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

    // MARK: - Lock screen and Control Center

    private func updateNowPlaying() {
        guard let item else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.channel.isEmpty ? "Sunlo" : item.channel,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtwork(videoID: String) {
        artwork = nil
        guard let url = URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg") else { return }
        Task { [weak self] in
            guard let result = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: result.0) else { return }
            let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            guard let self, self.item?.videoID == videoID else { return }
            self.artwork = art
            self.updateNowPlaying()
        }
    }

    private func setUpRemoteCommands() {
        guard !commandsReady else { return }
        commandsReady = true
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let player = self.player else { return .noSuchContent }
                player.play()
                self.isPlaying = true
                self.updateNowPlaying()
                return .success
            }
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return .noSuchContent }
                self.pause()
                return .success
            }
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let player = self.player else { return .noSuchContent }
                if self.isPlaying {
                    self.pause()
                } else {
                    player.play()
                    self.isPlaying = true
                    self.updateNowPlaying()
                }
                return .success
            }
        }
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.skip(15)
                return .success
            }
        }
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.skip(-15)
                return .success
            }
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let event = event as? MPChangePlaybackPositionCommandEvent else {
                    return .commandFailed
                }
                self.seek(to: event.positionTime)
                return .success
            }
        }
    }
}
