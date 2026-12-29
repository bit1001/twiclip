import Foundation

final class NoRefererRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = NoRefererRedirectDelegate()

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
}

enum TwiClipAPIError: LocalizedError {
    case invalidEndpoint
    case networkFailure(String)
    case httpStatus(Int)
    case videoNotFoundInTweet
    case decodingFailure(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "无效的接口地址"
        case .networkFailure(let message):
            return "网络连接异常：\(message)"
        case .httpStatus(let code):
            return "服务器返回异常状态（HTTP \(code)）"
        case .videoNotFoundInTweet:
            return "未找到可播放或可下载的公开视频源"
        case .decodingFailure(let detail):
            return "响应数据解析失败：\(detail)"
        }
    }
}

protocol TwiClipAPIServiceProtocol: Sendable {
    func fetchClips(query: ClipFeedQuery) async throws -> ClipListResponse
    func fetchFavorites(
        ids: [String],
        sort: ClipSortOption,
        duration: ClipDurationFilter,
        likes: ClipLikesFilter,
        offset: Int
    ) async throws -> ClipListResponse
    func fetchPektinoTags() async throws -> [PektinoTag]
    func fetchPektinoFavorites(numericIDs: [Int]) async throws -> [ClipItem]
    func checkMediaHealth(clipID: String) async throws -> MediaHealthResponse
    func reportPektinoBroken(urlCd: String) async
    func reportPlay(clip: ClipItem) async
}

final class TwiClipAPIClient: TwiClipAPIServiceProtocol, Sendable {
    static let shared = TwiClipAPIClient()

    private let baseURL: URL
    private let pektinoBaseURL: URL
    private let xvideosBaseURL: URL
    private let pinseBaseURL: URL
    private let session: URLSession

    init(
        baseURL: URL = TwiClipConstants.baseURL,
        pektinoBaseURL: URL = TwiClipConstants.pektinoBaseURL,
        xvideosBaseURL: URL = TwiClipConstants.xvideosBaseURL,
        pinseBaseURL: URL = TwiClipConstants.pinseBaseURL,
        session: URLSession? = nil
    ) {
        self.baseURL = baseURL
        self.pektinoBaseURL = pektinoBaseURL
        self.xvideosBaseURL = xvideosBaseURL
        self.pinseBaseURL = pinseBaseURL
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 60
            config.httpShouldSetCookies = false
            config.httpAdditionalHeaders = [
                "Accept": "application/json,text/html;q=0.9,*/*;q=0.8",
                "User-Agent": TwiClipConstants.userAgent
            ]
            self.session = URLSession(configuration: config, delegate: NoRefererRedirectDelegate.shared, delegateQueue: nil)
        }
    }

    func fetchClips(query: ClipFeedQuery) async throws -> ClipListResponse {
        switch query.source {
        case .twiclip:
            guard let url = query.endpointURL(baseURL: baseURL) else {
                throw TwiClipAPIError.invalidEndpoint
            }
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue(nil, forHTTPHeaderField: "Referer")
            return try await performJSONRequest(request, decoding: ClipListResponse.self)

        case .pektino:
            return try await fetchPektinoClips(query: query)

        case .xvideos:
            return try await fetchXVideosClips(query: query)

        case .pinse:
            return try await fetchPinseClips(query: query)
        }
    }

    // MARK: - Pektino

    private func fetchPektinoClips(query: ClipFeedQuery) async throws -> ClipListResponse {
        let trimmedSearch = query.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSearch.isEmpty {
            let cleanCode = trimmedSearch.hasPrefix("pektino:")
                ? String(trimmedSearch.dropFirst("pektino:".count))
                : trimmedSearch
            let encodedCode = cleanCode.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleanCode
            var components = URLComponents(
                url: pektinoBaseURL.appendingPathComponent("api/media/\(encodedCode)"),
                resolvingAgainstBaseURL: false
            )
            components?.queryItems = [URLQueryItem(name: "relative", value: "false")]
            guard let singleURL = components?.url else {
                throw TwiClipAPIError.invalidEndpoint
            }

            var request = URLRequest(url: singleURL)
            request.httpMethod = "GET"
            request.setValue(nil, forHTTPHeaderField: "Referer")
            do {
                let dto = try await performJSONRequest(request, decoding: PektinoMediaDTO.self)
                return ClipListResponse(total: 1, items: [dto.toClipItem(rank: 1)], hasNextPage: false)
            } catch TwiClipAPIError.httpStatus(404) {
                return ClipListResponse(total: 0, items: [], hasNextPage: false)
            }
        }

        guard let url = query.pektinoEndpointURL(baseURL: pektinoBaseURL) else {
            throw TwiClipAPIError.invalidEndpoint
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(nil, forHTTPHeaderField: "Referer")

        let raw = try await performJSONRequest(request, decoding: PektinoMediaListResponse.self)
        let baseRank = max(0, (raw.currentPage - 1) * raw.perPage)
        let showsRank = query.board.showsRankBadge(for: .pektino)
        let mapped = raw.items.enumerated().map { idx, dto in
            dto.toClipItem(rank: showsRank ? (baseRank + idx + 1) : nil)
        }
        let hasMore = (query.board == .random)
            ? !mapped.isEmpty
            : (raw.currentPage < raw.lastPage && !mapped.isEmpty)
        return ClipListResponse(total: raw.total, items: mapped, hasNextPage: hasMore)
    }

    // MARK: - XVideos

    private func fetchXVideosClips(query: ClipFeedQuery) async throws -> ClipListResponse {
        let trimmedSearch = query.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        // Direct XVideos URL or `xvideos:<eid>` pasted in search box
        if !trimmedSearch.isEmpty,
           let directTarget = XVideosParser.extractVideoTarget(from: trimmedSearch, baseURL: xvideosBaseURL) {
            let resolved = try await XVideosStreamResolver.shared.resolve(
                eid: directTarget.eid,
                pageURL: directTarget.canonicalPageURL
            )
            let singleItem = ClipItem(
                id: "xvideos:\(resolved.eid)",
                source: .xvideos,
                rank: 1,
                likes: 0,
                views: 0,
                durationSeconds: resolved.durationSeconds,
                page: resolved.canonicalPageURL.absoluteString,
                directCoverURLString: resolved.thumbnailURL?.absoluteString,
                directVideoURLString: nil,
                directTweetURLString: resolved.canonicalPageURL.absoluteString,
                authorHandle: resolved.uploaderName,
                title: resolved.title
            )
            return ClipListResponse(total: 1, items: [singleItem], hasNextPage: false)
        }

        guard let url = query.xvideosEndpointURL(baseURL: xvideosBaseURL) else {
            throw TwiClipAPIError.invalidEndpoint
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue(nil, forHTTPHeaderField: "Referer")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await XVideosStreamResolver.fetchWithSingleRetry(request: request, session: session)
        } catch {
            throw TwiClipAPIError.networkFailure(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if http.statusCode == 404 {
                return ClipListResponse(total: 0, items: [], hasNextPage: false)
            }
            throw TwiClipAPIError.httpStatus(http.statusCode)
        }

        let html = String(decoding: data, as: UTF8.self)
        let showsRank = query.board.showsRankBadge(for: .xvideos) && trimmedSearch.isEmpty
        let parsed = XVideosParser.parseListingHTML(
            html,
            baseRank: max(0, query.offset),
            showsRank: showsRank,
            baseURL: xvideosBaseURL
        )

        let hasMore = (parsed.nextPagePath != nil) && !parsed.items.isEmpty
        let estimatedTotal = hasMore ? max(query.offset + parsed.items.count + 27, 1000) : (query.offset + parsed.items.count)

        return ClipListResponse(
            total: estimatedTotal,
            items: parsed.items,
            hasNextPage: hasMore,
            nextPagePath: parsed.nextPagePath,
            discoveredTags: parsed.discoveredCategories.isEmpty ? nil : parsed.discoveredCategories
        )
    }

    // MARK: - 91PinSe

    private func fetchPinseClips(query: ClipFeedQuery) async throws -> ClipListResponse {
        let trimmedSearch = query.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        // Direct 91PinSe link or `91pinse:<vid>` pasted in search box
        if !trimmedSearch.isEmpty,
           let directTarget = PinseParser.extractVideoTarget(from: trimmedSearch, baseURL: pinseBaseURL) {
            let item = ClipItem(
                id: "91pinse:\(directTarget.videoID)",
                source: .pinse,
                remoteNumericID: Int(directTarget.videoID),
                rank: 1,
                page: directTarget.canonicalPageURL.absoluteString,
                directTweetURLString: directTarget.canonicalPageURL.absoluteString,
                title: "91PinSe 视频 #\(directTarget.videoID)"
            )
            return ClipListResponse(total: 1, items: [item], hasNextPage: false)
        }

        guard let url = query.pinseEndpointURL(baseURL: pinseBaseURL) else {
            throw TwiClipAPIError.invalidEndpoint
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue(nil, forHTTPHeaderField: "Referer")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await XVideosStreamResolver.fetchWithSingleRetry(request: request, session: session)
        } catch {
            throw TwiClipAPIError.networkFailure(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if http.statusCode == 404 {
                return ClipListResponse(total: 0, items: [], hasNextPage: false)
            }
            throw TwiClipAPIError.httpStatus(http.statusCode)
        }

        let html = String(decoding: data, as: UTF8.self)
        let showsRank = query.board.showsRankBadge(for: .pinse) && trimmedSearch.isEmpty && query.categoryCode.isEmpty
        let parsed = PinseParser.parseListingHTML(
            html,
            currentPage: query.page,
            baseRank: max(0, query.offset),
            showsRank: showsRank,
            baseURL: pinseBaseURL
        )

        let filteredItems: [ClipItem]
        if query.duration == .any {
            filteredItems = parsed.items
        } else {
            filteredItems = parsed.items.filter { query.duration.matches(durationSeconds: $0.durationSeconds) }
        }

        let estimatedTotal = parsed.hasNextPage
            ? max(query.offset + parsed.items.count + 100, 1000)
            : (query.offset + filteredItems.count)

        return ClipListResponse(
            total: estimatedTotal,
            items: filteredItems,
            hasNextPage: parsed.hasNextPage,
            nextPagePath: nil,
            discoveredTags: parsed.discoveredCategories.isEmpty ? nil : parsed.discoveredCategories
        )
    }

    // MARK: - Tags & Favorites & Telemetry

    func fetchPektinoTags() async throws -> [PektinoTag] {
        let url = pektinoBaseURL.appendingPathComponent("api/tags")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(nil, forHTTPHeaderField: "Referer")
        let allTags = try await performJSONRequest(request, decoding: [PektinoTag].self)
        return allTags.filter { !$0.isLanguage && !$0.code.isEmpty }
    }

    func fetchPektinoFavorites(numericIDs: [Int]) async throws -> [ClipItem] {
        guard !numericIDs.isEmpty else { return [] }
        var components = URLComponents(
            url: pektinoBaseURL.appendingPathComponent("api/media"),
            resolvingAgainstBaseURL: false
        )
        let idsCSV = numericIDs.map(String.init).joined(separator: ",")
        components?.queryItems = [
            URLQueryItem(name: "range", value: "all"),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "per_page", value: String(max(50, numericIDs.count))),
            URLQueryItem(name: "category", value: ""),
            URLQueryItem(name: "ids", value: idsCSV),
            URLQueryItem(name: "isFilteredOnly", value: "1"),
            URLQueryItem(name: "sort", value: "favorite"),
            URLQueryItem(name: "lang", value: "en")
        ]
        guard let url = components?.url else {
            throw TwiClipAPIError.invalidEndpoint
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(nil, forHTTPHeaderField: "Referer")
        let raw = try await performJSONRequest(request, decoding: PektinoMediaListResponse.self)
        return raw.items.map { $0.toClipItem(rank: nil) }
    }

    func fetchFavorites(
        ids: [String],
        sort: ClipSortOption = .likes,
        duration: ClipDurationFilter = .any,
        likes: ClipLikesFilter = .any,
        offset: Int = 0
    ) async throws -> ClipListResponse {
        guard !ids.isEmpty else {
            return ClipListResponse(total: 0, items: [])
        }

        var components = URLComponents(
            url: baseURL.appendingPathComponent("api/favorites"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "board", value: ClipBoard.all.rawValue),
            URLQueryItem(name: "q", value: ""),
            URLQueryItem(name: "duration", value: duration.rawValue),
            URLQueryItem(name: "likes", value: String(likes.rawValue)),
            URLQueryItem(name: "sort", value: sort.rawValue),
            URLQueryItem(name: "offset", value: String(max(0, offset)))
        ]

        guard let url = components?.url else {
            throw TwiClipAPIError.invalidEndpoint
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(nil, forHTTPHeaderField: "Referer")
        request.httpBody = try JSONEncoder().encode(ids)

        return try await performJSONRequest(request, decoding: ClipListResponse.self)
    }

    func checkMediaHealth(clipID: String) async throws -> MediaHealthResponse {
        let encoded = clipID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? clipID
        let url = baseURL.appendingPathComponent("media/check/\(encoded)")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(nil, forHTTPHeaderField: "Referer")
        return try await performJSONRequest(request, decoding: MediaHealthResponse.self)
    }

    func reportPektinoBroken(urlCd: String) async {
        guard !urlCd.isEmpty else { return }
        let encoded = urlCd.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? urlCd
        let url = pektinoBaseURL.appendingPathComponent("api/media/\(encoded)/broken")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(nil, forHTTPHeaderField: "Referer")
        _ = try? await session.data(for: request)
    }

    func reportPlay(clip: ClipItem) async {
        guard clip.source == .twiclip else { return }
        let url = baseURL.appendingPathComponent("api/play")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(nil, forHTTPHeaderField: "Referer")
        let payload = ["clip": clip.id, "token": UUID().uuidString.lowercased()]
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        _ = try? await session.data(for: request)
    }

    private func performJSONRequest<T: Decodable>(_ request: URLRequest, decoding type: T.Type) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await XVideosStreamResolver.fetchWithSingleRetry(request: request, session: session)
        } catch {
            throw TwiClipAPIError.networkFailure(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw TwiClipAPIError.networkFailure("无效的 HTTP 响应")
        }

        guard (200...299).contains(http.statusCode) else {
            throw TwiClipAPIError.httpStatus(http.statusCode)
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw TwiClipAPIError.decodingFailure(error.localizedDescription)
        }
    }
}
