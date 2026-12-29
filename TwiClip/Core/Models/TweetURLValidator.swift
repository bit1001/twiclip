import Foundation

struct ValidatedTweetURL: Equatable, Sendable {
    let statusID: String
    let canonicalTweetURL: URL
    let saveEndpointURL: URL

    var clipIdentifier: String {
        "x-\(statusID)"
    }

    var suggestedFileName: String {
        "x-\(statusID).mp4"
    }
}

enum DirectVideoDownloadTarget: Equatable, Sendable {
    case xTweet(ValidatedTweetURL)
    case xvideos(eid: String, canonicalPageURL: URL)
    case pinse(videoID: String, canonicalPageURL: URL)

    var clipIdentifier: String {
        switch self {
        case .xTweet(let tweet):
            return tweet.clipIdentifier
        case .xvideos(let eid, _):
            return "xvideos:\(eid)"
        case .pinse(let vid, _):
            return "91pinse:\(vid)"
        }
    }

    var displaySummary: String {
        switch self {
        case .xTweet(let tweet):
            return "X 推文 ID: \(tweet.statusID)"
        case .xvideos(let eid, _):
            return "XVideos 视频 ID: \(eid)"
        case .pinse(let vid, _):
            return "91PinSe 视频 ID: \(vid)"
        }
    }
}

enum TweetURLValidationError: LocalizedError, Equatable {
    case emptyInput
    case invalidURL
    case unsupportedHost
    case missingStatusID

    var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "请输入或粘贴 X / XVideos / 91PinSe 视频链接"
        case .invalidURL:
            return "未识别到有效的视频网页链接"
        case .unsupportedHost:
            return "仅支持 x.com / twitter.com、xvideos.com 或 91pinse.com 视频链接"
        case .missingStatusID:
            return "链接中未包含有效的视频 ID（如 /status/123、/video.abc 或 /v/478452）"
        }
    }
}

enum TweetURLValidator {
    private static let allowedXHosts: Set<String> = [
        "x.com",
        "www.x.com",
        "twitter.com",
        "www.twitter.com",
        "mobile.twitter.com"
    ]

    /// Validates an X/Twitter post URL, XVideos video URL, or 91PinSe video URL from raw user text.
    static func validateAnyVideoURL(
        _ rawInput: String,
        twiclipBaseURL: URL = TwiClipConstants.baseURL,
        xvideosBaseURL: URL = TwiClipConstants.xvideosBaseURL,
        pinseBaseURL: URL = TwiClipConstants.pinseBaseURL
    ) throws -> DirectVideoDownloadTarget {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TweetURLValidationError.emptyInput
        }

        if let xvTarget = XVideosParser.extractVideoTarget(from: trimmed, baseURL: xvideosBaseURL) {
            return .xvideos(eid: xvTarget.eid, canonicalPageURL: xvTarget.canonicalPageURL)
        }

        if let pinseTarget = PinseParser.extractVideoTarget(from: trimmed, baseURL: pinseBaseURL) {
            return .pinse(videoID: pinseTarget.videoID, canonicalPageURL: pinseTarget.canonicalPageURL)
        }

        let tweet = try validate(trimmed, baseURL: twiclipBaseURL)
        return .xTweet(tweet)
    }

    /// Extracts and validates an X/Twitter post URL from raw user text (supports full share text containing a URL).
    static func validate(_ rawInput: String, baseURL: URL = TwiClipConstants.baseURL) throws -> ValidatedTweetURL {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TweetURLValidationError.emptyInput
        }

        let extractedURLString = extractFirstHTTPSURLString(from: trimmed) ?? trimmed
        guard let components = URLComponents(string: extractedURLString),
              let scheme = components.scheme?.lowercased(),
              scheme == "https",
              let host = components.host?.lowercased() else {
            throw TweetURLValidationError.invalidURL
        }

        guard allowedXHosts.contains(host) else {
            throw TweetURLValidationError.unsupportedHost
        }

        let pathSegments = components.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)

        guard let statusIndex = pathSegments.firstIndex(of: "status"),
              statusIndex + 1 < pathSegments.count else {
            throw TweetURLValidationError.missingStatusID
        }

        let prefixSegments = Array(pathSegments[0..<statusIndex])
        let validPrefix = prefixSegments.isEmpty
            || prefixSegments.count == 1
            || prefixSegments == ["i", "web"]

        guard validPrefix else {
            throw TweetURLValidationError.missingStatusID
        }

        let candidateStatusID = pathSegments[statusIndex + 1]
        guard !candidateStatusID.isEmpty,
              candidateStatusID.allSatisfy(\.isNumber) else {
            throw TweetURLValidationError.missingStatusID
        }

        let normalizedPath: String
        if prefixSegments.isEmpty {
            normalizedPath = "/i/web/status/\(candidateStatusID)"
        } else {
            normalizedPath = "/" + prefixSegments.joined(separator: "/") + "/status/\(candidateStatusID)"
        }

        var canonicalComponents = URLComponents()
        canonicalComponents.scheme = "https"
        canonicalComponents.host = "x.com"
        canonicalComponents.path = normalizedPath

        guard let canonicalURL = canonicalComponents.url else {
            throw TweetURLValidationError.invalidURL
        }

        var saveComponents = URLComponents(
            url: baseURL.appendingPathComponent("save"),
            resolvingAgainstBaseURL: false
        )
        saveComponents?.queryItems = [
            URLQueryItem(name: "url", value: canonicalURL.absoluteString)
        ]

        guard let saveURL = saveComponents?.url else {
            throw TweetURLValidationError.invalidURL
        }

        return ValidatedTweetURL(
            statusID: candidateStatusID,
            canonicalTweetURL: canonicalURL,
            saveEndpointURL: saveURL
        )
    }

    private static func extractFirstHTTPSURLString(from text: String) -> String? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = detector.matches(in: text, options: [], range: nsRange)
        for match in matches {
            if let url = match.url, url.scheme?.lowercased() == "https" {
                return url.absoluteString
            }
        }
        return nil
    }
}
