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

/// Sleep timer choices. Only offered for videos longer than 20 minutes.
enum SleepChoice: Equatable, Hashable {
    case minutes(Int)
    case endOfVideo

    static let all: [SleepChoice] = [.minutes(20), .minutes(30), .minutes(40), .minutes(50), .minutes(60), .endOfVideo]

    var label: String {
        switch self {
        case .minutes(60): "1 hour"
        case .minutes(let m): "\(m) minutes"
        case .endOfVideo: "End of video"
        }
    }
}

/// One audio player for the whole app. It plays the audio saved on the
/// phone, keeps going with the screen off, and shows lock-screen and
/// Control Center controls. Speed, sleep timer (with a gentle fade-out)
/// and "continue where you left off" live here too. Never autoplays.
@MainActor
@Observable
final class AudioPlayer {
    static let shared = AudioPlayer()

    static let speeds: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    static let sleepTimerMinimumDuration: Double = 20 * 60

    private(set) var item: PlayItem?
    private(set) var isPlaying = false
    private(set) var isLoading = false
    /// Download progress of the audio, while it's being saved.
    private(set) var loadProgress: Double?
    private(set) var hasStarted = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var errorMessage: String?
    private(set) var rate: Float
    private(set) var sleepChoice: SleepChoice?
    /// Seconds until the sleep timer stops playback.
    private(set) var sleepRemaining: Double?
    /// What's happening while loading ("Finding the audio…").
    private(set) var statusText: String?
    /// Saving the streamed audio to the phone, in the background.
    private(set) var backgroundSaveProgress: Double?
    /// Goes up whenever a new audio file is saved (lists refresh).
    private(set) var savedVersion = 0

    /// The big player sheet.
    var showFullPlayer = false
    /// Screens that have their own player controls (so the mini bar hides).
    var screensWithOwnControls = 0

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var loadedVideoID: String?
    /// A timestamp tapped while the audio is still downloading.
    @ObservationIgnored private var pendingSeek: Double?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var sleepEndsAt: Date?
    @ObservationIgnored private var artwork: MPMediaItemArtwork?
    @ObservationIgnored private var commandsReady = false
    @ObservationIgnored private var lastHistorySave = Date.distantPast
    @ObservationIgnored private var failObserver: NSObjectProtocol?
    @ObservationIgnored private var playlistLoader: PlaylistLoader?
    @ObservationIgnored private var savingVideoID: String?
    /// After a network failure, the next play reloads the stream.
    @ObservationIgnored private var forceReload = false

    private init() {
        let saved = UserDefaults.standard.float(forKey: "playbackRate")
        rate = Self.speeds.contains(saved) ? saved : 1.0
        observeSystemEvents()
    }

    var canUseSleepTimer: Bool { duration > Self.sleepTimerMinimumDuration }

    /// True when this video is the one loaded in the player.
    func isCurrent(_ videoID: String) -> Bool { item?.videoID == videoID }

    // MARK: - Controls

    func toggle(_ item: PlayItem) {
        if isCurrent(item.videoID), isPlaying {
            pause()
        } else if isCurrent(item.videoID), player != nil {
            resume()
        } else {
            play(item, from: nil)
        }
    }

    /// Fills in the title and channel once they're known.
    func updateDetails(_ details: PlayItem) {
        guard isCurrent(details.videoID) else { return }
        item = details
        if hasStarted { saveHistory(force: true) }
        updateNowPlaying()
    }

    func togglePlayPause() {
        if isPlaying { pause() } else { resume() }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        saveHistory(force: true)
        updateNowPlaying()
    }

    func resume() {
        guard let player, !forceReload else {
            if let item { play(item, from: forceReload ? currentTime : nil) }
            return
        }
        // At the very end? Start again from the beginning.
        if duration > 0, currentTime >= duration - 1.5 {
            seek(to: 0)
        }
        errorMessage = nil
        activateSession()
        player.playImmediately(atRate: rate)
        isPlaying = true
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
            currentTime = seconds ?? PlaybackHistory.shared.resumePosition(for: newItem.videoID) ?? 0
            duration = PlaybackHistory.shared.entry(for: newItem.videoID)?.duration ?? 0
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
        if duration > 0 { target = min(target, max(0, duration - 1)) }
        currentTime = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // If playing, make sure sound continues after the jump.
                if self.isPlaying, self.player?.rate == 0 {
                    self.player?.playImmediately(atRate: self.rate)
                }
                self.saveHistory(force: true)
                self.updateNowPlaying()
            }
        }
    }

    func setRate(_ newRate: Float) {
        rate = newRate
        UserDefaults.standard.set(newRate, forKey: "playbackRate")
        player?.defaultRate = newRate
        if isPlaying { player?.rate = newRate }
        updateNowPlaying()
    }

    func stop() {
        saveHistory(force: true)
        loadTask?.cancel()
        loadTask = nil
        cancelSleepTimer()
        tearDown()
        isLoading = false
        loadProgress = nil
        pendingSeek = nil
        hasStarted = false
        item = nil
        showFullPlayer = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    /// Called when the app goes to the background.
    func saveHistoryNow() { saveHistory(force: true) }

    // MARK: - Sleep timer

    func setSleepTimer(_ choice: SleepChoice?) {
        cancelSleepTimer()
        guard let choice else { return }
        sleepChoice = choice
        if case .minutes(let minutes) = choice {
            sleepEndsAt = Date.now.addingTimeInterval(Double(minutes) * 60)
        }
        sleepTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.sleepTick()
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    private func cancelSleepTimer() {
        sleepTask?.cancel()
        sleepTask = nil
        sleepChoice = nil
        sleepEndsAt = nil
        sleepRemaining = nil
        player?.volume = 1
    }

    private func sleepTick() {
        guard let choice = sleepChoice else { return }
        let remaining: Double
        switch choice {
        case .minutes:
            remaining = sleepEndsAt?.timeIntervalSinceNow ?? 0
        case .endOfVideo:
            remaining = duration > 0 ? (duration - currentTime) / Double(max(rate, 0.1)) : .infinity
        }
        sleepRemaining = remaining.isFinite ? max(0, remaining) : nil
        if remaining <= 0 {
            pause()
            cancelSleepTimer()
            return
        }
        // Fade out over the last 10 seconds instead of cutting off.
        player?.volume = remaining < 10 ? Float(max(0.02, remaining / 10)) : 1
    }

    // MARK: - Loading and playing

    private func tearDown() {
        player?.pause()
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        if let failObserver {
            NotificationCenter.default.removeObserver(failObserver)
        }
        timeObserver = nil
        endObserver = nil
        failObserver = nil
        playlistLoader = nil
        player = nil
        loadedVideoID = nil
        isPlaying = false
    }

    private func start(_ item: PlayItem, from seconds: Double?) async {
        if let seconds { pendingSeek = seconds }
        var freshlyLoaded = false
        if loadedVideoID != item.videoID || player == nil || forceReload {
            forceReload = false
            guard await load(item) else { return }
            freshlyLoaded = true
        }
        guard let player, !Task.isCancelled else { return }

        var target = pendingSeek
        pendingSeek = nil
        if target == nil, freshlyLoaded {
            target = PlaybackHistory.shared.resumePosition(for: item.videoID)
        }
        if let target {
            currentTime = target
            _ = await player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                                  toleranceBefore: .zero, toleranceAfter: .zero)
        }
        activateSession()
        setUpRemoteCommands()
        player.playImmediately(atRate: rate)
        isPlaying = true
        hasStarted = true
        saveHistory(force: true)
        updateNowPlaying()
    }

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
    }

    private func load(_ item: PlayItem) async -> Bool {
        isLoading = true
        errorMessage = nil
        statusText = "Finding the audio…"
        defer {
            isLoading = false
            loadProgress = nil
            statusText = nil
        }
        do {
            // 1. Already saved on the phone: play it from there.
            if let saved = AudioLibrary.file(for: item.videoID) {
                statusText = "Preparing…"
                await AudioLibrary.makeSeekable(saved)
                try Task.checkCancellation()
                let file = AudioLibrary.file(for: item.videoID) ?? saved
                await install(AVPlayerItem(asset: AVURLAsset(url: file)), for: item, knownDuration: nil)
                return true
            }

            // 2. Stream it, like YouTube does: starts in a few seconds.
            let streamURL = try await AudioFetcher.bestAudioURL(videoID: item.videoID)
            try Task.checkCancellation()
            statusText = "Starting…"
            if let stream = try? await HLSStream.playlist(for: streamURL),
               let address = URL(string: "sunlostream://audio/\(item.videoID).m3u8") {
                try Task.checkCancellation()
                let loader = PlaylistLoader(playlist: stream.data)
                let asset = AVURLAsset(url: address)
                asset.resourceLoader.setDelegate(loader, queue: DispatchQueue(label: "sunlo.playlist"))
                playlistLoader = loader
                let playerItem = AVPlayerItem(asset: asset)
                await install(playerItem, for: item, knownDuration: stream.duration)
                if await waitUntilReady(playerItem) {
                    // Save it for offline, Save to Files and transcribing.
                    saveInBackground(item, streamURL: streamURL)
                    return true
                }
                try Task.checkCancellation()
                tearDown()
            }

            // 3. Backup: download everything first, then play.
            statusText = "Getting the audio…"
            loadProgress = 0
            let file = try await AudioLibrary.ensure(videoID: item.videoID, title: item.title,
                                                     streamURL: streamURL) { fraction in
                Task { @MainActor [weak self] in
                    guard let self, self.isLoading else { return }
                    self.loadProgress = fraction
                }
            }
            try Task.checkCancellation()
            savedVersion += 1
            await install(AVPlayerItem(asset: AVURLAsset(url: file)), for: item, knownDuration: nil)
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

    /// Waits (up to 20 s) for the stream to be ready to play.
    private func waitUntilReady(_ playerItem: AVPlayerItem) async -> Bool {
        for _ in 0..<200 {
            switch playerItem.status {
            case .readyToPlay: return true
            case .failed: return false
            default: break
            }
            if Task.isCancelled { return false }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    private func saveInBackground(_ item: PlayItem, streamURL: URL) {
        guard AudioLibrary.file(for: item.videoID) == nil else { return }
        savingVideoID = item.videoID
        backgroundSaveProgress = 0
        Task { [weak self] in
            // Wait a moment for the real title, so the file gets a proper name.
            var title = item.title
            for _ in 0..<50 where title == "Loading…" {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if let current = self?.item, current.videoID == item.videoID { title = current.title }
            }
            if title == "Loading…" { title = "YouTube audio" }
            let file = try? await AudioLibrary.ensure(videoID: item.videoID, title: title,
                                                      streamURL: streamURL) { fraction in
                Task { @MainActor [weak self] in
                    guard let self, self.savingVideoID == item.videoID else { return }
                    self.backgroundSaveProgress = fraction
                }
            }
            guard let self else { return }
            if self.savingVideoID == item.videoID {
                self.savingVideoID = nil
                self.backgroundSaveProgress = nil
            }
            if file != nil { self.savedVersion += 1 }
        }
    }

    private func install(_ playerItem: AVPlayerItem, for item: PlayItem, knownDuration: Double?) async {
        tearDown()
        if let knownDuration, knownDuration > 0 {
            duration = knownDuration
        } else if let length = try? await playerItem.asset.load(.duration).seconds, length.isFinite, length > 0 {
            duration = length
        }
        playerItem.audioTimePitchAlgorithm = .timeDomain   // natural voice at any speed
        let newPlayer = AVPlayer(playerItem: playerItem)
        newPlayer.defaultRate = rate
        timeObserver = newPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.currentTime = time.seconds.isFinite ? time.seconds : 0
                if let total = self.player?.currentItem?.duration.seconds, total.isFinite, total > 0,
                   abs(self.duration - total) > 0.5 {
                    self.duration = total
                    self.updateNowPlaying()
                }
                self.saveHistory(force: false)
            }
        }
        // No autoplay: when the audio ends, playback simply stops.
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: playerItem,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPlaying = false
                self.currentTime = self.duration
                self.saveHistory(force: true)
                if self.sleepChoice == .endOfVideo { self.cancelSleepTimer() }
                self.updateNowPlaying()
            }
        }
        failObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification,
            object: playerItem,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPlaying = false
                self.errorMessage = "Playback stopped. Check your internet, then tap play."
                self.forceReload = true
                self.updateNowPlaying()
            }
        }
        player = newPlayer
        loadedVideoID = item.videoID
        loadArtwork(videoID: item.videoID)
    }

    private func saveHistory(force: Bool) {
        guard let item, hasStarted else { return }
        if !force, Date.now.timeIntervalSince(lastHistorySave) < 5 { return }
        lastHistorySave = .now
        PlaybackHistory.shared.record(item, position: currentTime, duration: duration)
    }

    // MARK: - Headphones and phone calls

    private func observeSystemEvents() {
        let center = NotificationCenter.default
        // Unplugging headphones pauses, like Apple Music.
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                if let raw, AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable {
                    self?.pause()
                }
            }
        }
        // A phone call pauses; playback resumes afterwards if iOS says so.
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            MainActor.assumeIsolated {
                guard let self, let typeRaw, let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
                if type == .began {
                    self.isPlaying = false
                    self.saveHistory(force: true)
                    self.updateNowPlaying()
                } else if let optionsRaw,
                          AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume),
                          self.player != nil {
                    self.resume()
                }
            }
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
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(rate),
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
                guard let self, self.item != nil else { return .noSuchContent }
                self.resume()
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
                guard let self, self.item != nil else { return .noSuchContent }
                self.togglePlayPause()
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
