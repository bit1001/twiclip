import Foundation
import SwiftData

@Model
final class FavoriteClipRecord {
    @Attribute(.unique) var clipID: String
    var sourceRaw: String?
    var remoteNumericID: Int?
    var likes: Int
    var sourceLikes: Int?
    var estimatedLikes: Double?
    var siteLikes: Int?
    var views: Int
    var durationSeconds: Double?
    var page: String?
    var directCoverURLString: String?
    var directVideoURLString: String?
    var directTweetURLString: String?
    var authorHandle: String?
    var videoTitle: String?
    var qualityBadge: String?
    var favoritedAt: Date

    init(
        clipID: String,
        source: VideoSiteSource = .twiclip,
        remoteNumericID: Int? = nil,
        likes: Int = 0,
        sourceLikes: Int? = nil,
        estimatedLikes: Double? = nil,
        siteLikes: Int? = nil,
        views: Int = 0,
        durationSeconds: Double? = nil,
        page: String? = nil,
        directCoverURLString: String? = nil,
        directVideoURLString: String? = nil,
        directTweetURLString: String? = nil,
        authorHandle: String? = nil,
        videoTitle: String? = nil,
        qualityBadge: String? = nil,
        favoritedAt: Date = .now
    ) {
        self.clipID = clipID
        self.sourceRaw = source.rawValue
        self.remoteNumericID = remoteNumericID
        self.likes = likes
        self.sourceLikes = sourceLikes
        self.estimatedLikes = estimatedLikes
        self.siteLikes = siteLikes
        self.views = views
        self.durationSeconds = durationSeconds
        self.page = page
        self.directCoverURLString = directCoverURLString
        self.directVideoURLString = directVideoURLString
        self.directTweetURLString = directTweetURLString
        self.authorHandle = authorHandle
        self.videoTitle = videoTitle
        self.qualityBadge = qualityBadge
        self.favoritedAt = favoritedAt
    }

    convenience init(from item: ClipItem, favoritedAt: Date = .now) {
        self.init(
            clipID: item.id,
            source: item.source,
            remoteNumericID: item.remoteNumericID,
            likes: item.likes,
            sourceLikes: item.sourceLikes,
            estimatedLikes: item.estimatedLikes,
            siteLikes: item.siteLikes,
            views: item.views,
            durationSeconds: item.durationSeconds,
            page: item.page,
            directCoverURLString: item.directCoverURLString,
            directVideoURLString: item.directVideoURLString,
            directTweetURLString: item.directTweetURLString,
            authorHandle: item.authorHandle,
            videoTitle: item.title,
            qualityBadge: item.qualityBadge,
            favoritedAt: favoritedAt
        )
    }

    var source: VideoSiteSource {
        get {
            if let raw = sourceRaw, let parsed = VideoSiteSource(rawValue: raw) {
                return parsed
            }
            if clipID.hasPrefix("91pinse:") { return .pinse }
            if clipID.hasPrefix("xvideos:") { return .xvideos }
            if clipID.hasPrefix("pektino:") { return .pektino }
            return .twiclip
        }
        set {
            sourceRaw = newValue.rawValue
        }
    }

    func update(from item: ClipItem) {
        self.source = item.source
        if let numID = item.remoteNumericID {
            self.remoteNumericID = numID
        }
        self.likes = item.likes
        self.sourceLikes = item.sourceLikes
        self.estimatedLikes = item.estimatedLikes
        self.siteLikes = item.siteLikes
        self.views = item.views
        if let dur = item.durationSeconds, dur > 0 {
            self.durationSeconds = dur
        }
        if let page = item.page {
            self.page = page
        }
        if let cover = item.directCoverURLString {
            self.directCoverURLString = cover
        }
        if let video = item.directVideoURLString {
            self.directVideoURLString = video
        }
        if let tweet = item.directTweetURLString {
            self.directTweetURLString = tweet
        }
        if let author = item.authorHandle {
            self.authorHandle = author
        }
        if let title = item.title {
            self.videoTitle = title
        }
        if let badge = item.qualityBadge {
            self.qualityBadge = badge
        }
    }

    func toClipItem(rank: Int? = nil) -> ClipItem {
        ClipItem(
            id: clipID,
            source: source,
            remoteNumericID: remoteNumericID,
            rank: rank,
            likes: likes,
            sourceLikes: sourceLikes,
            estimatedLikes: estimatedLikes,
            siteLikes: siteLikes,
            views: views,
            durationSeconds: durationSeconds,
            page: page,
            directCoverURLString: directCoverURLString,
            directVideoURLString: directVideoURLString,
            directTweetURLString: directTweetURLString,
            authorHandle: authorHandle,
            title: videoTitle,
            qualityBadge: qualityBadge
        )
    }
}

enum DownloadSourceKind: String, Codable, Sendable {
    case twiclip = "twiclip"
    case pektino = "pektino"
    case xvideos = "xvideos"
    case pinse = "pinse"
    case xTweet = "xTweet"

    var label: String {
        switch self {
        case .twiclip: return "TwiClip"
        case .pektino: return "Pektino"
        case .xvideos: return "XVideos"
        case .pinse: return "91PinSe"
        case .xTweet: return "X 推文解析"
        }
    }
}

enum DownloadTaskState: String, Codable, Sendable {
    case queued = "queued"
    case downloading = "downloading"
    case paused = "paused"
    case completed = "completed"
    case failed = "failed"

    var statusText: String {
        switch self {
        case .queued: return "排队等待中"
        case .downloading: return "正在下载"
        case .paused: return "已暂停"
        case .completed: return "已完成"
        case .failed: return "下载失败"
        }
    }
}

@Model
final class DownloadedVideoRecord {
    @Attribute(.unique) var clipID: String
    var titleLabel: String
    var sourceKindRaw: String
    var stateRaw: String
    var remoteVideoURLString: String
    var originalPageURLString: String?
    var directCoverURLString: String?
    var localVideoRelativePath: String?
    var localCoverRelativePath: String?
    var fileSizeBytes: Int64
    var durationSeconds: Double?
    var likes: Int
    var views: Int
    var errorMessage: String?
    var createdAt: Date
    var completedAt: Date?

    init(
        clipID: String,
        titleLabel: String,
        sourceKind: DownloadSourceKind,
        state: DownloadTaskState = .queued,
        remoteVideoURLString: String,
        originalPageURLString: String? = nil,
        directCoverURLString: String? = nil,
        localVideoRelativePath: String? = nil,
        localCoverRelativePath: String? = nil,
        fileSizeBytes: Int64 = 0,
        durationSeconds: Double? = nil,
        likes: Int = 0,
        views: Int = 0,
        errorMessage: String? = nil,
        createdAt: Date = .now,
        completedAt: Date? = nil
    ) {
        self.clipID = clipID
        self.titleLabel = titleLabel
        self.sourceKindRaw = sourceKind.rawValue
        self.stateRaw = state.rawValue
        self.remoteVideoURLString = remoteVideoURLString
        self.originalPageURLString = originalPageURLString
        self.directCoverURLString = directCoverURLString
        self.localVideoRelativePath = localVideoRelativePath
        self.localCoverRelativePath = localCoverRelativePath
        self.fileSizeBytes = fileSizeBytes
        self.durationSeconds = durationSeconds
        self.likes = likes
        self.views = views
        self.errorMessage = errorMessage
        self.createdAt = createdAt
        self.completedAt = completedAt
    }

    var sourceKind: DownloadSourceKind {
        get { DownloadSourceKind(rawValue: sourceKindRaw) ?? .twiclip }
        set { sourceKindRaw = newValue.rawValue }
    }

    var state: DownloadTaskState {
        get { DownloadTaskState(rawValue: stateRaw) ?? .queued }
        set { stateRaw = newValue.rawValue }
    }

    var formattedFileSize: String {
        guard fileSizeBytes > 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    func toClipItem() -> ClipItem {
        let mappedSource: VideoSiteSource
        if sourceKind == .pinse || clipID.hasPrefix("91pinse:") {
            mappedSource = .pinse
        } else if sourceKind == .xvideos || clipID.hasPrefix("xvideos:") {
            mappedSource = .xvideos
        } else if sourceKind == .pektino || clipID.hasPrefix("pektino:") {
            mappedSource = .pektino
        } else {
            mappedSource = .twiclip
        }

        let needsDynamic = (mappedSource == .xvideos || mappedSource == .pinse)
        return ClipItem(
            id: clipID,
            source: mappedSource,
            rank: nil,
            likes: likes,
            sourceLikes: nil,
            estimatedLikes: nil,
            siteLikes: nil,
            views: views,
            durationSeconds: durationSeconds,
            page: originalPageURLString,
            directCoverURLString: directCoverURLString,
            directVideoURLString: needsDynamic ? nil : remoteVideoURLString,
            directTweetURLString: originalPageURLString,
            title: titleLabel
        )
    }
}
