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
            return "未在该推文中找到可下载的公开视频"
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
    func checkMediaHealth(clipID: String) async throws -> MediaHealthResponse
    func reportPlay(clipID: String) async
}

final class TwiClipAPIClient: TwiClipAPIServiceProtocol, Sendable {
    static let shared = TwiClipAPIClient()

    private let baseURL: URL
    private let session: URLSession

    init(baseURL: URL = TwiClipConstants.baseURL, session: URLSession? = nil) {
        self.baseURL = baseURL
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 60
            config.httpShouldSetCookies = false
            config.httpAdditionalHeaders = [
                "Accept": "application/json",
                "User-Agent": TwiClipConstants.userAgent
            ]
            self.session = URLSession(configuration: config, delegate: NoRefererRedirectDelegate.shared, delegateQueue: nil)
        }
    }

    func fetchClips(query: ClipFeedQuery) async throws -> ClipListResponse {
        guard let url = query.endpointURL(baseURL: baseURL) else {
            throw TwiClipAPIError.invalidEndpoint
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(nil, forHTTPHeaderField: "Referer")
        return try await performJSONRequest(request, decoding: ClipListResponse.self)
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

    func reportPlay(clipID: String) async {
        let url = baseURL.appendingPathComponent("api/play")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(nil, forHTTPHeaderField: "Referer")
        let payload = ["clip": clipID, "token": UUID().uuidString.lowercased()]
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        _ = try? await session.data(for: request)
    }

    private func performJSONRequest<T: Decodable>(_ request: URLRequest, decoding type: T.Type) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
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
