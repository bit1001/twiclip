import AVFoundation
import Foundation
import Observation
import SwiftData
import UIKit

struct DownloadLiveProgress: Equatable, Sendable {
    var receivedBytes: Int64
    var expectedBytes: Int64

    var fractionCompleted: Double {
        guard expectedBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(receivedBytes) / Double(expectedBytes)))
    }
}

@MainActor
@Observable
final class DownloadManager {
    private let modelContext: ModelContext
    private(set) var records: [DownloadedVideoRecord] = []
    private(set) var liveProgress: [String: DownloadLiveProgress] = [:]

    var maxConcurrentDownloads: Int {
        didSet {
            UserDefaults.standard.set(maxConcurrentDownloads, forKey: "twiclip.maxConcurrentDownloads")
            scheduleQueuedTasksIfNeeded()
        }
    }

    private let mediaRootURL: URL
    private let videosDirectoryURL: URL
    private let coversDirectoryURL: URL

    @ObservationIgnored private let bridgeDelegate: DownloadSessionBridge
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private var activeTasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored private var resolvingTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var taskIDToClipID: [Int: String] = [:]
    @ObservationIgnored private var resumeDataStore: [String: Data] = [:]

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        let savedConcurrency = UserDefaults.standard.integer(forKey: "twiclip.maxConcurrentDownloads")
        self.maxConcurrentDownloads = (1...5).contains(savedConcurrency) ? savedConcurrency : 3

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        var root = docs.appendingPathComponent("MediaLibrary", isDirectory: true)
        let videosDir = root.appendingPathComponent("Videos", isDirectory: true)
        let coversDir = root.appendingPathComponent("Covers", isDirectory: true)

        try? FileManager.default.createDirectory(at: videosDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: coversDir, withIntermediateDirectories: true)

        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? root.setResourceValues(resourceValues)

        self.mediaRootURL = root
        self.videosDirectoryURL = videosDir
        self.coversDirectoryURL = coversDir

        let delegate = DownloadSessionBridge()
        self.bridgeDelegate = delegate

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 3600
        config.httpShouldSetCookies = false
        config.httpAdditionalHeaders = [
            "User-Agent": TwiClipConstants.userAgent
        ]
        self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        delegate.owner = self

        recoverInterruptedStatesAndReload()
    }

    var activeQueueRecords: [DownloadedVideoRecord] {
        records.filter { $0.state != .completed }
    }

    var completedRecords: [DownloadedVideoRecord] {
        records.filter { $0.state == .completed }
    }

    func record(for clipID: String) -> DownloadedVideoRecord? {
        records.first(where: { $0.clipID == clipID })
    }

    func isDownloaded(_ clipID: String) -> Bool {
        localVideoFileURL(for: clipID) != nil
    }

    func localVideoFileURL(for clipID: String) -> URL? {
        guard let rec = record(for: clipID),
              rec.state == .completed,
              let rel = rec.localVideoRelativePath else {
            return nil
        }
        let fileURL = mediaRootURL.appendingPathComponent(rel)
        return FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
    }

    func localCoverFileURL(for clipID: String) -> URL? {
        guard let rec = record(for: clipID),
              let rel = rec.localCoverRelativePath else {
            return nil
        }
        let fileURL = mediaRootURL.appendingPathComponent(rel)
        return FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
    }

    func reloadFromDisk() {
        let descriptor = FetchDescriptor<DownloadedVideoRecord>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        self.records = (try? modelContext.fetch(descriptor)) ?? []
    }

    private func recoverInterruptedStatesAndReload() {
        reloadFromDisk()
        var changed = false
        for rec in records where rec.state == .downloading {
            rec.state = .paused
            rec.errorMessage = "应用重启后已暂停，点击可继续下载"
            changed = true
        }
        if changed {
            try? modelContext.save()
            reloadFromDisk()
        }
        scheduleQueuedTasksIfNeeded()
    }

    // MARK: - Enqueue Downloads

    @discardableResult
    func enqueueClip(_ item: ClipItem) -> DownloadedVideoRecord {
        if let existing = record(for: item.id) {
            if existing.state == .failed || existing.state == .paused {
                retryDownload(clipID: item.id)
            }
            return existing
        }

        let kind: DownloadSourceKind
        switch item.source {
        case .twiclip: kind = .twiclip
        case .pektino: kind = .pektino
        case .xvideos: kind = .xvideos
        case .pinse: kind = .pinse
        }

        let title: String
        if let clipTitle = item.title, !clipTitle.isEmpty {
            title = clipTitle
        } else if let author = item.authorHandle, !author.isEmpty {
            title = "@\(author) · \(item.displayShortID)"
        } else {
            title = "\(item.source.displayName) #\(item.displayShortID)"
        }

        let initialRemoteURL: String
        if item.source == .xvideos || item.source == .pinse {
            initialRemoteURL = item.page ?? item.tweetRedirectURL.absoluteString
        } else {
            initialRemoteURL = item.downloadURL.absoluteString
        }

        let newRecord = DownloadedVideoRecord(
            clipID: item.id,
            titleLabel: title,
            sourceKind: kind,
            state: .queued,
            remoteVideoURLString: initialRemoteURL,
            originalPageURLString: item.tweetRedirectURL.absoluteString,
            directCoverURLString: item.directCoverURLString,
            durationSeconds: item.durationSeconds,
            likes: item.likes,
            views: item.views
        )
        modelContext.insert(newRecord)
        try? modelContext.save()
        reloadFromDisk()

        let clipID = item.id
        let coverURL = item.coverURL
        Task {
            if let coverData = await CoverImageCache.shared.cachedData(for: coverURL) {
                await saveCoverData(coverData, for: clipID)
            }
        }

        scheduleQueuedTasksIfNeeded()
        return newRecord
    }

    @discardableResult
    func enqueueExternalVideoURL(_ rawInput: String) throws -> DirectVideoDownloadTarget {
        let target = try TweetURLValidator.validateAnyVideoURL(rawInput)
        let clipID = target.clipIdentifier

        if let existing = record(for: clipID) {
            if existing.state == .failed || existing.state == .paused {
                retryDownload(clipID: clipID)
            }
            return target
        }

        let newRecord: DownloadedVideoRecord
        switch target {
        case .xTweet(let validated):
            newRecord = DownloadedVideoRecord(
                clipID: clipID,
                titleLabel: "X 推文 \(validated.statusID)",
                sourceKind: .xTweet,
                state: .queued,
                remoteVideoURLString: validated.saveEndpointURL.absoluteString,
                originalPageURLString: validated.canonicalTweetURL.absoluteString
            )

        case .xvideos(let eid, let pageURL):
            newRecord = DownloadedVideoRecord(
                clipID: clipID,
                titleLabel: "XVideos #\(eid)",
                sourceKind: .xvideos,
                state: .queued,
                remoteVideoURLString: pageURL.absoluteString,
                originalPageURLString: pageURL.absoluteString
            )

        case .pinse(let vid, let pageURL):
            newRecord = DownloadedVideoRecord(
                clipID: clipID,
                titleLabel: "91PinSe #\(vid)",
                sourceKind: .pinse,
                state: .queued,
                remoteVideoURLString: pageURL.absoluteString,
                originalPageURLString: pageURL.absoluteString
            )
        }

        modelContext.insert(newRecord)
        try? modelContext.save()
        reloadFromDisk()
        scheduleQueuedTasksIfNeeded()
        return target
    }

    @discardableResult
    func enqueueTweetURL(_ rawInput: String) throws -> ValidatedTweetURL {
        let validated = try TweetURLValidator.validate(rawInput)
        _ = try enqueueExternalVideoURL(rawInput)
        return validated
    }

    // MARK: - Task Control

    func pauseDownload(clipID: String) {
        guard let rec = record(for: clipID) else { return }
        if let resolveTask = resolvingTasks.removeValue(forKey: clipID) {
            resolveTask.cancel()
        }
        if let task = activeTasks.removeValue(forKey: clipID) {
            taskIDToClipID.removeValue(forKey: task.taskIdentifier)
            task.cancel { [weak self] data in
                guard let data else { return }
                Task { @MainActor [weak self] in
                    self?.resumeDataStore[clipID] = data
                }
            }
        }
        rec.state = .paused
        rec.errorMessage = nil
        try? modelContext.save()
        reloadFromDisk()
        scheduleQueuedTasksIfNeeded()
    }

    func resumeDownload(clipID: String) {
        guard let rec = record(for: clipID), rec.state == .paused || rec.state == .failed else { return }
        rec.state = .queued
        rec.errorMessage = nil
        try? modelContext.save()
        reloadFromDisk()
        scheduleQueuedTasksIfNeeded()
    }

    func retryDownload(clipID: String) {
        resumeDataStore.removeValue(forKey: clipID)
        liveProgress.removeValue(forKey: clipID)
        guard let rec = record(for: clipID) else { return }
        rec.state = .queued
        rec.errorMessage = nil
        try? modelContext.save()
        reloadFromDisk()
        scheduleQueuedTasksIfNeeded()
    }

    func deleteDownload(clipID: String) {
        if let resolveTask = resolvingTasks.removeValue(forKey: clipID) {
            resolveTask.cancel()
        }
        if let task = activeTasks.removeValue(forKey: clipID) {
            taskIDToClipID.removeValue(forKey: task.taskIdentifier)
            task.cancel()
        }
        resumeDataStore.removeValue(forKey: clipID)
        liveProgress.removeValue(forKey: clipID)

        if let rec = record(for: clipID) {
            if let videoRel = rec.localVideoRelativePath {
                try? FileManager.default.removeItem(at: mediaRootURL.appendingPathComponent(videoRel))
            }
            if let coverRel = rec.localCoverRelativePath {
                try? FileManager.default.removeItem(at: mediaRootURL.appendingPathComponent(coverRel))
            }
            modelContext.delete(rec)
            try? modelContext.save()
            reloadFromDisk()
        }
        scheduleQueuedTasksIfNeeded()
    }

    func deleteAllCompletedDownloads() {
        let completedIDs = completedRecords.map(\.clipID)
        for id in completedIDs {
            deleteDownload(clipID: id)
        }
    }

    func totalDiskUsageBytes() -> Int64 {
        var sum: Int64 = 0
        for dir in [videosDirectoryURL, coversDirectoryURL] {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for fileURL in urls {
                if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    sum += Int64(size)
                }
            }
        }
        return sum
    }

    // MARK: - Queue Scheduling

    private func scheduleQueuedTasksIfNeeded() {
        let activeCount = activeTasks.count + resolvingTasks.count
        guard activeCount < maxConcurrentDownloads else { return }

        let availableSlots = maxConcurrentDownloads - activeCount
        let queued = records
            .filter { $0.state == .queued && activeTasks[$0.clipID] == nil && resolvingTasks[$0.clipID] == nil }
            .sorted { $0.createdAt < $1.createdAt }
            .prefix(availableSlots)

        for rec in queued {
            startTask(for: rec)
        }
    }

    private func startTask(for rec: DownloadedVideoRecord) {
        let clipID = rec.clipID

        // 1. 91PinSe: resolves playback API; downloads MP4 directly or downloads HLS MPEG-TS segments & remuxes to MP4
        if rec.sourceKind == .pinse || clipID.hasPrefix("91pinse:") {
            startPinseDownloadTask(for: rec)
            return
        }

        // 2. XVideos requires resolving a fresh signed MP4 CDN URL if no recent resumeData is held
        if (rec.sourceKind == .xvideos || clipID.hasPrefix("xvideos:")) && resumeDataStore[clipID] == nil {
            rec.state = .downloading
            rec.errorMessage = nil
            liveProgress[clipID] = DownloadLiveProgress(receivedBytes: 0, expectedBytes: 0)
            try? modelContext.save()
            reloadFromDisk()

            let lookupTarget = rec.originalPageURLString ?? clipID
            let resolveTask = Task { [weak self] in
                do {
                    let stream = try await XVideosStreamResolver.shared.resolve(rawURLOrID: lookupTarget)
                    guard !Task.isCancelled else { return }
                    guard let self else { return }
                    self.resolvingTasks.removeValue(forKey: clipID)

                    guard let currentRec = self.record(for: clipID), currentRec.state == .downloading else {
                        return
                    }
                    guard let mp4URL = stream.preferredDownloadURL else {
                        currentRec.state = .failed
                        currentRec.errorMessage = "该视频未提供可下载的 MP4 直链"
                        self.liveProgress.removeValue(forKey: clipID)
                        try? self.modelContext.save()
                        self.reloadFromDisk()
                        self.scheduleQueuedTasksIfNeeded()
                        return
                    }

                    if let resolvedTitle = stream.title, !resolvedTitle.isEmpty,
                       currentRec.titleLabel.hasPrefix("XVideos #") {
                        currentRec.titleLabel = resolvedTitle
                    }
                    if let dur = stream.durationSeconds, dur > 0 {
                        currentRec.durationSeconds = dur
                    }
                    if let thumb = stream.thumbnailURL {
                        currentRec.directCoverURLString = thumb.absoluteString
                        if self.localCoverFileURL(for: clipID) == nil {
                            Task {
                                if let coverData = await CoverImageCache.shared.cachedData(for: thumb) {
                                    await self.saveCoverData(coverData, for: clipID)
                                }
                            }
                        }
                    }

                    currentRec.remoteVideoURLString = mp4URL.absoluteString
                    try? self.modelContext.save()
                    self.launchURLSessionDownload(for: currentRec, resolvedURL: mp4URL)
                } catch {
                    guard !Task.isCancelled else { return }
                    guard let self else { return }
                    self.resolvingTasks.removeValue(forKey: clipID)
                    if let currentRec = self.record(for: clipID) {
                        currentRec.state = .failed
                        currentRec.errorMessage = error.localizedDescription
                        try? self.modelContext.save()
                    }
                    self.liveProgress.removeValue(forKey: clipID)
                    self.reloadFromDisk()
                    self.scheduleQueuedTasksIfNeeded()
                }
            }

            resolvingTasks[clipID] = resolveTask
            return
        }

        guard let remoteURL = URL(string: rec.remoteVideoURLString) else {
            rec.state = .failed
            rec.errorMessage = "下载地址无效"
            try? modelContext.save()
            reloadFromDisk()
            return
        }

        launchURLSessionDownload(for: rec, resolvedURL: remoteURL)
    }

    private func startPinseDownloadTask(for rec: DownloadedVideoRecord) {
        let clipID = rec.clipID
        rec.state = .downloading
        rec.errorMessage = nil
        liveProgress[clipID] = DownloadLiveProgress(receivedBytes: 0, expectedBytes: 0)
        try? modelContext.save()
        reloadFromDisk()

        let lookupTarget = rec.originalPageURLString ?? clipID
        let hlsTask = Task { [weak self] in
            do {
                let resolved = try await PinseStreamResolver.shared.resolve(rawURLOrID: lookupTarget)
                try Task.checkCancellation()
                guard let self else { return }

                // Enrich metadata/cover from page HTML if record came from raw URL paste
                if let currentRec = self.record(for: clipID),
                   currentRec.titleLabel.hasPrefix("91PinSe #") || self.localCoverFileURL(for: clipID) == nil {
                    await self.enrichPinseMetadataIfNeeded(clipID: clipID, pageURL: resolved.canonicalPageURL)
                }

                if !resolved.isHLS {
                    self.resolvingTasks.removeValue(forKey: clipID)
                    guard let currentRec = self.record(for: clipID), currentRec.state == .downloading else { return }
                    currentRec.remoteVideoURLString = resolved.primaryURL.absoluteString
                    try? self.modelContext.save()
                    self.launchURLSessionDownload(for: currentRec, resolvedURL: resolved.primaryURL)
                    return
                }

                let stagedMP4URL = try await self.downloadPinseHLSToStagedMP4(clipID: clipID, manifestURL: resolved.primaryURL)
                try Task.checkCancellation()
                self.resolvingTasks.removeValue(forKey: clipID)
                self.finalizeStagedMP4(clipID: clipID, stagedURL: stagedMP4URL)
            } catch is CancellationError {
                // Paused or deleted by user
            } catch {
                guard !Task.isCancelled else { return }
                guard let self else { return }
                self.resolvingTasks.removeValue(forKey: clipID)
                if let currentRec = self.record(for: clipID) {
                    currentRec.state = .failed
                    currentRec.errorMessage = error.localizedDescription
                    try? self.modelContext.save()
                }
                self.liveProgress.removeValue(forKey: clipID)
                self.reloadFromDisk()
                self.scheduleQueuedTasksIfNeeded()
            }
        }

        resolvingTasks[clipID] = hlsTask
    }

    private func enrichPinseMetadataIfNeeded(clipID: String, pageURL: URL) async {
        var req = URLRequest(url: pageURL)
        req.setValue(nil, forHTTPHeaderField: "Referer")
        guard let (data, _) = try? await session.data(for: req) else { return }
        let html = String(decoding: data, as: UTF8.self)

        if let rec = record(for: clipID) {
            if rec.titleLabel.hasPrefix("91PinSe #"),
               let titleMatch = html.range(of: #"data-video-title=["']([^"']+)["']"#, options: .regularExpression) {
                let snippet = String(html[titleMatch])
                if let q1 = snippet.firstIndex(of: "\""), let q2 = snippet.lastIndex(of: "\""), q1 < q2 {
                    let extracted = XVideosParser.decodeHTMLEntities(String(snippet[snippet.index(after: q1)..<q2]))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !extracted.isEmpty {
                        rec.titleLabel = extracted
                    }
                }
            }

            if localCoverFileURL(for: clipID) == nil,
               let posterMatch = html.range(of: #"poster=["'](https?://[^"']+)["']"#, options: .regularExpression) {
                let snippet = String(html[posterMatch])
                if let q1 = snippet.firstIndex(of: "\""), let q2 = snippet.lastIndex(of: "\""), q1 < q2 {
                    let urlStr = String(snippet[snippet.index(after: q1)..<q2])
                    rec.directCoverURLString = urlStr
                    if let posterURL = URL(string: urlStr),
                       let coverData = await CoverImageCache.shared.cachedData(for: posterURL) {
                        await saveCoverData(coverData, for: clipID)
                    }
                }
            }
            try? modelContext.save()
            reloadFromDisk()
        }
    }

    private func downloadPinseHLSToStagedMP4(clipID: String, manifestURL: URL) async throws -> URL {
        let downloadSession = self.session
        var activeManifestURL = manifestURL
        var segmentURLs: [URL] = []

        for _ in 0..<2 {
            var mReq = URLRequest(url: activeManifestURL)
            mReq.setValue(nil, forHTTPHeaderField: "Referer")
            let (mData, mResp) = try await XVideosStreamResolver.fetchWithSingleRetry(request: mReq, session: downloadSession)
            if let http = mResp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw TwiClipAPIError.httpStatus(http.statusCode)
            }
            let mText = String(decoding: mData, as: UTF8.self)
            let parsed = PinseParser.parseHLSManifestSegments(manifestText: mText, manifestURL: activeManifestURL)
            if let variant = parsed.variantPlaylistURL {
                activeManifestURL = variant
            } else {
                segmentURLs = parsed.segmentURLs
                break
            }
        }

        guard !segmentURLs.isEmpty else {
            throw TwiClipAPIError.videoNotFoundInTweet
        }

        let stagingDir = FileManager.default.temporaryDirectory.appendingPathComponent("TwiClipStaging", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        let stagingTSURL = stagingDir.appendingPathComponent("hls_\(UUID().uuidString).ts")
        let stagedMP4URL = stagingDir.appendingPathComponent("remux_\(UUID().uuidString).mp4")

        FileManager.default.createFile(atPath: stagingTSURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: stagingTSURL) }

        let fileHandle = try FileHandle(forWritingTo: stagingTSURL)
        defer { try? fileHandle.close() }

        let totalSegments = segmentURLs.count
        let batchConcurrency = 4
        var completedSegments = 0
        var totalBytesReceived: Int64 = 0

        var batchStart = 0
        while batchStart < totalSegments {
            try Task.checkCancellation()
            let batchEnd = min(totalSegments, batchStart + batchConcurrency)
            let slice = Array(segmentURLs[batchStart..<batchEnd])

            let batchPayloads = try await withThrowingTaskGroup(of: (Int, Data).self) { group -> [(Int, Data)] in
                for (offsetInBatch, segURL) in slice.enumerated() {
                    group.addTask {
                        var sReq = URLRequest(url: segURL)
                        sReq.setValue(nil, forHTTPHeaderField: "Referer")
                        let (raw, resp) = try await XVideosStreamResolver.fetchWithSingleRetry(request: sReq, session: downloadSession)
                        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                            throw TwiClipAPIError.httpStatus(http.statusCode)
                        }
                        let syncOff = PinseHLSResourceLoader.detectMPEGTSSyncOffset(in: raw)
                        let cleanTS = syncOff > 0 ? raw.subdata(in: syncOff..<raw.count) : raw
                        return (offsetInBatch, cleanTS)
                    }
                }

                var collected: [(Int, Data)] = []
                collected.reserveCapacity(slice.count)
                for try await pair in group {
                    collected.append(pair)
                }
                return collected.sorted { $0.0 < $1.0 }
            }

            for (_, tsBytes) in batchPayloads {
                try fileHandle.write(contentsOf: tsBytes)
                totalBytesReceived += Int64(tsBytes.count)
                completedSegments += 1
            }

            let estimatedTotalBytes = max(
                totalBytesReceived,
                (totalBytesReceived * Int64(totalSegments)) / Int64(max(1, completedSegments))
            )
            self.liveProgress[clipID] = DownloadLiveProgress(
                receivedBytes: totalBytesReceived,
                expectedBytes: Int64(Double(estimatedTotalBytes) * 1.02)
            )

            batchStart = batchEnd
        }

        try? fileHandle.close()
        try Task.checkCancellation()

        // Remux concatenated MPEG-TS into a native ISO-BMFF .mp4 off the main thread
        try await Task.detached(priority: .userInitiated) {
            try await MPEGTSMP4Remuxer.remuxFile(at: stagingTSURL, to: stagedMP4URL)
        }.value

        return stagedMP4URL
    }

    private func finalizeStagedMP4(clipID: String, stagedURL: URL) {
        guard let rec = record(for: clipID) else {
            try? FileManager.default.removeItem(at: stagedURL)
            return
        }

        let safeName = Self.safeFilename(for: clipID)
        let relativeVideoPath = "Videos/\(safeName).mp4"
        let destinationURL = mediaRootURL.appendingPathComponent(relativeVideoPath)

        do {
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.moveItem(at: stagedURL, to: destinationURL)
            let fileSize = (try? destinationURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0

            rec.localVideoRelativePath = relativeVideoPath
            rec.fileSizeBytes = fileSize
            rec.state = .completed
            rec.completedAt = .now
            rec.errorMessage = nil

            liveProgress.removeValue(forKey: clipID)
            try? modelContext.save()
            reloadFromDisk()
            scheduleQueuedTasksIfNeeded()

            Task {
                await enrichCompletedVideoMetadata(clipID: clipID, videoFileURL: destinationURL)
            }
        } catch {
            try? FileManager.default.removeItem(at: stagedURL)
            rec.state = .failed
            rec.errorMessage = "保存 MP4 文件失败：\(error.localizedDescription)"
            liveProgress.removeValue(forKey: clipID)
            try? modelContext.save()
            reloadFromDisk()
            scheduleQueuedTasksIfNeeded()
        }
    }

    private func launchURLSessionDownload(for rec: DownloadedVideoRecord, resolvedURL: URL) {
        let clipID = rec.clipID
        let task: URLSessionDownloadTask
        if let resumeData = resumeDataStore.removeValue(forKey: clipID) {
            task = session.downloadTask(withResumeData: resumeData)
        } else {
            var request = URLRequest(url: resolvedURL)
            request.setValue(nil, forHTTPHeaderField: "Referer")
            task = session.downloadTask(with: request)
        }

        rec.state = .downloading
        rec.errorMessage = nil
        try? modelContext.save()

        activeTasks[clipID] = task
        taskIDToClipID[task.taskIdentifier] = clipID
        liveProgress[clipID] = liveProgress[clipID] ?? DownloadLiveProgress(receivedBytes: 0, expectedBytes: 0)
        reloadFromDisk()
        task.resume()
    }

    // MARK: - Session Callbacks

    fileprivate func handleProgress(taskID: Int, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let clipID = taskIDToClipID[taskID] else { return }
        liveProgress[clipID] = DownloadLiveProgress(
            receivedBytes: totalBytesWritten,
            expectedBytes: totalBytesExpectedToWrite
        )
    }

    fileprivate func handleStagingFinished(taskID: Int, stagedURL: URL, response: URLResponse?) {
        guard let clipID = taskIDToClipID[taskID],
              let rec = record(for: clipID) else {
            try? FileManager.default.removeItem(at: stagedURL)
            return
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: stagedURL)
            rec.state = .failed
            if http.statusCode == 404 && rec.sourceKind == .xTweet {
                rec.errorMessage = "未在该推文中找到公开视频（HTTP 404）"
            } else {
                rec.errorMessage = "视频源不可用（HTTP \(http.statusCode)）"
            }
            cleanupTaskBookkeeping(taskID: taskID, clipID: clipID)
            try? modelContext.save()
            reloadFromDisk()
            scheduleQueuedTasksIfNeeded()
            return
        }

        let safeName = Self.safeFilename(for: clipID)
        let relativeVideoPath = "Videos/\(safeName).mp4"
        let destinationURL = mediaRootURL.appendingPathComponent(relativeVideoPath)

        do {
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.moveItem(at: stagedURL, to: destinationURL)

            let fileSize = (try? destinationURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            if fileSize < 1024 {
                try? FileManager.default.removeItem(at: destinationURL)
                rec.state = .failed
                rec.errorMessage = "下载内容为空或视频源已失效"
                cleanupTaskBookkeeping(taskID: taskID, clipID: clipID)
                try? modelContext.save()
                reloadFromDisk()
                scheduleQueuedTasksIfNeeded()
                return
            }

            rec.localVideoRelativePath = relativeVideoPath
            rec.fileSizeBytes = fileSize
            rec.state = .completed
            rec.completedAt = .now
            rec.errorMessage = nil

            cleanupTaskBookkeeping(taskID: taskID, clipID: clipID)
            try? modelContext.save()
            reloadFromDisk()
            scheduleQueuedTasksIfNeeded()

            Task {
                await enrichCompletedVideoMetadata(clipID: clipID, videoFileURL: destinationURL)
            }
        } catch {
            try? FileManager.default.removeItem(at: stagedURL)
            rec.state = .failed
            rec.errorMessage = "保存视频文件失败：\(error.localizedDescription)"
            cleanupTaskBookkeeping(taskID: taskID, clipID: clipID)
            try? modelContext.save()
            reloadFromDisk()
            scheduleQueuedTasksIfNeeded()
        }
    }

    fileprivate func handleCompletionError(taskID: Int, error: Error) {
        guard let clipID = taskIDToClipID[taskID],
              let rec = record(for: clipID) else { return }

        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            if let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                resumeDataStore[clipID] = resumeData
            }
            return
        }

        if let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            resumeDataStore[clipID] = resumeData
        }

        rec.state = .failed
        rec.errorMessage = error.localizedDescription
        cleanupTaskBookkeeping(taskID: taskID, clipID: clipID)
        try? modelContext.save()
        reloadFromDisk()
        scheduleQueuedTasksIfNeeded()
    }

    private func cleanupTaskBookkeeping(taskID: Int, clipID: String) {
        taskIDToClipID.removeValue(forKey: taskID)
        activeTasks.removeValue(forKey: clipID)
        resolvingTasks.removeValue(forKey: clipID)
        liveProgress.removeValue(forKey: clipID)
    }

    private func saveCoverData(_ data: Data, for clipID: String) async {
        guard let rec = record(for: clipID) else { return }
        let safeName = Self.safeFilename(for: clipID)
        let relativePath = "Covers/\(safeName).jpg"
        let dest = mediaRootURL.appendingPathComponent(relativePath)
        do {
            try data.write(to: dest, options: .atomic)
            rec.localCoverRelativePath = relativePath
            try? modelContext.save()
            reloadFromDisk()
        } catch {
            // Non-fatal
        }
    }

    private func enrichCompletedVideoMetadata(clipID: String, videoFileURL: URL) async {
        let asset = AVURLAsset(url: videoFileURL)
        var detectedDuration: Double?
        if let cmDuration = try? await asset.load(.duration) {
            let secs = CMTimeGetSeconds(cmDuration)
            if secs.isFinite && secs > 0 {
                detectedDuration = secs
            }
        }

        var extractedJPEG: Data?
        let needsCover = localCoverFileURL(for: clipID) == nil
        if needsCover {
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 720, height: 1280)
            let sampleTime = CMTime(seconds: min(1.0, (detectedDuration ?? 1.0) * 0.15), preferredTimescale: 600)
            if let (cgImage, _) = try? await generator.image(at: sampleTime) {
                extractedJPEG = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.85)
            }
        }

        if let rec = record(for: clipID) {
            if let detectedDuration, (rec.durationSeconds == nil || rec.durationSeconds == 0) {
                rec.durationSeconds = detectedDuration
            }
            try? modelContext.save()
        }

        if let extractedJPEG {
            await saveCoverData(extractedJPEG, for: clipID)
        } else {
            reloadFromDisk()
        }
    }

    private static func safeFilename(for rawID: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let transformed = rawID.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let result = String(transformed)
        return result.isEmpty ? UUID().uuidString : result
    }
}

private final class DownloadSessionBridge: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    weak var owner: DownloadManager?

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var sanitized = request
        sanitized.setValue(nil, forHTTPHeaderField: "Referer")
        completionHandler(sanitized)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let taskID = downloadTask.taskIdentifier
        Task { @MainActor [weak self] in
            self?.owner?.handleProgress(
                taskID: taskID,
                totalBytesWritten: totalBytesWritten,
                totalBytesExpectedToWrite: totalBytesExpectedToWrite
            )
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let stagingDir = FileManager.default.temporaryDirectory.appendingPathComponent("TwiClipStaging", isDirectory: true)
        try? FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        let stagedURL = stagingDir.appendingPathComponent(UUID().uuidString + ".mp4")

        do {
            try FileManager.default.moveItem(at: location, to: stagedURL)
        } catch {
            let taskID = downloadTask.taskIdentifier
            Task { @MainActor [weak self] in
                self?.owner?.handleCompletionError(taskID: taskID, error: error)
            }
            return
        }

        let taskID = downloadTask.taskIdentifier
        let response = downloadTask.response
        Task { @MainActor [weak self] in
            self?.owner?.handleStagingFinished(taskID: taskID, stagedURL: stagedURL, response: response)
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error else { return }
        let taskID = task.taskIdentifier
        Task { @MainActor [weak self] in
            self?.owner?.handleCompletionError(taskID: taskID, error: error)
        }
    }
}
