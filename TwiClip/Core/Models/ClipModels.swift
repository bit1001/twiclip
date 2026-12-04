import Foundation

enum TwiClipConstants {
    static let baseURL = URL(string: "https://twiclip.app")!
    static let pageSize = 40
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
}

// MARK: - Ranking Boards

enum ClipBoard: String, CaseIterable, Identifiable, Codable, Sendable {
    case heat = "heat"
    case day1 = "1d"
    case day7 = "7d"
    case day30 = "30d"
    case realtime = "realtime"
    case all = "all"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .heat: return "热门"
        case .day1: return "24小时"
        case .day7: return "7天"
        case .day30: return "30天"
        case .realtime: return "最新"
        case .all: return "全部"
        }
    }

    var iconName: String {
        switch self {
        case .heat: return "flame.fill"
        case .day1: return "clock.fill"
        case .day7: return "calendar"
        case .day30: return "calendar.badge.clock"
        case .realtime: return "bolt.fill"
        case .all: return "square.grid.2x2.fill"
        }
    }

    /// On the `heat` board, twiclip.app locks sorting to `rank`.
    var isSortLocked: Bool {
        self == .heat
    }

    /// Rank badge is displayed on all ranking boards except `all`.
    var showsRankBadge: Bool {
        self != .all
    }

    /// Available sort options aligned with twiclip.app's board rules.
    var availableSorts: [ClipSortOption] {
        switch self {
        case .heat:
            return [.rank]
        case .day1, .day7, .day30:
            return [.likes, .views, .duration, .recent]
        case .realtime, .all:
            return [.rank, .likes, .views, .duration, .recent]
        }
    }

    var defaultSort: ClipSortOption {
        switch self {
        case .heat, .realtime, .all:
            return .rank
        case .day1, .day7, .day30:
            return .likes
        }
    }

    func normalizedSort(_ current: ClipSortOption) -> ClipSortOption {
        availableSorts.contains(current) ? current : defaultSort
    }
}

// MARK: - Sort & Filters

enum ClipSortOption: String, CaseIterable, Identifiable, Codable, Sendable {
    case rank = "rank"
    case likes = "likes"
    case views = "views"
    case duration = "duration"
    case recent = "recent"

    var id: String { rawValue }

    func displayTitle(for board: ClipBoard = .all, isFavorites: Bool = false) -> String {
        switch self {
        case .rank:
            if isFavorites { return "最近收藏" }
            switch board {
            case .heat: return "热度飙升"
            case .realtime: return "最新上架"
            case .all: return "默认目录"
            default: return "综合排行"
            }
        case .likes:
            return "最多点赞"
        case .views:
            return "最多播放"
        case .duration:
            return "最长时长"
        case .recent:
            return "最近收录"
        }
    }
}

enum ClipDurationFilter: String, CaseIterable, Identifiable, Codable, Sendable {
    case any = ""
    case upTo5m = "5"
    case m5To15 = "15"
    case m15To30 = "30"
    case m30To60 = "60"
    case over60m = "over60"

    var id: String { rawValue.isEmpty ? "any" : rawValue }

    var title: String {
        switch self {
        case .any: return "不限时长"
        case .upTo5m: return "0–5 分钟"
        case .m5To15: return "5–15 分钟"
        case .m15To30: return "15–30 分钟"
        case .m30To60: return "30–60 分钟"
        case .over60m: return "1 小时+"
        }
    }

    func matches(durationSeconds: Double?) -> Bool {
        guard self != .any else { return true }
        let sec = durationSeconds ?? 0
        switch self {
        case .any:
            return true
        case .upTo5m:
            return sec > 0 && sec <= 300
        case .m5To15:
            return sec > 300 && sec <= 900
        case .m15To30:
            return sec > 900 && sec <= 1800
        case .m30To60:
            return sec > 1800 && sec <= 3600
        case .over60m:
            return sec > 3600
        }
    }
}

enum ClipLikesFilter: Int, CaseIterable, Identifiable, Codable, Sendable {
    case any = 0
    case k1 = 1000
    case k10 = 10000

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .any: return "不限点赞"
        case .k1: return "1,000+ 赞"
        case .k10: return "10,000+ 赞"
        }
    }

    func matches(likes: Int) -> Bool {
        likes >= rawValue
    }
}

// MARK: - Feed Query

struct ClipFeedQuery: Equatable, Sendable {
    var board: ClipBoard = .heat
    var searchQuery: String = ""
    var duration: ClipDurationFilter = .any
    var likes: ClipLikesFilter = .any
    var sort: ClipSortOption = .rank
    var offset: Int = 0

    var effectiveSort: ClipSortOption {
        board.normalizedSort(sort)
    }

    var hasActiveFilters: Bool {
        duration != .any || likes != .any || !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func endpointURL(baseURL: URL = TwiClipConstants.baseURL) -> URL? {
        var components = URLComponents(url: baseURL.appendingPathComponent("api/clips"), resolvingAgainstBaseURL: false)
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        components?.queryItems = [
            URLQueryItem(name: "board", value: board.rawValue),
            URLQueryItem(name: "q", value: trimmedQuery),
            URLQueryItem(name: "duration", value: duration.rawValue),
            URLQueryItem(name: "likes", value: String(likes.rawValue)),
            URLQueryItem(name: "sort", value: effectiveSort.rawValue),
            URLQueryItem(name: "offset", value: String(max(0, offset)))
        ]
        return components?.url
    }
}

// MARK: - API Models

struct ClipListResponse: Codable, Equatable, Sendable {
    let total: Int
    let items: [ClipItem]

    init(total: Int, items: [ClipItem]) {
        self.total = total
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.total = try container.decodeIfPresent(Int.self, forKey: .total) ?? 0
        self.items = try container.decodeIfPresent([ClipItem].self, forKey: .items) ?? []
    }
}

struct ClipItem: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let rank: Int?
    let likes: Int
    let sourceLikes: Int?
    let estimatedLikes: Double?
    let siteLikes: Int?
    let views: Int
    let durationSeconds: Double?
    let page: String?

    enum CodingKeys: String, CodingKey {
        case id
        case rank
        case likes
        case sourceLikes = "source_likes"
        case estimatedLikes = "estimated_likes"
        case siteLikes = "site_likes"
        case views
        case durationSeconds = "duration_seconds"
        case page
    }

    init(
        id: String,
        rank: Int? = nil,
        likes: Int = 0,
        sourceLikes: Int? = nil,
        estimatedLikes: Double? = nil,
        siteLikes: Int? = nil,
        views: Int = 0,
        durationSeconds: Double? = nil,
        page: String? = nil
    ) {
        self.id = id
        self.rank = rank
        self.likes = likes
        self.sourceLikes = sourceLikes
        self.estimatedLikes = estimatedLikes
        self.siteLikes = siteLikes
        self.views = views
        self.durationSeconds = durationSeconds
        self.page = page
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.rank = try container.decodeIfPresent(Int.self, forKey: .rank)
        self.likes = try container.decodeIfPresent(Int.self, forKey: .likes) ?? 0
        self.sourceLikes = try container.decodeIfPresent(Int.self, forKey: .sourceLikes)
        self.estimatedLikes = try container.decodeIfPresent(Double.self, forKey: .estimatedLikes)
        self.siteLikes = try container.decodeIfPresent(Int.self, forKey: .siteLikes)
        self.views = try container.decodeIfPresent(Int.self, forKey: .views) ?? 0
        self.durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
        self.page = try container.decodeIfPresent(String.self, forKey: .page)
    }

    private var encodedID: String {
        id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
    }

    var coverURL: URL {
        TwiClipConstants.baseURL.appendingPathComponent("media/cover/\(encodedID)")
    }

    var streamURL: URL {
        TwiClipConstants.baseURL.appendingPathComponent("media/video/\(encodedID)")
    }

    var downloadURL: URL {
        var components = URLComponents(
            url: TwiClipConstants.baseURL.appendingPathComponent("media/video/\(encodedID)"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "download", value: "1")]
        return components?.url ?? streamURL
    }

    var healthCheckURL: URL {
        TwiClipConstants.baseURL.appendingPathComponent("media/check/\(encodedID)")
    }

    var tweetRedirectURL: URL {
        TwiClipConstants.baseURL.appendingPathComponent("tweet/\(encodedID)")
    }

    var formattedDuration: String {
        Self.formatDuration(durationSeconds)
    }

    var formattedLikes: String {
        let prefix = estimatedLikes != nil ? "≈" : ""
        return prefix + Self.formatCompactCount(likes)
    }

    var formattedViews: String {
        Self.formatCompactCount(views)
    }

    var formattedRank: String? {
        guard let rank, rank > 0 else { return nil }
        return String(format: "%03d", rank)
    }

    static func formatDuration(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0, seconds.isFinite else { return "—" }
        let totalSeconds = Int(seconds.rounded())
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        } else {
            return String(format: "%02d:%02d", minutes, secs)
        }
    }

    static func formatCompactCount(_ count: Int) -> String {
        if count >= 10_000 {
            let wan = Double(count) / 10_000.0
            return String(format: "%.1f万", wan)
        } else if count >= 1_000 {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            return formatter.string(from: NSNumber(value: count)) ?? "\(count)"
        }
        return "\(max(0, count))"
    }
}

struct MediaHealthResponse: Codable, Equatable, Sendable {
    let status: String

    var isExpired: Bool {
        status.lowercased() == "expired"
    }
}
