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

enum TweetURLValidationError: LocalizedError, Equatable {
    case emptyInput
    case invalidURL
    case unsupportedHost
    case missingStatusID

    var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "请输入或粘贴 X / Twitter 推文链接"
        case .invalidURL:
            return "未识别到有效的 HTTPS 链接"
        case .unsupportedHost:
            return "仅支持 x.com 或 twitter.com 域名的公开推文链接"
        case .missingStatusID:
            return "链接中未包含有效的推文状态 ID（形如 /status/123456...）"
        }
    }
}

enum TweetURLValidator {
    private static let allowedHosts: Set<String> = [
        "x.com",
        "www.x.com",
        "twitter.com",
        "www.twitter.com",
        "mobile.twitter.com"
    ]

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

        guard allowedHosts.contains(host) else {
            throw TweetURLValidationError.unsupportedHost
        }

        // Match /^\/(?:[^/]+\/|i\/web\/)?status\/(\d+)(?:\/.*)?$/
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
