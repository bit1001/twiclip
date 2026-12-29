import AVFoundation
import Foundation
import UniformTypeIdentifiers

struct PinsePlaybackResponseDTO: Decodable, Sendable {
    let url: String?
    let fallbackURL: String?

    enum CodingKeys: String, CodingKey {
        case url
        case fallbackURL = "fallback_url"
    }
}

struct PinseResolvedStream: Equatable, Sendable {
    let videoID: String
    let canonicalPageURL: URL
    let primaryURL: URL
    let fallbackURL: URL?
    let resolvedAt: Date

    var isHLS: Bool {
        primaryURL.path.lowercased().hasSuffix(".m3u8")
    }

    func isFresh(now: Date = .now, ttlSeconds: TimeInterval = 900) -> Bool {
        now.timeIntervalSince(resolvedAt) < ttlSeconds
    }
}

enum PinseParser {
    static let defaultCategories: [PektinoTag] = [
        PektinoTag(id: 1, code: "原创", name: "原创", nameEn: "Original", nameZhCn: "原创"),
        PektinoTag(id: 2, code: "反差", name: "反差", nameEn: "Contrast", nameZhCn: "反差"),
        PektinoTag(id: 3, code: "大学生", name: "大学生", nameEn: "College", nameZhCn: "大学生"),
        PektinoTag(id: 4, code: "少妇", name: "少妇", nameEn: "Mature", nameZhCn: "少妇"),
        PektinoTag(id: 5, code: "丝袜", name: "丝袜", nameEn: "Stockings", nameZhCn: "丝袜"),
        PektinoTag(id: 6, code: "健身", name: "健身", nameEn: "Fitness", nameZhCn: "健身"),
        PektinoTag(id: 7, code: "双马尾", name: "双马尾", nameEn: "Twin Tails", nameZhCn: "双马尾"),
        PektinoTag(id: 8, code: "东北", name: "东北", nameEn: "Northeast", nameZhCn: "东北"),
        PektinoTag(id: 9, code: "自拍", name: "自拍", nameEn: "Selfie", nameZhCn: "自拍"),
        PektinoTag(id: 10, code: "户外", name: "户外", nameEn: "Outdoor", nameZhCn: "户外")
    ]

    // MARK: - URL Recognition

    /// Recognizes `https://91pinse.com/v/<digits>` or `91pinse:<digits>`.
    static func extractVideoTarget(from rawInput: String, baseURL: URL = TwiClipConstants.pinseBaseURL) -> (videoID: String, canonicalPageURL: URL)? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("91pinse:") {
            let vid = String(trimmed.dropFirst("91pinse:".count))
            guard !vid.isEmpty, vid.allSatisfy(\.isNumber) else { return nil }
            return (vid, detailPageURL(for: vid, baseURL: baseURL))
        }

        let candidate = extractFirstURLString(from: trimmed) ?? trimmed
        guard let components = URLComponents(string: candidate),
              let host = components.host?.lowercased(),
              (host == "91pinse.com" || host.hasSuffix(".91pinse.com")) else {
            return nil
        }

        if let vid = firstCapture(pattern: #"^/v/([0-9]+)(?:/|$)"#, in: components.path) {
            return (vid, detailPageURL(for: vid, baseURL: baseURL))
        }
        return nil
    }

    static func detailPageURL(for videoID: String, baseURL: URL = TwiClipConstants.pinseBaseURL) -> URL {
        baseURL.appendingPathComponent("v/\(videoID)")
    }

    // MARK: - Listing Page HTML Parser

    struct ListingParseResult: Sendable {
        let items: [ClipItem]
        let hasNextPage: Bool
        let discoveredCategories: [PektinoTag]
    }

    static func parseListingHTML(
        _ html: String,
        currentPage: Int = 1,
        baseRank: Int = 0,
        showsRank: Bool = true,
        baseURL: URL = TwiClipConstants.pinseBaseURL
    ) -> ListingParseResult {
        var items: [ClipItem] = []
        var seenIDs = Set<String>()

        let cardRanges = allMatchRanges(
            pattern: #"<article\b[^>]*\bclass=["'][^"']*\bvideo-card\b[^"']*["'][^>]*>[\s\S]*?</article>"#,
            in: html
        )

        for range in cardRanges {
            let cardHTML = String(html[range])
            guard let vid = firstCapture(pattern: #"href=["']/v/([0-9]+)["']"#, in: cardHTML),
                  !seenIDs.contains(vid) else {
                continue
            }
            seenIDs.insert(vid)

            let fullPageURL = detailPageURL(for: vid, baseURL: baseURL).absoluteString

            let coverURL = firstCapture(
                pattern: #"<img[^>]+src=["'](https?://[^"']+)["'][^>]*>"#,
                in: cardHTML,
                options: [.caseInsensitive]
            ).map(XVideosParser.decodeHTMLEntities)

            let durationText = firstCapture(
                pattern: #"<span[^>]*class=["'][^"']*\bvideo-duration\b[^"']*["'][^>]*>([^<]+)</span>"#,
                in: cardHTML,
                options: [.caseInsensitive]
            )
            let durationSeconds = durationText.flatMap(XVideosParser.parseDurationString)

            let hdBadge = firstCapture(
                pattern: #"<span[^>]*class=["'][^"']*\bvideo-hd-badge\b[^"']*["'][^>]*>([^<]+)</span>"#,
                in: cardHTML,
                options: [.caseInsensitive]
            )?.trimmingCharacters(in: .whitespacesAndNewlines)

            let rawTitle = firstCapture(
                pattern: #"<a[^>]*class=["'][^"']*\bvideo-card-title\b[^"']*["'][^>]*>([\s\S]*?)</a>"#,
                in: cardHTML,
                options: [.caseInsensitive]
            ) ?? firstCapture(
                pattern: #"aria-label=["']([^"']+)["']"#,
                in: cardHTML,
                options: [.caseInsensitive]
            )
            let title = rawTitle
                .map { stripHTMLTags(XVideosParser.decodeHTMLEntities($0)).trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }

            let rawAuthor = firstCapture(
                pattern: #"<a[^>]*class=["'][^"']*\bvideo-card-author\b[^"']*["'][^>]*>([\s\S]*?)</a>"#,
                in: cardHTML,
                options: [.caseInsensitive]
            )
            let author = rawAuthor
                .map { stripHTMLTags(XVideosParser.decodeHTMLEntities($0)).trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { ($0.isEmpty || $0 == "未知") ? nil : $0 }

            var views = 0
            if let metaBlock = firstCapture(
                pattern: #"<div[^>]*class=["'][^"']*\bvideo-card-meta\b[^"']*["'][^>]*>([\s\S]*?)</div>"#,
                in: cardHTML,
                options: [.caseInsensitive]
            ) {
                let withoutAuthor = metaBlock.replacingOccurrences(
                    of: #"<a[^>]*class=["'][^"']*\bvideo-card-author\b[^"']*["'][^>]*>[\s\S]*?</a>"#,
                    with: "",
                    options: .regularExpression
                )
                if let countStr = firstCapture(
                    pattern: #"<span>\s*([0-9][0-9.,]*\s*[kKmMwW万]?)\s*</span>"#,
                    in: withoutAuthor
                ) {
                    views = parsePinseViewCount(countStr)
                }
            }

            let rankVal = showsRank ? (baseRank + items.count + 1) : nil
            let clip = ClipItem(
                id: "91pinse:\(vid)",
                source: .pinse,
                remoteNumericID: Int(vid),
                rank: rankVal,
                likes: 0,
                views: views,
                durationSeconds: durationSeconds,
                page: fullPageURL,
                directCoverURLString: coverURL,
                directVideoURLString: nil,
                directTweetURLString: fullPageURL,
                authorHandle: author,
                title: title,
                qualityBadge: (hdBadge?.isEmpty == false) ? hdBadge : nil
            )
            items.append(clip)
        }

        let nextNum = max(1, currentPage) + 1
        let hasNext = html.range(
            of: #"(?:\?|&|&amp;)page="# + String(nextNum) + #"(?:["'&#\s])"#,
            options: .regularExpression
        ) != nil

        let discovered = extractPopularKeywords(from: html)
        return ListingParseResult(
            items: items,
            hasNextPage: hasNext && !items.isEmpty,
            discoveredCategories: discovered
        )
    }

    // MARK: - HLS Playlist Segment Parser

    static func parseHLSManifestSegments(manifestText: String, manifestURL: URL) -> (variantPlaylistURL: URL?, segmentURLs: [URL]) {
        let lines = manifestText.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // Handle master playlist (#EXT-X-STREAM-INF) if present
        var bestBandwidth = -1
        var selectedVariant: URL?
        for i in 0..<lines.count where lines[i].hasPrefix("#EXT-X-STREAM-INF") {
            let bw = Int(firstCapture(pattern: #"BANDWIDTH=([0-9]+)"#, in: lines[i]) ?? "0") ?? 0
            if i + 1 < lines.count, !lines[i + 1].hasPrefix("#"),
               let resolved = URL(string: lines[i + 1], relativeTo: manifestURL)?.absoluteURL {
                if bw >= bestBandwidth {
                    bestBandwidth = bw
                    selectedVariant = resolved
                }
            }
        }
        if let selectedVariant {
            return (selectedVariant, [])
        }

        var segments: [URL] = []
        for line in lines where !line.hasPrefix("#") {
            if let segURL = URL(string: line, relativeTo: manifestURL)?.absoluteURL {
                segments.append(segURL)
            }
        }
        return (nil, segments)
    }

    private static func parsePinseViewCount(_ raw: String) -> Int {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("万") || trimmed.lowercased().hasSuffix("w") {
            let numStr = String(trimmed.dropLast())
            if let val = Double(numStr) {
                return Int((val * 10_000).rounded())
            }
        }
        return XVideosParser.parseCompactCountString(trimmed)
    }

    private static func extractPopularKeywords(from html: String) -> [PektinoTag] {
        guard let regex = try? NSRegularExpression(pattern: #"href=["']/v/search\?keyword=([^"'&#\s]+)["']"#) else {
            return []
        }
        let nsRange = NSRange(html.startIndex..<html.endIndex, in: html)
        var seen = Set<String>()
        var tags: [PektinoTag] = []
        for (idx, match) in regex.matches(in: html, range: nsRange).enumerated() {
            guard match.numberOfRanges >= 2,
                  let r = Range(match.range(at: 1), in: html) else { continue }
            let encoded = String(html[r])
            let keyword = (encoded.removingPercentEncoding ?? encoded).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyword.isEmpty, !seen.contains(keyword) else { continue }
            seen.insert(keyword)
            tags.append(PektinoTag(id: 2000 + idx, code: keyword, name: keyword, nameEn: nil, nameZhCn: keyword))
        }
        return tags
    }

    private static func stripHTMLTags(_ input: String) -> String {
        input.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
    }

    private static func extractFirstURLString(from text: String) -> String? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        for m in detector.matches(in: text, options: [], range: nsRange) {
            if let u = m.url, let s = u.scheme?.lowercased(), s == "https" || s == "http" {
                return u.absoluteString
            }
        }
        return nil
    }

    private static func firstCapture(
        pattern: String,
        in text: String,
        options: NSRegularExpression.Options = []
    ) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let m = regex.firstMatch(in: text, range: nsRange),
              m.numberOfRanges >= 2,
              let r = Range(m.range(at: 1), in: text) else {
            return nil
        }
        return String(text[r])
    }

    private static func allMatchRanges(pattern: String, in text: String) -> [Range<String.Index>] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: nsRange).compactMap { Range($0.range, in: text) }
    }
}

// MARK: - Playback API Stream Resolver

actor PinseStreamResolver {
    static let shared = PinseStreamResolver()

    private var cache: [String: PinseResolvedStream] = [:]
    private var inFlight: [String: Task<PinseResolvedStream, Error>] = [:]
    private let session: URLSession
    private let baseURL: URL

    init(baseURL: URL = TwiClipConstants.pinseBaseURL, session: URLSession? = nil) {
        self.baseURL = baseURL
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 20
            config.httpShouldSetCookies = false
            config.httpAdditionalHeaders = [
                "User-Agent": TwiClipConstants.userAgent
            ]
            self.session = URLSession(configuration: config)
        }
    }

    func resolve(for clip: ClipItem) async throws -> PinseResolvedStream {
        if let vid = clip.pinseVideoID {
            return try await resolve(videoID: vid)
        }
        if let page = clip.page, let target = PinseParser.extractVideoTarget(from: page, baseURL: baseURL) {
            return try await resolve(videoID: target.videoID)
        }
        throw TwiClipAPIError.invalidEndpoint
    }

    func resolve(rawURLOrID: String) async throws -> PinseResolvedStream {
        guard let target = PinseParser.extractVideoTarget(from: rawURLOrID, baseURL: baseURL) else {
            throw TwiClipAPIError.invalidEndpoint
        }
        return try await resolve(videoID: target.videoID)
    }

    func resolve(videoID: String) async throws -> PinseResolvedStream {
        if let cached = cache[videoID], cached.isFresh() {
            return cached
        }
        if let existing = inFlight[videoID] {
            return try await existing.value
        }

        let pageURL = PinseParser.detailPageURL(for: videoID, baseURL: baseURL)
        let apiURL = baseURL.appendingPathComponent("api/videos/\(videoID)/playback")

        let task = Task<PinseResolvedStream, Error> { [session] in
            var request = URLRequest(url: apiURL)
            request.httpMethod = "POST"
            request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            request.setValue(pageURL.absoluteString, forHTTPHeaderField: "Referer")
            request.setValue("https://91pinse.com", forHTTPHeaderField: "Origin")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.httpBody = Data()

            let (data, response) = try await XVideosStreamResolver.fetchWithSingleRetry(request: request, session: session)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                if http.statusCode == 404 {
                    throw TwiClipAPIError.videoNotFoundInTweet
                }
                throw TwiClipAPIError.httpStatus(http.statusCode)
            }

            let dto = try JSONDecoder().decode(PinsePlaybackResponseDTO.self, from: data)
            let primary = dto.url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let fallback = dto.fallbackURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            guard let primaryURL = URL(string: primary.isEmpty ? fallback : primary) else {
                throw TwiClipAPIError.videoNotFoundInTweet
            }
            let secondURL = (!primary.isEmpty && !fallback.isEmpty) ? URL(string: fallback) : nil

            return PinseResolvedStream(
                videoID: videoID,
                canonicalPageURL: pageURL,
                primaryURL: primaryURL,
                fallbackURL: secondURL,
                resolvedAt: .now
            )
        }

        inFlight[videoID] = task
        defer { inFlight[videoID] = nil }

        let resolved = try await task.value
        cache[videoID] = resolved
        return resolved
    }
}

// MARK: - AVAssetResourceLoaderDelegate for .jpg-Disguised MPEG-TS HLS Playback

final class PinseHLSResourceLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    static let shared = PinseHLSResourceLoader()

    private static let playlistScheme = "pinsehls"
    private static let segmentScheme = "pinsets"

    private let loaderQueue = DispatchQueue(label: "app.twiclip.pinse-hls-loader", qos: .userInitiated)
    private let session: URLSession

    override init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.httpShouldSetCookies = false
        config.httpAdditionalHeaders = [
            "User-Agent": TwiClipConstants.userAgent
        ]
        self.session = URLSession(configuration: config, delegate: NoRefererRedirectDelegate.shared, delegateQueue: nil)
        super.init()
    }

    func makePlayableAsset(from remoteM3U8URL: URL) -> AVURLAsset {
        guard var components = URLComponents(url: remoteM3U8URL, resolvingAgainstBaseURL: false) else {
            return AVURLAsset(url: remoteM3U8URL)
        }
        components.scheme = Self.playlistScheme
        guard let proxyURL = components.url else {
            return AVURLAsset(url: remoteM3U8URL)
        }
        let asset = AVURLAsset(url: proxyURL)
        asset.resourceLoader.setDelegate(self, queue: loaderQueue)
        return asset
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let requestURL = loadingRequest.request.url,
              let scheme = requestURL.scheme?.lowercased() else {
            return false
        }

        if scheme == Self.playlistScheme {
            handlePlaylistRequest(loadingRequest, proxyURL: requestURL)
            return true
        } else if scheme == Self.segmentScheme {
            handleSegmentRequest(loadingRequest, proxyURL: requestURL)
            return true
        }
        return false
    }

    private func handlePlaylistRequest(_ loadingRequest: AVAssetResourceLoadingRequest, proxyURL: URL) {
        guard var components = URLComponents(url: proxyURL, resolvingAgainstBaseURL: false) else {
            loadingRequest.finishLoading(with: URLError(.badURL))
            return
        }
        components.scheme = "https"
        guard let realM3U8URL = components.url else {
            loadingRequest.finishLoading(with: URLError(.badURL))
            return
        }

        Task {
            do {
                var req = URLRequest(url: realM3U8URL)
                req.setValue(nil, forHTTPHeaderField: "Referer")
                let (data, response) = try await session.data(for: req)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw URLError(.badServerResponse)
                }

                let text = String(decoding: data, as: UTF8.self)
                let rewritten = Self.rewriteManifest(text, baseURL: realM3U8URL)
                let outData = Data(rewritten.utf8)

                loaderQueue.async {
                    if let info = loadingRequest.contentInformationRequest {
                        info.contentType = UTType.m3uPlaylist.identifier
                        info.contentLength = Int64(outData.count)
                        info.isByteRangeAccessSupported = true
                    }
                    if let dataReq = loadingRequest.dataRequest {
                        let start = max(0, Int(dataReq.requestedOffset))
                        if start < outData.count {
                            let end: Int
                            if dataReq.requestsAllDataToEndOfResource || dataReq.requestedLength <= 0 {
                                end = outData.count
                            } else {
                                end = min(outData.count, start + dataReq.requestedLength)
                            }
                            dataReq.respond(with: outData.subdata(in: start..<end))
                        }
                    }
                    loadingRequest.finishLoading()
                }
            } catch {
                loaderQueue.async {
                    loadingRequest.finishLoading(with: error)
                }
            }
        }
    }

    private func handleSegmentRequest(_ loadingRequest: AVAssetResourceLoadingRequest, proxyURL: URL) {
        guard let components = URLComponents(url: proxyURL, resolvingAgainstBaseURL: false),
              let targetValue = components.queryItems?.first(where: { $0.name == "target" })?.value,
              let realSegURL = URL(string: targetValue) else {
            loadingRequest.finishLoading(with: URLError(.badURL))
            return
        }

        let requestedOffset = loadingRequest.dataRequest?.requestedOffset ?? 0
        let requestedLength = loadingRequest.dataRequest?.requestedLength ?? 0
        let toEnd = loadingRequest.dataRequest?.requestsAllDataToEndOfResource ?? true

        Task {
            do {
                var req = URLRequest(url: realSegURL)
                req.setValue(nil, forHTTPHeaderField: "Referer")
                if !toEnd && requestedLength > 0 {
                    let endByte = requestedOffset + Int64(requestedLength) - 1
                    req.setValue("bytes=\(requestedOffset)-\(endByte)", forHTTPHeaderField: "Range")
                } else if requestedOffset > 0 {
                    req.setValue("bytes=\(requestedOffset)-", forHTTPHeaderField: "Range")
                }

                let (rawData, response) = try await session.data(for: req)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw URLError(.badServerResponse)
                }

                // Strip any fake image header before MPEG-TS 0x47 sync triad if present on full-segment fetch
                let payloadData: Data
                if requestedOffset == 0 {
                    let syncOff = Self.detectMPEGTSSyncOffset(in: rawData)
                    payloadData = syncOff > 0 ? rawData.subdata(in: syncOff..<rawData.count) : rawData
                } else {
                    payloadData = rawData
                }

                var totalLength = Int64(payloadData.count)
                if let http = response as? HTTPURLResponse,
                   let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
                   let slashIdx = contentRange.lastIndex(of: "/"),
                   let parsedTotal = Int64(contentRange[contentRange.index(after: slashIdx)...].trimmingCharacters(in: .whitespaces)) {
                    totalLength = parsedTotal
                }

                loaderQueue.async {
                    if let info = loadingRequest.contentInformationRequest {
                        info.contentType = UTType.mpeg2TransportStream.identifier
                        info.contentLength = totalLength
                        info.isByteRangeAccessSupported = true
                    }
                    loadingRequest.dataRequest?.respond(with: payloadData)
                    loadingRequest.finishLoading()
                }
            } catch {
                loaderQueue.async {
                    loadingRequest.finishLoading(with: error)
                }
            }
        }
    }

    static func rewriteManifest(_ manifest: String, baseURL: URL) -> String {
        let lines = manifest.components(separatedBy: .newlines)
        var rewritten: [String] = []
        rewritten.reserveCapacity(lines.count)
        var segCounter = 0

        for i in 0..<lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                continue
            }
            if trimmed.hasPrefix("#") {
                rewritten.append(trimmed)
                continue
            }

            guard let resolved = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL else {
                rewritten.append(trimmed)
                continue
            }

            // If line is a child .m3u8 variant playlist, route via pinsehls://
            if resolved.path.lowercased().hasSuffix(".m3u8"),
               var variantComp = URLComponents(url: resolved, resolvingAgainstBaseURL: false) {
                variantComp.scheme = playlistScheme
                rewritten.append(variantComp.url?.absoluteString ?? trimmed)
            } else {
                var segComp = URLComponents()
                segComp.scheme = segmentScheme
                segComp.host = "segment.local"
                segComp.path = "/seg_\(segCounter).ts"
                segComp.queryItems = [URLQueryItem(name: "target", value: resolved.absoluteString)]
                segCounter += 1
                rewritten.append(segComp.url?.absoluteString ?? trimmed)
            }
        }
        return rewritten.joined(separator: "\n")
    }

    static func detectMPEGTSSyncOffset(in data: Data) -> Int {
        guard data.count >= 188 else { return 0 }
        if data[data.startIndex] == 0x47 {
            if data.count < 377 || (data[data.startIndex + 188] == 0x47 && data[data.startIndex + 376] == 0x47) {
                return 0
            }
        }
        let maxScan = min(512, data.count - 376)
        guard maxScan > 0 else { return 0 }
        return data.withUnsafeBytes { rawBuf -> Int in
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            for off in 0..<maxScan {
                if ptr[off] == 0x47 && ptr[off + 188] == 0x47 && ptr[off + 376] == 0x47 {
                    return off
                }
            }
            return 0
        }
    }
}
