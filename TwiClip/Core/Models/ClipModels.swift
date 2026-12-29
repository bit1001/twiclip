import Foundation

enum TwiClipConstants {
    static let baseURL = URL(string: "https://twiclip.app")!
    static let pektinoBaseURL = URL(string: "https://pektino.com")!
    static let xvideosBaseURL = URL(string: "https://www.xvideos.com")!
    static let pinseBaseURL = URL(string: "https://91pinse.com")!
    static let pageSize = 40
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
}

// MARK: - Video Site Source

enum VideoSiteSource: String, CaseIterable, Identifiable, Codable, Sendable {
    case twiclip = "twiclip"
    case pektino = "pektino"
    case xvideos = "xvideos"
    case pinse = "pinse"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .twiclip: return "TwiClip"
        case .pektino: return "Pektino"
        case .xvideos: return "XVideos"
        case .pinse: return "91PinSe"
        }
    }

    var shortTabName: String {
        switch self {
        case .twiclip: return "TwiClip"
        case .pektino: return "Pektino"
        case .xvideos: return "XVideos"
        case .pinse: return "91品色"
        }
    }

    var domainLabel: String {
        switch self {
        case .twiclip: return "twiclip.app"
        case .pektino: return "pektino.com/en"
        case .xvideos: return "xvideos.com"
        case .pinse: return "91pinse.com"
        }
    }

    var badgeIcon: String {
        switch self {
        case .twiclip: return "bolt.horizontal.circle.fill"
        case .pektino: return "globe.americas.fill"
        case .xvideos: return "play.tv.fill"
        case .pinse: return "sparkles.tv.fill"
        }
    }

    var baseURL: URL {
        switch self {
        case .twiclip: return TwiClipConstants.baseURL
        case .pektino: return TwiClipConstants.pektinoBaseURL
        case .xvideos: return TwiClipConstants.xvideosBaseURL
        case .pinse: return TwiClipConstants.pinseBaseURL
        }
    }
}

// MARK: - Category Tag (Shared across Pektino & XVideos)

struct PektinoTag: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let code: String
    let name: String
    let isLanguage: Bool
    let nameEn: String?
    let nameZhCn: String?

    enum CodingKeys: String, CodingKey {
        case id
        case code
        case name
        case isLanguage = "is_language"
        case nameEn = "name_en"
        case nameZhCn = "name_zh_cn"
    }

    init(
        id: Int,
        code: String,
        name: String,
        isLanguage: Bool = false,
        nameEn: String? = nil,
        nameZhCn: String? = nil
    ) {
        self.id = id
        self.code = code
        self.name = name
        self.isLanguage = isLanguage
        self.nameEn = nameEn
        self.nameZhCn = nameZhCn
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(Int.self, forKey: .id)
        self.code = try container.decodeIfPresent(String.self, forKey: .code) ?? ""
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.isLanguage = try container.decodeIfPresent(Bool.self, forKey: .isLanguage) ?? false
        self.nameEn = try container.decodeIfPresent(String.self, forKey: .nameEn)
        self.nameZhCn = try container.decodeIfPresent(String.self, forKey: .nameZhCn)
    }

    var displayTitle: String {
        if let zh = nameZhCn?.trimmingCharacters(in: .whitespacesAndNewlines), !zh.isEmpty {
            if let en = nameEn?.trimmingCharacters(in: .whitespacesAndNewlines), !en.isEmpty, en.lowercased() != zh.lowercased() {
                return "\(zh) · \(en)"
            }
            return zh
        }
        if let en = nameEn?.trimmingCharacters(in: .whitespacesAndNewlines), !en.isEmpty {
            return en
        }
        return name.isEmpty ? code : name
    }

    var shortTitle: String {
        if let zh = nameZhCn?.trimmingCharacters(in: .whitespacesAndNewlines), !zh.isEmpty {
            return zh
        }
        if let en = nameEn?.trimmingCharacters(in: .whitespacesAndNewlines), !en.isEmpty {
            return en
        }
        return name.isEmpty ? code : name
    }
}

// MARK: - Ranking Boards

enum ClipBoard: String, CaseIterable, Identifiable, Codable, Sendable {
    case heat = "heat"
    case day1 = "1d"
    case day7 = "7d"
    case day30 = "30d"
    case realtime = "realtime"
    case treasure = "treasure"
    case random = "random"
    case all = "all"

    var id: String { rawValue }

    static func boards(for source: VideoSiteSource) -> [ClipBoard] {
        switch source {
        case .twiclip:
            return [.heat, .day1, .day7, .day30, .realtime, .all]
        case .pektino:
            return [.heat, .day1, .day7, .day30, .treasure, .random, .all]
        case .xvideos:
            return [.heat, .treasure, .day1, .day7, .day30, .random]
        case .pinse:
            return [.heat, .realtime, .day1, .day7, .day30, .treasure, .all]
        }
    }

    var title: String {
        title(for: .twiclip)
    }

    func title(for source: VideoSiteSource) -> String {
        switch self {
        case .heat:
            switch source {
            case .twiclip: return "热门"
            case .pektino: return "趋势"
            case .xvideos: return "首页推荐"
            case .pinse: return "当前最热"
            }
        case .day1:
            return source == .pinse ? "最近精选" : "24小时"
        case .day7:
            return source == .pinse ? "本周最热" : "7天"
        case .day30:
            return source == .pinse ? "本月最热" : "30天"
        case .realtime:
            return source == .pinse ? "正在流行" : "最新"
        case .treasure:
            switch source {
            case .xvideos: return "月度最佳"
            case .pinse: return "本月收藏"
            default: return "宝藏"
            }
        case .random:
            return "随机"
        case .all:
            return source == .pinse ? "最新全部" : "全部"
        }
    }

    var iconName: String {
        switch self {
        case .heat: return "flame.fill"
        case .day1: return "clock.fill"
        case .day7: return "calendar"
        case .day30: return "calendar.badge.clock"
        case .realtime: return "bolt.fill"
        case .treasure: return "sparkles"
        case .random: return "shuffle"
        case .all: return "square.grid.2x2.fill"
        }
    }

    var pektinoRangeValue: String {
        switch self {
        case .heat: return "trending"
        case .day1: return "timely"
        case .day7: return "weekly"
        case .day30: return "monthly"
        case .treasure: return "treasure"
        case .random: return "random"
        case .realtime, .all: return "all"
        }
    }

    var xvideosDateFilterValue: String? {
        switch self {
        case .day1: return "today"
        case .day7: return "week"
        case .day30: return "month"
        default: return nil
        }
    }

    var pinseBoardPath: String {
        switch self {
        case .heat: return "rank/current-hot"
        case .realtime: return "rank/popular-now"
        case .day1: return "rank/recently-featured"
        case .day7: return "rank/weekly-hot"
        case .day30: return "rank/month-hot"
        case .treasure: return "rank/month-favorite"
        case .all, .random: return "v/"
        }
    }

    var isSortLocked: Bool {
        isSortLocked(for: .twiclip)
    }

    func isSortLocked(for source: VideoSiteSource, hasSearchQuery: Bool = false) -> Bool {
        switch source {
        case .twiclip:
            return self == .heat
        case .pektino:
            return self == .heat || self == .treasure || self == .random
        case .xvideos:
            if hasSearchQuery { return false }
            return self == .heat || self == .treasure || self == .random
        case .pinse:
            return true
        }
    }

    var showsRankBadge: Bool {
        showsRankBadge(for: .twiclip)
    }

    func showsRankBadge(for source: VideoSiteSource) -> Bool {
        switch source {
        case .twiclip:
            return self != .all
        case .pektino:
            return self != .all && self != .random
        case .xvideos:
            return self == .treasure || self == .heat
        case .pinse:
            return self != .all
        }
    }

    var availableSorts: [ClipSortOption] {
        availableSorts(for: .twiclip)
    }

    func availableSorts(for source: VideoSiteSource, hasSearchQuery: Bool = false) -> [ClipSortOption] {
        switch source {
        case .twiclip:
            switch self {
            case .heat:
                return [.rank]
            case .day1, .day7, .day30:
                return [.likes, .views, .duration, .recent]
            case .realtime, .all, .treasure, .random:
                return [.rank, .likes, .views, .duration, .recent]
            }
        case .pektino:
            if isSortLocked(for: .pektino) {
                return [.rank]
            }
            return [.likes, .views, .duration, .recent]
        case .xvideos:
            if isSortLocked(for: .xvideos, hasSearchQuery: hasSearchQuery) {
                return [.rank]
            }
            return [.rank, .views, .likes, .duration, .recent]
        case .pinse:
            return [.rank]
        }
    }

    var defaultSort: ClipSortOption {
        defaultSort(for: .twiclip)
    }

    func defaultSort(for source: VideoSiteSource, hasSearchQuery: Bool = false) -> ClipSortOption {
        switch source {
        case .twiclip:
            switch self {
            case .heat, .realtime, .all, .treasure, .random:
                return .rank
            case .day1, .day7, .day30:
                return .likes
            }
        case .pektino:
            return isSortLocked(for: .pektino) ? .rank : .likes
        case .xvideos:
            if hasSearchQuery { return .rank }
            if self == .day1 || self == .day7 || self == .day30 {
                return .views
            }
            return .rank
        case .pinse:
            return .rank
        }
    }

    func normalizedSort(_ current: ClipSortOption, for source: VideoSiteSource = .twiclip, hasSearchQuery: Bool = false) -> ClipSortOption {
        let options = availableSorts(for: source, hasSearchQuery: hasSearchQuery)
        return options.contains(current) ? current : defaultSort(for: source, hasSearchQuery: hasSearchQuery)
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

    var pektinoSortValue: String {
        switch self {
        case .rank, .likes:
            return "favorite"
        case .views:
            return "pv"
        case .duration:
            return "time"
        case .recent:
            return "created"
        }
    }

    var xvideosSortValue: String {
        switch self {
        case .rank:
            return "relevance"
        case .likes:
            return "rating"
        case .views:
            return "views"
        case .duration:
            return "length"
        case .recent:
            return "uploaddate"
        }
    }

    func displayTitle(for board: ClipBoard = .all, source: VideoSiteSource = .twiclip, isFavorites: Bool = false) -> String {
        switch self {
        case .rank:
            if isFavorites { return "最近收藏" }
            if source == .xvideos {
                switch board {
                case .heat: return "首页精选"
                case .treasure: return "月度最佳"
                case .random: return "随机推荐"
                default: return "综合相关"
                }
            }
            switch board {
            case .heat: return "热度飙升"
            case .realtime: return "最新上架"
            case .treasure: return "精选推荐"
            case .random: return "随机推荐"
            case .all: return "默认目录"
            default: return "综合排行"
            }
        case .likes:
            return (source == .xvideos && !isFavorites) ? "最高好评" : "最多点赞"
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

    var pektinoTimeBounds: (minTime: Int, maxTime: Int) {
        switch self {
        case .any: return (0, 0)
        case .upTo5m: return (0, 300)
        case .m5To15: return (300, 900)
        case .m15To30: return (900, 1800)
        case .m30To60: return (1800, 3600)
        case .over60m: return (3600, 0)
        }
    }

    var xvideosDurationValue: String? {
        switch self {
        case .any: return nil
        case .upTo5m: return "1-3min"
        case .m5To15: return "3-10min"
        case .m15To30: return "10-20min"
        case .m30To60, .over60m: return "20min_more"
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
    var source: VideoSiteSource = .twiclip
    var board: ClipBoard = .heat
    var searchQuery: String = ""
    var categoryCode: String = ""
    var duration: ClipDurationFilter = .any
    var likes: ClipLikesFilter = .any
    var sort: ClipSortOption = .rank
    var offset: Int = 0
    var page: Int = 1
    var xvideosNextPath: String? = nil

    private var hasNonEmptySearch: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var effectiveSort: ClipSortOption {
        board.normalizedSort(sort, for: source, hasSearchQuery: hasNonEmptySearch)
    }

    var hasActiveFilters: Bool {
        duration != .any
            || (source == .twiclip && likes != .any)
            || ((source == .pektino || source == .xvideos || source == .pinse) && !categoryCode.isEmpty)
            || hasNonEmptySearch
    }

    /// Builds twiclip.app `/api/clips` endpoint URL.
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

    /// Builds pektino.com `/api/media` endpoint URL.
    func pektinoEndpointURL(baseURL: URL = TwiClipConstants.pektinoBaseURL) -> URL? {
        var components = URLComponents(url: baseURL.appendingPathComponent("api/media"), resolvingAgainstBaseURL: false)
        let bounds = duration.pektinoTimeBounds
        var items: [URLQueryItem] = [
            URLQueryItem(name: "range", value: board.pektinoRangeValue),
            URLQueryItem(name: "page", value: String(max(1, page))),
            URLQueryItem(name: "per_page", value: String(TwiClipConstants.pageSize)),
            URLQueryItem(name: "category", value: categoryCode),
            URLQueryItem(name: "ids", value: ""),
            URLQueryItem(name: "isFilteredOnly", value: "0"),
            URLQueryItem(name: "sort", value: effectiveSort.pektinoSortValue)
        ]
        if bounds.minTime > 0 {
            items.append(URLQueryItem(name: "min_time", value: String(bounds.minTime)))
        }
        if bounds.maxTime > 0 {
            items.append(URLQueryItem(name: "max_time", value: String(bounds.maxTime)))
        }
        items.append(URLQueryItem(name: "lang", value: "en"))
        components?.queryItems = items
        return components?.url
    }

    /// Builds xvideos.com listing/search URL.
    func xvideosEndpointURL(baseURL: URL = TwiClipConstants.xvideosBaseURL) -> URL? {
        if let nextPath = xvideosNextPath, !nextPath.isEmpty {
            if let direct = URL(string: nextPath), direct.scheme != nil {
                return direct
            }
            let normalized = nextPath.hasPrefix("/") ? nextPath : "/" + nextPath
            return URL(string: baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + normalized)
        }

        let trimmedSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let zeroBasedPage = max(0, page - 1)

        // 1. Explicit search query OR duration filter OR time-window/random boards use `/?k=...`
        let usesSearchEngine = !trimmedSearch.isEmpty
            || duration != .any
            || board == .day1
            || board == .day7
            || board == .day30
            || board == .random

        if usesSearchEngine {
            let keyword: String
            if !trimmedSearch.isEmpty {
                keyword = trimmedSearch
            } else if !categoryCode.isEmpty {
                keyword = categoryCode.replacingOccurrences(of: #"-[0-9]+$"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: "_", with: " ")
            } else {
                keyword = "hd"
            }

            var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
            components?.path = "/"
            var qItems: [URLQueryItem] = [
                URLQueryItem(name: "k", value: keyword)
            ]

            let sortParam = (board == .random && trimmedSearch.isEmpty) ? "random" : effectiveSort.xvideosSortValue
            qItems.append(URLQueryItem(name: "sort", value: sortParam))

            if let dateFilter = board.xvideosDateFilterValue {
                qItems.append(URLQueryItem(name: "datef", value: dateFilter))
            }
            if let durFilter = duration.xvideosDurationValue {
                qItems.append(URLQueryItem(name: "durf", value: durFilter))
            }
            if zeroBasedPage > 0 {
                qItems.append(URLQueryItem(name: "p", value: String(zeroBasedPage)))
            }
            components?.queryItems = qItems
            return components?.url
        }

        // 2. Category browsing `/c/<CategorySlug>` or `/c/<CategorySlug>/<p>`
        if !categoryCode.isEmpty {
            let path = zeroBasedPage == 0 ? "c/\(categoryCode)" : "c/\(categoryCode)/\(zeroBasedPage)"
            return baseURL.appendingPathComponent(path)
        }

        // 3. Monthly Best `/best`
        if board == .treasure {
            return baseURL.appendingPathComponent("best")
        }

        // 4. Default Home `/` (page 1) -> `/new/<p>` (page 2+)
        if zeroBasedPage == 0 {
            return baseURL
        } else {
            return baseURL.appendingPathComponent("new/\(zeroBasedPage)")
        }
    }

    /// Builds 91pinse.com listing/ranking/search URL.
    func pinseEndpointURL(baseURL: URL = TwiClipConstants.pinseBaseURL) -> URL? {
        let trimmedSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyword = !trimmedSearch.isEmpty ? trimmedSearch : categoryCode.trimmingCharacters(in: .whitespacesAndNewlines)

        if !keyword.isEmpty {
            var components = URLComponents(url: baseURL.appendingPathComponent("v/search"), resolvingAgainstBaseURL: false)
            var qItems = [URLQueryItem(name: "keyword", value: keyword)]
            if page > 1 {
                qItems.append(URLQueryItem(name: "page", value: String(page)))
            }
            components?.queryItems = qItems
            return components?.url
        }

        let targetURL = baseURL.appendingPathComponent(board.pinseBoardPath)
        guard page > 1 else { return targetURL }
        var components = URLComponents(url: targetURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "page", value: String(page))]
        return components?.url
    }
}

// MARK: - API Models

struct ClipListResponse: Codable, Equatable, Sendable {
    let total: Int
    let items: [ClipItem]
    let hasNextPage: Bool?
    let nextPagePath: String?
    let discoveredTags: [PektinoTag]?

    init(
        total: Int,
        items: [ClipItem],
        hasNextPage: Bool? = nil,
        nextPagePath: String? = nil,
        discoveredTags: [PektinoTag]? = nil
    ) {
        self.total = total
        self.items = items
        self.hasNextPage = hasNextPage
        self.nextPagePath = nextPagePath
        self.discoveredTags = discoveredTags
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.total = try container.decodeIfPresent(Int.self, forKey: .total) ?? 0
        self.items = try container.decodeIfPresent([ClipItem].self, forKey: .items) ?? []
        self.hasNextPage = nil
        self.nextPagePath = nil
        self.discoveredTags = nil
    }

    private enum CodingKeys: String, CodingKey {
        case total
        case items
    }
}

struct ClipItem: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let source: VideoSiteSource
    let remoteNumericID: Int?
    let rank: Int?
    let likes: Int
    let sourceLikes: Int?
    let estimatedLikes: Double?
    let siteLikes: Int?
    let views: Int
    let durationSeconds: Double?
    let page: String?
    let directCoverURLString: String?
    let directVideoURLString: String?
    let directTweetURLString: String?
    let authorHandle: String?
    let title: String?
    let qualityBadge: String?

    enum CodingKeys: String, CodingKey {
        case id
        case source
        case remoteNumericID
        case rank
        case likes
        case sourceLikes = "source_likes"
        case estimatedLikes = "estimated_likes"
        case siteLikes = "site_likes"
        case views
        case durationSeconds = "duration_seconds"
        case page
        case directCoverURLString
        case directVideoURLString
        case directTweetURLString
        case authorHandle
        case title
        case qualityBadge
    }

    init(
        id: String,
        source: VideoSiteSource = .twiclip,
        remoteNumericID: Int? = nil,
        rank: Int? = nil,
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
        title: String? = nil,
        qualityBadge: String? = nil
    ) {
        self.id = id
        self.source = source
        self.remoteNumericID = remoteNumericID
        self.rank = rank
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
        self.title = title
        self.qualityBadge = qualityBadge
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.source = try container.decodeIfPresent(VideoSiteSource.self, forKey: .source) ?? .twiclip
        self.remoteNumericID = try container.decodeIfPresent(Int.self, forKey: .remoteNumericID)
        self.rank = try container.decodeIfPresent(Int.self, forKey: .rank)
        self.likes = try container.decodeIfPresent(Int.self, forKey: .likes) ?? 0
        self.sourceLikes = try container.decodeIfPresent(Int.self, forKey: .sourceLikes)
        self.estimatedLikes = try container.decodeIfPresent(Double.self, forKey: .estimatedLikes)
        self.siteLikes = try container.decodeIfPresent(Int.self, forKey: .siteLikes)
        self.views = try container.decodeIfPresent(Int.self, forKey: .views) ?? 0
        self.durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
        self.page = try container.decodeIfPresent(String.self, forKey: .page)
        self.directCoverURLString = try container.decodeIfPresent(String.self, forKey: .directCoverURLString)
        self.directVideoURLString = try container.decodeIfPresent(String.self, forKey: .directVideoURLString)
        self.directTweetURLString = try container.decodeIfPresent(String.self, forKey: .directTweetURLString)
        self.authorHandle = try container.decodeIfPresent(String.self, forKey: .authorHandle)
        self.title = try container.decodeIfPresent(String.self, forKey: .title)
        self.qualityBadge = try container.decodeIfPresent(String.self, forKey: .qualityBadge)
    }

    private var encodedID: String {
        id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
    }

    /// Raw url_cd when clip originates from Pektino (`pektino:<url_cd>`).
    var pektinoUrlCd: String? {
        guard source == .pektino else { return nil }
        if id.hasPrefix("pektino:") {
            return String(id.dropFirst("pektino:".count))
        }
        return id
    }

    /// Raw video EID when clip originates from XVideos (`xvideos:<eid>`).
    var xvideosEID: String? {
        guard source == .xvideos else { return nil }
        if id.hasPrefix("xvideos:") {
            return String(id.dropFirst("xvideos:".count))
        }
        return id
    }

    /// Raw numeric video ID when clip originates from 91PinSe (`91pinse:<vid>`).
    var pinseVideoID: String? {
        guard source == .pinse else { return nil }
        if id.hasPrefix("91pinse:") {
            return String(id.dropFirst("91pinse:".count))
        }
        return id
    }

    var requiresDynamicStreamResolution: Bool {
        (source == .xvideos || source == .pinse) && (directVideoURLString == nil || directVideoURLString?.isEmpty == true)
    }

    var displayShortID: String {
        if let code = pektinoUrlCd {
            return code
        }
        if let eid = xvideosEID {
            return eid
        }
        if let vid = pinseVideoID {
            return vid
        }
        return String(id.prefix(14))
    }

    var coverURL: URL {
        if let s = directCoverURLString, let direct = URL(string: s) {
            return direct
        }
        return TwiClipConstants.baseURL.appendingPathComponent("media/cover/\(encodedID)")
    }

    var streamURL: URL {
        if let s = directVideoURLString, let direct = URL(string: s) {
            return direct
        }
        return TwiClipConstants.baseURL.appendingPathComponent("media/video/\(encodedID)")
    }

    var downloadURL: URL {
        if let s = directVideoURLString, let direct = URL(string: s) {
            return direct
        }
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
        if let s = directTweetURLString, !s.isEmpty, let direct = URL(string: s) {
            return direct
        }
        if let p = page, !p.isEmpty, let pageURL = URL(string: p) {
            return pageURL
        }
        return TwiClipConstants.baseURL.appendingPathComponent("tweet/\(encodedID)")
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

// MARK: - Pektino Wire DTOs

struct PektinoMediaListResponse: Decodable, Sendable {
    let items: [PektinoMediaDTO]
    let currentPage: Int
    let lastPage: Int
    let total: Int
    let perPage: Int

    enum CodingKeys: String, CodingKey {
        case items
        case currentPage
        case lastPage
        case total
        case perPage
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.items = try container.decodeIfPresent([PektinoMediaDTO].self, forKey: .items) ?? []
        self.currentPage = try container.decodeIfPresent(Int.self, forKey: .currentPage) ?? 1
        self.lastPage = try container.decodeIfPresent(Int.self, forKey: .lastPage) ?? 1
        self.total = try container.decodeIfPresent(Int.self, forKey: .total) ?? 0
        self.perPage = try container.decodeIfPresent(Int.self, forKey: .perPage) ?? TwiClipConstants.pageSize
    }
}

struct PektinoMediaDTO: Decodable, Sendable {
    let id: Int
    let urlCd: String
    let url: String
    let time: Double?
    let thumbnail: String?
    let pv: Int
    let favorite: Int
    let tweetURL: String?
    let tweetAccount: String?

    enum CodingKeys: String, CodingKey {
        case id
        case urlCd = "url_cd"
        case url
        case time
        case thumbnail
        case pv
        case favorite
        case tweetURL = "tweet_url"
        case tweetAccount = "tweet_account"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(Int.self, forKey: .id) ?? 0
        self.urlCd = try container.decode(String.self, forKey: .urlCd)
        self.url = try container.decode(String.self, forKey: .url)
        if let doubleTime = try? container.decodeIfPresent(Double.self, forKey: .time) {
            self.time = doubleTime
        } else if let strTime = try? container.decodeIfPresent(String.self, forKey: .time) {
            self.time = Double(strTime)
        } else {
            self.time = nil
        }
        self.thumbnail = try container.decodeIfPresent(String.self, forKey: .thumbnail)
        self.pv = Self.decodeFlexibleInt(from: container, forKey: .pv)
        self.favorite = Self.decodeFlexibleInt(from: container, forKey: .favorite)
        self.tweetURL = try container.decodeIfPresent(String.self, forKey: .tweetURL)
        self.tweetAccount = try container.decodeIfPresent(String.self, forKey: .tweetAccount)
    }

    private static func decodeFlexibleInt(
        from container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> Int {
        if let intVal = try? container.decodeIfPresent(Int.self, forKey: key) {
            return intVal
        }
        if let strVal = try? container.decodeIfPresent(String.self, forKey: key),
           let parsed = Int(strVal.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return parsed
        }
        return 0
    }

    func toClipItem(rank: Int? = nil) -> ClipItem {
        let moviePage = "https://pektino.com/en/movie/\(urlCd)"
        let cleanAccount = tweetAccount?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ClipItem(
            id: "pektino:\(urlCd)",
            source: .pektino,
            remoteNumericID: id > 0 ? id : nil,
            rank: rank,
            likes: favorite,
            sourceLikes: nil,
            estimatedLikes: nil,
            siteLikes: favorite,
            views: pv,
            durationSeconds: time,
            page: moviePage,
            directCoverURLString: thumbnail,
            directVideoURLString: url,
            directTweetURLString: (tweetURL?.isEmpty == false) ? tweetURL : moviePage,
            authorHandle: (cleanAccount?.isEmpty == false) ? cleanAccount : nil
        )
    }
}
