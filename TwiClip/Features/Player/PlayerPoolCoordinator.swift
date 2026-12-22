import AVFoundation
import Combine
import Foundation
import Observation

@MainActor
@Observable
final class PlayerPoolCoordinator {
    static let supportedSpeeds: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    let player = AVPlayer()

    private(set) var currentClipID: String?
    private(set) var isPlaying = false
    private(set) var isBuffering = true
    private(set) var isPlayingOfflineCopy = false
    private(set) var playbackError: String?
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0

    var isMuted: Bool = false {
        didSet { player.isMuted = isMuted }
    }

    var playbackSpeed: Float = 1.0 {
        didSet {
            if isPlaying {
                player.rate = playbackSpeed
            }
        }
    }

    var loopCurrentClip: Bool = true
    var autoAdvanceOnFinish: Bool = true
    @ObservationIgnored var onAdvanceToNextClip: (() -> Void)?

    @ObservationIgnored private var preloadedItems: [String: AVPlayerItem] = [:]
    @ObservationIgnored private var reportedPlayClipIDs: Set<String> = []
    @ObservationIgnored private var timeObserverToken: Any?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var timeControlObservation: NSKeyValueObservation?
    @ObservationIgnored private var endPlaybackObserver: NSObjectProtocol?
    @ObservationIgnored private var isScrubbing = false

    init() {
        player.automaticallyWaitsToMinimizeStalling = true
        setupPlayerObservers()
    }

    func activateClip(
        _ clip: ClipItem,
        neighbors: [ClipItem],
        localURLProvider: (String) -> URL?
    ) {
        guard currentClipID != clip.id else {
            if !isPlaying && playbackError == nil {
                play()
            }
            return
        }

        currentClipID = clip.id
        playbackError = nil
        currentTime = 0
        duration = clip.durationSeconds ?? 0
        isBuffering = true

        try? AVAudioSession.sharedInstance().setActive(true)

        let localURL = localURLProvider(clip.id)
        isPlayingOfflineCopy = (localURL != nil)
        let targetURL = localURL ?? clip.streamURL

        let item: AVPlayerItem
        if let cached = preloadedItems.removeValue(forKey: clip.id) {
            item = cached
        } else {
            item = makePlayerItem(url: targetURL)
        }

        observeItemStatus(item, for: clip)
        player.replaceCurrentItem(with: item)
        player.isMuted = isMuted
        play()

        // Preload immediate neighbors and prune distant items
        updatePreloadWindow(neighbors: neighbors, excluding: clip.id, localURLProvider: localURLProvider)

        if !reportedPlayClipIDs.contains(clip.id) {
            reportedPlayClipIDs.insert(clip.id)
            Task {
                await TwiClipAPIClient.shared.reportPlay(clip: clip)
            }
        }
    }

    func play() {
        player.playImmediately(atRate: playbackSpeed)
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func cyclePlaybackSpeed() {
        if let idx = Self.supportedSpeeds.firstIndex(of: playbackSpeed) {
            let nextIdx = (idx + 1) % Self.supportedSpeeds.count
            playbackSpeed = Self.supportedSpeeds[nextIdx]
        } else {
            playbackSpeed = 1.0
        }
    }

    func skip(by deltaSeconds: Double) {
        let target = max(0, min(duration > 0 ? duration : .greatestFiniteMagnitude, currentTime + deltaSeconds))
        seek(to: target)
    }

    func beginScrubbing() {
        isScrubbing = true
    }

    func endScrubbing(at seconds: Double) {
        isScrubbing = false
        seek(to: seconds)
    }

    func seek(to seconds: Double) {
        currentTime = max(0, seconds)
        let cmTime = CMTime(seconds: currentTime, preferredTimescale: 600)
        let tolerance = CMTime(seconds: 0.15, preferredTimescale: 600)
        player.seek(to: cmTime, toleranceBefore: tolerance, toleranceAfter: tolerance)
    }

    func teardown() {
        pause()
        statusObservation?.invalidate()
        statusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
            timeObserverToken = nil
        }
        if let endObs = endPlaybackObserver {
            NotificationCenter.default.removeObserver(endObs)
            endPlaybackObserver = nil
        }
        player.replaceCurrentItem(with: nil)
        preloadedItems.removeAll()
        currentClipID = nil
    }

    // MARK: - Private Helpers

    private func makePlayerItem(url: URL) -> AVPlayerItem {
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 5.0
        item.audioTimePitchAlgorithm = .timeDomain
        return item
    }

    private func updatePreloadWindow(
        neighbors: [ClipItem],
        excluding activeID: String,
        localURLProvider: (String) -> URL?
    ) {
        let keepIDs = Set(neighbors.map(\.id))
        for existingKey in Array(preloadedItems.keys) where !keepIDs.contains(existingKey) {
            preloadedItems.removeValue(forKey: existingKey)
        }

        for neighbor in neighbors where neighbor.id != activeID && preloadedItems[neighbor.id] == nil {
            let url = localURLProvider(neighbor.id) ?? neighbor.streamURL
            let item = makePlayerItem(url: url)
            preloadedItems[neighbor.id] = item
        }
    }

    private func setupPlayerObservers() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, !self.isScrubbing else { return }
                let secs = CMTimeGetSeconds(time)
                if secs.isFinite && secs >= 0 {
                    self.currentTime = secs
                }
                if let itemDur = self.player.currentItem?.duration {
                    let total = CMTimeGetSeconds(itemDur)
                    if total.isFinite && total > 0 {
                        self.duration = total
                    }
                }
            }
        }

        timeControlObservation = player.observe(\.timeControlStatus, options: [.new, .initial]) { [weak self] observedPlayer, _ in
            let status = observedPlayer.timeControlStatus
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch status {
                case .waitingToPlayAtSpecifiedRate:
                    self.isBuffering = true
                case .playing:
                    self.isBuffering = false
                    self.isPlaying = true
                case .paused:
                    self.isBuffering = false
                @unknown default:
                    break
                }
            }
        }

        endPlaybackObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let endedObject = note.object as? AVPlayerItem
            Task { @MainActor [weak self] in
                guard let self,
                      let current = self.player.currentItem,
                      endedObject === current else { return }

                if self.loopCurrentClip {
                    self.player.seek(to: .zero)
                    self.play()
                } else if self.autoAdvanceOnFinish {
                    self.onAdvanceToNextClip?()
                } else {
                    self.isPlaying = false
                }
            }
        }
    }

    private func observeItemStatus(_ item: AVPlayerItem, for clip: ClipItem) {
        statusObservation?.invalidate()
        let clipID = clip.id
        statusObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] observedItem, _ in
            let status = observedItem.status
            let errMsg = observedItem.error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self, self.currentClipID == clipID else { return }
                switch status {
                case .readyToPlay:
                    self.isBuffering = false
                    self.playbackError = nil
                case .failed:
                    self.isBuffering = false
                    self.isPlaying = false
                    await self.diagnosePlaybackFailure(for: clip, fallbackError: errMsg)
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }
    }

    private func diagnosePlaybackFailure(for clip: ClipItem, fallbackError: String?) async {
        switch clip.source {
        case .twiclip:
            if let health = try? await TwiClipAPIClient.shared.checkMediaHealth(clipID: clip.id),
               health.isExpired {
                playbackError = "原推文视频已失效或已被作者删除"
                return
            }
        case .pektino:
            if let code = clip.pektinoUrlCd {
                await TwiClipAPIClient.shared.reportPektinoBroken(urlCd: code)
            }
        }
        playbackError = fallbackError ?? "视频流加载失败，请检查网络或上滑切换下一条"
    }
}
