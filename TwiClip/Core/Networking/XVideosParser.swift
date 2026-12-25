import Foundation

struct XVideosResolvedStream: Equatable, Sendable {
    let eid: String
    let canonicalPageURL: URL
    let title: String?
    let uploaderName: String?
    let durationSeconds: Double?
    let thumbnailURL: URL?
    let hlsURL: URL?
    let mp4HighURL: URL?
    let mp4LowURL: URL?
    let resolvedAt: Date

    /// Preferred URL for AVPlayer streaming (adaptive 1080p+ HLS first, progressive MP4 fallback).
    var preferredPlaybackURL: URL? {
        hlsURL ?? mp4HighURL ?? mp4LowURL
    }

    /// Preferred URL for offline file downloading & Photos export (progressive MP4 High first, Low fallback).
    var preferredDownloadURL: URL? {
        mp4HighURL ?? mp4LowURL
    }

    func isFresh(now: Date = .now, ttlSeconds: TimeInterval = 1200) -> Bool {
        now.timeIntervalSince(resolvedAt) < ttlSeconds
    }
}

enum XVideosParser {
    static let defaultCategories: [PektinoTag] = [
        PektinoTag(id: 32, code: "Asian_Woman-32", name: "Asian", nameEn: "Asian", nameZhCn: "亚洲"),
        PektinoTag(id: 65, code: "Amateur-65", name: "Amateur", nameEn: "Amateur", nameZhCn: "业余自拍"),
        PektinoTag(id: 229, code: "ASMR-229", name: "ASMR", nameEn: "ASMR", nameZhCn: "ASMR"),
        PektinoTag(id: 239, code: "AI-239", name: "AI", nameEn: "AI", nameZhCn: "AI 生成"),
        PektinoTag(id: 23, code: "Big_Tits-23", name: "Big Tits", nameEn: "Big Tits", nameZhCn: "丰满"),
        PektinoTag(id: 20, code: "Blonde-20", name: "Blonde", nameEn: "Blonde", nameZhCn: "金发"),
        PektinoTag(id: 25, code: "Brunette-25", name: "Brunette", nameEn: "Brunette", nameZhCn: "褐发"),
        PektinoTag(id: 58, code: "Cam_Porn-58", name: "Cam", nameEn: "Cam Live", nameZhCn: "直播录播"),
        PektinoTag(id: 24, code: "Big_Ass-24", name: "Big Ass", nameEn: "Big Ass", nameZhCn: "翘臀"),
        PektinoTag(id: 30, code: "Black_Woman-30", name: "Ebony", nameEn: "Ebony", nameZhCn: "黑人")
    ]

    // MARK: - URL Recognition

    /// Recognizes xvideos.com / xvideos.es video links (standard `/video.<eid>/...`, `/video<digits>/...`, `/embedframe/<eid>`, or `#quickies/a/<eid>`).
    static func extractVideoTarget(from rawInput: String, baseURL: URL = TwiClipConstants.xvideosBaseURL) -> (eid: String, canonicalPageURL: URL)? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Direct clip ID form `xvideos:<eid>` or bare alphanumeric eid
        if trimmed.hasPrefix("xvideos:") {
            let eid = String(trimmed.dropFirst("xvideos:".count))
            guard isValidEID(eid) else { return nil }
            return (eid, detailPageURL(for: eid, baseURL: baseURL))
        }

        let candidateURLString = extractFirstURLString(from: trimmed) ?? trimmed
        guard let components = URLComponents(string: candidateURLString),
              let host = components.host?.lowercased(),
              isSupportedXVideosHost(host) else {
            return nil
        }

        if let fragment = components.fragment,
           let quickieID = firstCapture(pattern: #"quickies/a/([a-z0-9]+)"#, in: fragment, options: [.caseInsensitive]) {
            let eid = quickieID.lowercased()
            return (eid, detailPageURL(for: eid, baseURL: baseURL))
        }

        let path = components.path
        if let dotID = firstCapture(pattern: #"^/video\.([a-z0-9]+)(?:/|$)"#, in: path, options: [.caseInsensitive]) {
            let eid = dotID.lowercased()
            return (eid, detailPageURL(for: eid, baseURL: baseURL))
        }

        if let numID = firstCapture(pattern: #"^/video([0-9]+)(?:/|$)"#, in: path, options: [.caseInsensitive]) {
            return (numID, detailPageURL(for: numID, baseURL: baseURL))
        }

        if let embedID = firstCapture(pattern: #"^/embedframe/([a-z0-9]+)(?:/|$)"#, in: path, options: [.caseInsensitive]) {
            let eid = embedID.lowercased()
            return (eid, detailPageURL(for: eid, baseURL: baseURL))
        }

        return nil
    }

    static func detailPageURL(for eid: String, baseURL: URL = TwiClipConstants.xvideosBaseURL) -> URL {
        let isDecimal = !eid.isEmpty && eid.allSatisfy(\.isNumber)
        let pathSegment = isDecimal ? "video\(eid)/_" : "video.\(eid)/_"
        return baseURL.appendingPathComponent(pathSegment)
    }

    private static func isSupportedXVideosHost(_ host: String) -> Bool {
        host == "xvideos.com"
            || host.hasSuffix(".xvideos.com")
            || host == "xvideos2.com"
            || host.hasSuffix(".xvideos2.com")
            || host == "xvideos.es"
            || host.hasSuffix(".xvideos.es")
    }

    private static func isValidEID(_ value: String) -> Bool {
        !value.isEmpty && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    // MARK: - Listing Page HTML Parser

    struct ListingParseResult: Sendable {
        let items: [ClipItem]
        let nextPagePath: String?
        let discoveredCategories: [PektinoTag]
    }

    static func parseListingHTML(
        _ html: String,
        baseRank: Int = 0,
        showsRank: Bool = true,
        baseURL: URL = TwiClipConstants.xvideosBaseURL
    ) -> ListingParseResult {
        var items: [ClipItem] = []
        var seenEIDs = Set<String>()

        let blockStarts = allMatchRanges(pattern: #"<div\b[^>]*\bclass=["'][^"']*\bthumb-block\b[^"']*["'][^>]*>"#, in: html)
        for (idx, matchRange) in blockStarts.enumerated() {
            let startIdx = matchRange.lowerBound
            let endIdx = (idx + 1 < blockStarts.count)
                ? blockStarts[idx + 1].lowerBound
                : html.index(startIdx, offsetBy: min(4000, html.distance(from: startIdx, to: html.endIndex)))
            let chunk = String(html[startIdx..<endIdx])

            guard let eid = extractCardEID(from: chunk)?.lowercased(),
                  !seenEIDs.contains(eid) else {
                continue
            }
            seenEIDs.insert(eid)

            let href = firstCapture(
                pattern: #"href=["'](/video(?:\.[a-z0-9]+|[0-9]+)/[^"'\s<>]*)["']"#,
                in: chunk,
                options: [.caseInsensitive]
            )
            let fullPageURL: String
            if let href, let resolved = URL(string: href, relativeTo: baseURL)?.absoluteURL {
                fullPageURL = resolved.absoluteString
            } else {
                fullPageURL = detailPageURL(for: eid, baseURL: baseURL).absoluteString
            }

            let coverURL = extractCardCoverURL(from: chunk)
            let title = extractCardTitle(from: chunk)
            let durationText = firstCapture(
                pattern: #"<span[^>]*class=["'][^"']*\bduration\b[^"']*["'][^>]*>([^<]+)</span>"#,
                in: chunk,
                options: [.caseInsensitive]
            )
            let durationSeconds = durationText.flatMap(parseDurationString)

            let views = extractCardViews(from: chunk)
            let author = extractCardAuthor(from: chunk)
            let quality = firstCapture(
                pattern: #"<span[^>]*class=["'][^"']*\bvideo-hd-mark\b[^"']*["'][^>]*>([^<]+)</span>"#,
                in: chunk,
                options: [.caseInsensitive]
            )?.trimmingCharacters(in: .whitespacesAndNewlines)

            let rankValue = showsRank ? (baseRank + items.count + 1) : nil

            let clip = ClipItem(
                id: "xvideos:\(eid)",
                source: .xvideos,
                remoteNumericID: Int(firstCapture(pattern: #"data-id=["']([0-9]+)["']"#, in: chunk) ?? ""),
                rank: rankValue,
                likes: 0,
                views: views,
                durationSeconds: durationSeconds,
                page: fullPageURL,
                directCoverURLString: coverURL,
                directVideoURLString: nil,
                directTweetURLString: fullPageURL,
                authorHandle: author,
                title: title,
                qualityBadge: (quality?.isEmpty == false) ? quality : nil
            )
            items.append(clip)
        }

        let nextPagePath = extractNextPagePath(from: html)
        let categories = extractSidebarCategories(from: html)

        return ListingParseResult(
            items: items,
            nextPagePath: nextPagePath,
            discoveredCategories: categories
        )
    }

    // MARK: - Detail Page Stream Parser

    static func parseVideoDetailHTML(
        _ html: String,
        eid: String,
        pageURL: URL? = nil
    ) throws -> XVideosResolvedStream {
        if let inlineErr = firstCapture(
            pattern: #"<h1[^>]*class=["'][^"']*inlineError[^"']*["'][^>]*>([\s\S]*?)</h1>"#,
            in: html,
            options: [.caseInsensitive]
        ) {
            let cleaned = stripHTMLTags(decodeHTMLEntities(inlineErr)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                throw TwiClipAPIError.networkFailure(cleaned)
            }
        }

        let hlsString = extractJSPlayerSetter("setVideoHLS", in: html)
        let highString = extractJSPlayerSetter("setVideoUrlHigh", in: html)
        let lowString = extractJSPlayerSetter("setVideoUrlLow", in: html)

        let hlsURL = hlsString.flatMap(URL.init(string:))
        let mp4HighURL = highString.flatMap(URL.init(string:))
        let mp4LowURL = lowString.flatMap(URL.init(string:))

        guard hlsURL != nil || mp4HighURL != nil || mp4LowURL != nil else {
            throw TwiClipAPIError.videoNotFoundInTweet
        }

        let thumbString = extractJSPlayerSetter("setThumbUrl", in: html)
            ?? extractJSPlayerSetter("setThumbUrl169", in: html)
        let thumbURL = thumbString.flatMap(URL.init(string:))

        let rawTitle = extractJSPlayerSetter("setVideoTitle", in: html)
        let title = rawTitle.map(decodeHTMLEntities)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let uploader = extractJSPlayerSetter("setUploaderName", in: html)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var durationSeconds: Double?
        if let ogDur = firstCapture(
            pattern: #"<meta[^>]+property=["']og:duration["'][^>]+content=["']([0-9]+)["']"#,
            in: html,
            options: [.caseInsensitive]
        ), let secs = Double(ogDur), secs > 0 {
            durationSeconds = secs
        } else if let spanDur = firstCapture(
            pattern: #"<span[^>]*class=["'][^"']*\bduration\b[^"']*["'][^>]*>([^<]+)</span>"#,
            in: html,
            options: [.caseInsensitive]
        ) {
            durationSeconds = parseDurationString(spanDur)
        }

        let canonical = pageURL ?? detailPageURL(for: eid)
        return XVideosResolvedStream(
            eid: eid,
            canonicalPageURL: canonical,
            title: (title?.isEmpty == false) ? title : nil,
            uploaderName: (uploader?.isEmpty == false) ? uploader : nil,
            durationSeconds: durationSeconds,
            thumbnailURL: thumbURL,
            hlsURL: hlsURL,
            mp4HighURL: mp4HighURL,
            mp4LowURL: mp4LowURL,
            resolvedAt: .now
        )
    }

    // MARK: - Field Extraction Helpers

    private static func extractCardEID(from chunk: String) -> String? {
        if let eid = firstCapture(pattern: #"data-eid=["']([a-z0-9]+)["']"#, in: chunk, options: [.caseInsensitive]) {
            return eid
        }
        if let eid = firstCapture(pattern: #"id=["']video-thumb-([a-z0-9]+)["']"#, in: chunk, options: [.caseInsensitive]) {
            return eid
        }
        if let eid = firstCapture(pattern: #"id=["']video_([a-z0-9]+)["']"#, in: chunk, options: [.caseInsensitive]) {
            return eid
        }
        if let eid = firstCapture(pattern: #"href=["']/video\.([a-z0-9]+)/"#, in: chunk, options: [.caseInsensitive]) {
            return eid
        }
        if let eid = firstCapture(pattern: #"href=["']/video([0-9]+)/"#, in: chunk, options: [.caseInsensitive]) {
            return eid
        }
        return nil
    }

    private static func extractCardCoverURL(from chunk: String) -> String? {
        if let dataSrc = firstCapture(
            pattern: #"data-src=["'](https?://[^"']+\.(?:jpg|jpeg|png|webp)(?:\?[^"']*)?)["']"#,
            in: chunk,
            options: [.caseInsensitive]
        ) {
            return decodeHTMLEntities(dataSrc)
        }
        if let srcsetJpg = firstCapture(
            pattern: #"data-srcset=["'](https?://[^"'\s]+\.(?:jpg|jpeg))["']"#,
            in: chunk,
            options: [.caseInsensitive]
        ) {
            return decodeHTMLEntities(srcsetJpg)
        }
        if let jsonThumb = firstCapture(
            pattern: #""sfwThumbUrl"\s*:\s*"([^"]+)""#,
            in: chunk,
            options: [.caseInsensitive]
        ) {
            return jsonThumb.replacingOccurrences(of: #"\/"#, with: "/")
        }
        if let plainSrc = firstCapture(
            pattern: #"<img[^>]+src=["'](https?://[^"']+\.(?:jpg|jpeg|png|webp))["']"#,
            in: chunk,
            options: [.caseInsensitive]
        ), !plainSrc.contains("blank.") {
            return decodeHTMLEntities(plainSrc)
        }
        return nil
    }

    private static func extractCardTitle(from chunk: String) -> String? {
        // Format A: <p class="title"><a href="..." title="Full Title">
        if let titleAttrA = firstCapture(
            pattern: #"<p[^>]*class=["'][^"']*\btitle\b[^"']*["'][^>]*>[\s\S]{0,300}?<a[^>]*\btitle=["']([^"']+)["']"#,
            in: chunk,
            options: [.caseInsensitive]
        ) {
            let cleaned = decodeHTMLEntities(titleAttrA).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return cleaned }
        }

        // Format B: <div class="title" title="Full Title"><a ...>Inner Text</a></div>
        if let titleAttrB = firstCapture(
            pattern: #"<div[^>]*class=["'][^"']*\btitle\b[^"']*["'][^>]*\btitle=["']([^"']+)["']"#,
            in: chunk,
            options: [.caseInsensitive]
        ) {
            let cleaned = decodeHTMLEntities(titleAttrB).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return cleaned }
        }

        if let innerAnchor = firstCapture(
            pattern: #"class=["'][^"']*\btitle\b[^"']*["'][^>]*>[\s\S]{0,200}?<a[^>]*>([\s\S]*?)</a>"#,
            in: chunk,
            options: [.caseInsensitive]
        ) {
            // Strip embedded <span class="duration">...</span> before tag removal
            let withoutDuration = innerAnchor.replacingOccurrences(
                of: #"<span[^>]*class=["'][^"']*\bduration\b[^"']*["'][^>]*>[\s\S]*?</span>"#,
                with: "",
                options: .regularExpression
            )
            let cleaned = stripHTMLTags(decodeHTMLEntities(withoutDuration))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return cleaned }
        }

        return nil
    }

    private static func extractCardViews(from chunk: String) -> Int {
        if let viewsB = firstCapture(
            pattern: #"<span[^>]*class=["'][^"']*\bviews-count\b[^"']*["'][^>]*>([^<]+)</span>"#,
            in: chunk,
            options: [.caseInsensitive]
        ) {
            return parseCompactCountString(viewsB)
        }

        if let viewsA = firstCapture(
            pattern: #"([0-9][0-9.,]*\s*[kKmMbB]?)\s*<span[^>]*>\s*Views\s*</span>"#,
            in: chunk,
            options: [.caseInsensitive]
        ) {
            return parseCompactCountString(viewsA)
        }

        return 0
    }

    private static func extractCardAuthor(from chunk: String) -> String? {
        if let nameSpan = firstCapture(
            pattern: #"<span[^>]*class=["']name["'][^>]*>([^<]+)</span>"#,
            in: chunk,
            options: [.caseInsensitive]
        ) {
            let cleaned = decodeHTMLEntities(nameSpan).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return cleaned }
        }
        if let nameAnchor = firstCapture(
            pattern: #"<a[^>]*class=["']name["'][^>]*>([^<]+)</a>"#,
            in: chunk,
            options: [.caseInsensitive]
        ) {
            let cleaned = decodeHTMLEntities(nameAnchor).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return cleaned }
        }
        return nil
    }

    private static func extractNextPagePath(from html: String) -> String? {
        if let nextHref = firstCapture(
            pattern: #"<a[^>]+href=["']([^"']+)["'][^>]+class=["'][^"']*\bnext-page\b[^"']*["']"#,
            in: html,
            options: [.caseInsensitive]
        ) ?? firstCapture(
            pattern: #"<a[^>]+class=["'][^"']*\bnext-page\b[^"']*["'][^>]+href=["']([^"']+)["']"#,
            in: html,
            options: [.caseInsensitive]
        ) {
            let decoded = decodeHTMLEntities(nextHref).trimmingCharacters(in: .whitespacesAndNewlines)
            if !decoded.isEmpty && !decoded.hasPrefix("#") {
                return decoded
            }
        }

        // Fallback for `/best` landing page where page 2 link is `/best/YYYY-MM/1`
        if let bestPage1 = firstCapture(
            pattern: #"href=["'](/best/[0-9]{4}-[0-9]{2}/1)["']"#,
            in: html,
            options: [.caseInsensitive]
        ) {
            return bestPage1
        }

        return nil
    }

    private static func extractSidebarCategories(from html: String) -> [PektinoTag] {
        guard let regex = try? NSRegularExpression(pattern: #"href=["']/c/([A-Za-z0-9_]+-([0-9]+))["']"#) else {
            return []
        }
        let nsRange = NSRange(html.startIndex..<html.endIndex, in: html)
        let matches = regex.matches(in: html, range: nsRange)
        var seen = Set<String>()
        var results: [PektinoTag] = []

        let defaultByCode = Dictionary(uniqueKeysWithValues: defaultCategories.map { ($0.code, $0) })

        for m in matches {
            guard m.numberOfRanges >= 3,
                  let codeRange = Range(m.range(at: 1), in: html),
                  let idRange = Range(m.range(at: 2), in: html) else {
                continue
            }
            let code = String(html[codeRange])
            guard !seen.contains(code) else { continue }
            seen.insert(code)

            if let curated = defaultByCode[code] {
                results.append(curated)
            } else {
                let numID = Int(html[idRange]) ?? results.count + 1000
                let rawLabel = code.replacingOccurrences(of: #"-[0-9]+$"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: "_", with: " ")
                results.append(PektinoTag(id: numID, code: code, name: rawLabel, nameEn: rawLabel, nameZhCn: nil))
            }
        }
        return results
    }

    private static func extractJSPlayerSetter(_ methodName: String, in html: String) -> String? {
        let escapedName = NSRegularExpression.escapedPattern(for: methodName)
        let pattern = #"html5player\."# + escapedName + #"\(\s*(['"])((?:\\.|(?!\1).)*)\1\s*\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsRange = NSRange(html.startIndex..<html.endIndex, in: html)
        guard let match = regex.firstMatch(in: html, range: nsRange),
              match.numberOfRanges >= 3,
              let valRange = Range(match.range(at: 2), in: html) else {
            return nil
        }
        return unescapeJavaScriptLiteral(String(html[valRange]))
    }

    // MARK: - String & Number Parsers

    static func parseDurationString(_ raw: String) -> Double? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return nil }

        // Colon format e.g. "1:05:12" or "12:34"
        if text.contains(":") {
            let parts = text.split(separator: ":").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 3 {
                return parts[0] * 3600 + parts[1] * 60 + parts[2]
            } else if parts.count == 2 {
                return parts[0] * 60 + parts[1]
            }
        }

        var totalSeconds: Double = 0
        var matchedAny = false

        if let hStr = firstCapture(pattern: #"([0-9]+(?:\.[0-9]+)?)\s*h(?:our|rs?)?\b"#, in: text),
           let h = Double(hStr) {
            totalSeconds += h * 3600
            matchedAny = true
        }
        if let mStr = firstCapture(pattern: #"([0-9]+(?:\.[0-9]+)?)\s*m(?:in(?:ute)?s?)?\b"#, in: text),
           let m = Double(mStr) {
            totalSeconds += m * 60
            matchedAny = true
        }
        if let sStr = firstCapture(pattern: #"([0-9]+(?:\.[0-9]+)?)\s*s(?:ec(?:ond)?s?)?\b"#, in: text),
           let s = Double(sStr) {
            totalSeconds += s
            matchedAny = true
        }

        return (matchedAny && totalSeconds > 0) ? totalSeconds : nil
    }

    static func parseCompactCountString(_ raw: String) -> Int {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .lowercased()
        guard !cleaned.isEmpty else { return 0 }

        let multiplier: Double
        let numberPart: String
        if cleaned.hasSuffix("b") {
            multiplier = 1_000_000_000
            numberPart = String(cleaned.dropLast())
        } else if cleaned.hasSuffix("m") {
            multiplier = 1_000_000
            numberPart = String(cleaned.dropLast())
        } else if cleaned.hasSuffix("k") {
            multiplier = 1_000
            numberPart = String(cleaned.dropLast())
        } else {
            multiplier = 1
            numberPart = cleaned
        }

        guard let value = Double(numberPart.trimmingCharacters(in: .whitespaces)) else {
            return 0
        }
        return Int((value * multiplier).rounded())
    }

    static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        var result = input
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")

        if let decRegex = try? NSRegularExpression(pattern: #"&#([0-9]{1,7});"#) {
            let matches = decRegex.matches(in: result, range: NSRange(result.startIndex..<result.endIndex, in: result)).reversed()
            for m in matches {
                if let fullR = Range(m.range(at: 0), in: result),
                   let numR = Range(m.range(at: 1), in: result),
                   let codePoint = UInt32(result[numR]),
                   let scalar = UnicodeScalar(codePoint) {
                    result.replaceSubrange(fullR, with: String(scalar))
                }
            }
        }
        return result
    }

    private static func unescapeJavaScriptLiteral(_ raw: String) -> String {
        var out = raw
            .replacingOccurrences(of: #"\/"#, with: "/")
            .replacingOccurrences(of: #"\'"#, with: "'")
            .replacingOccurrences(of: #"\""#, with: "\"")
            .replacingOccurrences(of: #"\n"#, with: " ")
            .replacingOccurrences(of: #"\r"#, with: "")

        if let uniRegex = try? NSRegularExpression(pattern: #"\\u([0-9a-fA-F]{4})"#) {
            let matches = uniRegex.matches(in: out, range: NSRange(out.startIndex..<out.endIndex, in: out)).reversed()
            for m in matches {
                if let fullR = Range(m.range(at: 0), in: out),
                   let hexR = Range(m.range(at: 1), in: out),
                   let code = UInt32(out[hexR], radix: 16),
                   let scalar = UnicodeScalar(code) {
                    out.replaceSubrange(fullR, with: String(scalar))
                }
            }
        }
        return out
    }

    private static func stripHTMLTags(_ input: String) -> String {
        input.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
    }

    private static func extractFirstURLString(from text: String) -> String? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        for match in detector.matches(in: text, options: [], range: nsRange) {
            if let url = match.url, let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" {
                return url.absoluteString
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
        guard let match = regex.firstMatch(in: text, range: nsRange),
              match.numberOfRanges >= 2,
              let captureRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[captureRange])
    }

    private static func allMatchRanges(pattern: String, in text: String) -> [Range<String.Index>] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: nsRange).compactMap { Range($0.range, in: text) }
    }
}

// MARK: - Dynamic Stream Resolver with 20-Minute TTL Cache

actor XVideosStreamResolver {
    static let shared = XVideosStreamResolver()

    private var cache: [String: XVideosResolvedStream] = [:]
    private var inFlight: [String: Task<XVideosResolvedStream, Error>] = [:]
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 20
            config.httpShouldSetCookies = false
            config.httpAdditionalHeaders = [
                "User-Agent": TwiClipConstants.userAgent,
                "Accept": "text/html,application/xhtml+xml,*/*;q=0.8"
            ]
            self.session = URLSession(configuration: config, delegate: NoRefererRedirectDelegate.shared, delegateQueue: nil)
        }
    }

    func resolve(for clip: ClipItem) async throws -> XVideosResolvedStream {
        if let eid = clip.xvideosEID {
            let preferredPage = clip.page.flatMap(URL.init(string:))
            return try await resolve(eid: eid, pageURL: preferredPage)
        }
        if let pageStr = clip.page, let target = XVideosParser.extractVideoTarget(from: pageStr) {
            return try await resolve(eid: target.eid, pageURL: target.canonicalPageURL)
        }
        throw TwiClipAPIError.invalidEndpoint
    }

    func resolve(rawURLOrID: String) async throws -> XVideosResolvedStream {
        guard let target = XVideosParser.extractVideoTarget(from: rawURLOrID) else {
            throw TwiClipAPIError.invalidEndpoint
        }
        return try await resolve(eid: target.eid, pageURL: target.canonicalPageURL)
    }

    func resolve(eid: String, pageURL: URL? = nil) async throws -> XVideosResolvedStream {
        let key = eid.lowercased()
        if let cached = cache[key], cached.isFresh() {
            return cached
        }

        if let existing = inFlight[key] {
            return try await existing.value
        }

        let targetURL = pageURL ?? XVideosParser.detailPageURL(for: key)
        let task = Task<XVideosResolvedStream, Error> { [session] in
            var request = URLRequest(url: targetURL)
            request.httpMethod = "GET"
            request.setValue(nil, forHTTPHeaderField: "Referer")

            let (data, response) = try await Self.fetchWithSingleRetry(request: request, session: session)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                if http.statusCode == 404 || http.statusCode == 410 {
                    throw TwiClipAPIError.videoNotFoundInTweet
                }
                throw TwiClipAPIError.httpStatus(http.statusCode)
            }

            let html = String(decoding: data, as: UTF8.self)
            return try XVideosParser.parseVideoDetailHTML(html, eid: key, pageURL: targetURL)
        }

        inFlight[key] = task
        defer { inFlight[key] = nil }

        let resolved = try await task.value
        cache[key] = resolved
        return resolved
    }

    static func fetchWithSingleRetry(request: URLRequest, session: URLSession) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            // Retry once on transient TLS EOF / connection drop
            try? await Task.sleep(nanoseconds: 250_000_000)
            return try await session.data(for: request)
        }
    }
}
