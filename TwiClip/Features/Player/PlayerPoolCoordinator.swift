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
    @ObservationIgnored private var preloadingIDs: Set<String> = []
    @ObservationIgnored private var activeResolveTask: Task<Void, Never>?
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
        localURLProvider: @escaping (String) -> URL?
    ) {
        guard currentClipID != clip.id else {
            if !isPlaying && playbackError == nil && !isBuffering {
                play()
            }
            return
        }

        activeResolveTask?.cancel()
        activeResolveTask = nil
        currentClipID = clip.id
        playbackError = nil
        currentTime = 0
        duration = clip.durationSeconds ?? 0
        isBuffering = true

        try? AVAudioSession.sharedInstance().setActive(true)

        // 1. Offline file always plays immediately without network resolution
        if let localURL = localURLProvider(clip.id) {
            isPlayingOfflineCopy = true
            let item = preloadedItems.removeValue(forKey: clip.id) ?? makePlayerItem(url: localURL)
            attachAndPlay(item: item, for: clip)
            updatePreloadWindow(neighbors: neighbors, excluding: clip.id, localURLProvider: localURLProvider)
            return
        }

        isPlayingOfflineCopy = false

        // 2. If already preloaded (including pre-resolved XVideos HLS item), attach immediately
        if let cached = preloadedItems.removeValue(forKey: clip.id) {
            attachAndPlay(item: cached, for: clip)
            updatePreloadWindow(neighbors: neighbors, excluding: clip.id, localURLProvider: localURLProvider)
            recordPlayTelemetryIfNeeded(for: clip)
            return
        }

        // 3. Dynamic resolution required (XVideos / 91PinSe)
        if clip.requiresDynamicStreamResolution {
            player.pause()
            isPlaying = false
            statusObservation?.invalidate()
            player.replaceCurrentItem(with: nil)

            let expectedID = clip.id
            activeResolveTask = Task { [weak self] in
                do {
                    guard let self else { return }
                    let (item, detectedDur) = try await self.resolveDynamicPlayerItem(for: clip)
                    guard !Task.isCancelled, self.currentClipID == expectedID else { return }

                    if let dur = detectedDur, dur > 0, self.duration <= 0 {
                        self.duration = dur
                    }
                    self.attachAndPlay(item: item, for: clip)
                } catch {
                    guard !Task.isCancelled else { return }
                    guard let self, self.currentClipID == expectedID else { return }
                    self.isBuffering = false
                    self.isPlaying = false
                    self.playbackError = error.localizedDescription
                }
            }

            updatePreloadWindow(neighbors: neighbors, excluding: clip.id, localURLProvider: localURLProvider)
            return
        }

        // 4. Direct URL streaming (TwiClip / Pektino)
        let item = makePlayerItem(url: clip.streamURL)
        attachAndPlay(item: item, for: clip)
        updatePreloadWindow(neighbors: neighbors, excluding: clip.id, localURLProvider: localURLProvider)
        recordPlayTelemetryIfNeeded(for: clip)
    }

    private func attachAndPlay(item: AVPlayerItem, for clip: ClipItem) {
        observeItemStatus(item, for: clip)
        player.replaceCurrentItem(with: item)
        player.isMuted = isMuted
        play()
    }

    private func recordPlayTelemetryIfNeeded(for clip: ClipItem) {
        guard !reportedPlayClipIDs.contains(clip.id) else { return }
        reportedPlayClipIDs.insert(clip.id)
        Task {
            await TwiClipAPIClient.shared.reportPlay(clip: clip)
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
        activeResolveTask?.cancel()
        activeResolveTask = nil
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
        preloadingIDs.removeAll()
        currentClipID = nil
    }

    // MARK: - Private Helpers

    private func makePlayerItem(url: URL) -> AVPlayerItem {
        makePlayerItem(asset: AVURLAsset(url: url))
    }

    private func makePlayerItem(asset: AVURLAsset) -> AVPlayerItem {
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 5.0
        item.audioTimePitchAlgorithm = .timeDomain
        return item
    }

    private func resolveDynamicPlayerItem(for clip: ClipItem) async throws -> (item: AVPlayerItem, detectedDuration: Double?) {
        switch clip.source {
        case .xvideos:
            let resolved = try await XVideosStreamResolver.shared.resolve(for: clip)
            guard let playbackURL = resolved.preferredPlaybackURL else {
                throw TwiClipAPIError.videoNotFoundInTweet
            }
            return (makePlayerItem(url: playbackURL), resolved.durationSeconds)

        case .pinse:
            let resolved = try await PinseStreamResolver.shared.resolve(for: clip)
            if resolved.isHLS {
                let asset = PinseHLSResourceLoader.shared.makePlayableAsset(from: resolved.primaryURL)
                return (makePlayerItem(asset: asset), nil)
            } else {
                return (makePlayerItem(url: resolved.primaryURL), nil)
            }

        case .twiclip, .pektino:
            return (makePlayerItem(url: clip.streamURL), clip.durationSeconds)
        }
    }

    private func updatePreloadWindow(
        neighbors: [ClipItem],
        excluding activeID: String,
        localURLProvider: @escaping (String) -> URL?
    ) {
        let keepIDs = Set(neighbors.map(\.id))
        for existingKey in Array(preloadedItems.keys) where !keepIDs.contains(existingKey) {
            preloadedItems.removeValue(forKey: existingKey)
        }

        for neighbor in neighbors where neighbor.id != activeID && preloadedItems[neighbor.id] == nil {
            if let localURL = localURLProvider(neighbor.id) {
                preloadedItems[neighbor.id] = makePlayerItem(url: localURL)
            } else if neighbor.requiresDynamicStreamResolution {
                guard !preloadingIDs.contains(neighbor.id) else { continue }
                preloadingIDs.insert(neighbor.id)
                let neighborID = neighbor.id
                Task { [weak self] in
                    defer {
                        Task { @MainActor [weak self] in
                            self?.preloadingIDs.remove(neighborID)
                        }
                    }
                    guard let self else { return }
                    guard let (item, _) = try? await self.resolveDynamicPlayerItem(for: neighbor) else {
                        return
                    }
                    if keepIDs.contains(neighborID), self.currentClipID != neighborID {
                        self.preloadedItems[neighborID] = item
                    }
                }
            } else {
                preloadedItems[neighbor.id] = makePlayerItem(url: neighbor.streamURL)
            }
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
                    if self.player.currentItem != nil {
                        self.isBuffering = false
                    }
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
        case .xvideos, .pinse:
            break
        }
        playbackError = fallbackError ?? "视频流加载失败，请检查网络或上滑切换下一条"
    }
}
