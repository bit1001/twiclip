import AVFoundation
import CoreMedia
import SwiftData
import VideoToolbox
import XCTest
@testable import TwiClip

final class TwiClipCoreTests: XCTestCase {

    // MARK: - TwiClip JSON Decoding & Formatting

    func testDecodeClipListResponseMatchesLiveSchema() throws {
        let sampleJSON = """
        {
          "total": 1130,
          "items": [
            {
              "id": "01a2324c-2795-7e1e-9cc4-c0fc14ea25bc",
              "rank": 1,
              "likes": 78085,
              "source_likes": 78081,
              "estimated_likes": null,
              "site_likes": 4,
              "views": 164,
              "duration_seconds": 20.586,
              "page": "https://twihub.link/posts/01a2324c-2795-7e1e-9cc4-c0fc14ea25bc"
            },
            {
              "id": "pektino-fjOa5ODvJ3DbtNGx",
              "rank": 2,
              "likes": 1520,
              "estimated_likes": 1500.0,
              "views": 237,
              "duration_seconds": 2304.0
            }
          ]
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(ClipListResponse.self, from: sampleJSON)
        XCTAssertEqual(decoded.total, 1130)
        XCTAssertEqual(decoded.items.count, 2)

        let first = decoded.items[0]
        XCTAssertEqual(first.source, .twiclip)
        XCTAssertEqual(first.formattedRank, "001")
        XCTAssertEqual(first.formattedDuration, "00:21")
        XCTAssertEqual(first.formattedLikes, "7.8万")
        XCTAssertEqual(first.downloadURL.absoluteString, "https://twiclip.app/media/video/01a2324c-2795-7e1e-9cc4-c0fc14ea25bc?download=1")
    }

    // MARK: - Pektino JSON Decoding

    func testDecodePektinoMediaResponseAndTagLocalization() throws {
        let pektinoJSON = """
        {
          "items": [
            {
              "id": 738093,
              "url_cd": "Mx-wi6e-o4g698nn",
              "url": "https://video.twimg.com/amplify_video/2126058556440858624/vid/avc1/1280x714/Mx-wi6e-o4g698nn.mp4?tag=29",
              "time": 922,
              "thumbnail": "https://pbs.twimg.com/amplify_video_thumb/2126058556440858624/img/wc5KUqpd54SyhY8N.jpg",
              "pv": "1988",
              "favorite": "39",
              "tweet_url": "https://x.com/demo_creator/status/2126706542523347243",
              "tweet_account": "demo_creator"
            }
          ],
          "currentPage": 2,
          "lastPage": 10,
          "total": 400,
          "perPage": 40
        }
        """.data(using: .utf8)!

        let parsed = try JSONDecoder().decode(PektinoMediaListResponse.self, from: pektinoJSON)
        let clip = parsed.items[0].toClipItem(rank: 41)
        XCTAssertEqual(clip.source, .pektino)
        XCTAssertEqual(clip.id, "pektino:Mx-wi6e-o4g698nn")
        XCTAssertEqual(clip.views, 1988)
        XCTAssertEqual(clip.likes, 39)
        XCTAssertEqual(clip.streamURL.host, "video.twimg.com")
    }

    // MARK: - XVideos Listing & Detail Stream Parsing

    func testXVideosListingAndDetailStreamParsers() throws {
        let sampleHTML = """
        <nav><a href="/c/Asian_Woman-32">Asian</a></nav>
        <div id="video_oluvoub3603" data-id="92575051" data-eid="oluvoub3603" class="frame-block thumb-block">
          <div class="thumb"><a href="/video.oluvoub3603/demo_slug">
            <img src="blank.gif" data-src="https://thumb-cdn77.xvideos-cdn.com/sample1/xv_26_t.jpg" />
            <span class="video-hd-mark">1080p</span>
          </a></div>
          <div class="thumb-under">
            <p class="title"><a href="/video.oluvoub3603/demo_slug" title="First Demo Clip &amp; Title">First</a></p>
            <p class="metadata"><span class="duration">15 min</span><span class="name">StudioA</span> 31.5k <span class="sprfluous">Views</span></p>
          </div>
        </div>
        <div class="pagination"><a href="/new/1" class="no-page next-page">Next</a></div>
        """

        let result = XVideosParser.parseListingHTML(sampleHTML, baseRank: 0, showsRank: true)
        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.nextPagePath, "/new/1")
        XCTAssertEqual(result.items[0].id, "xvideos:oluvoub3603")
        XCTAssertEqual(result.items[0].views, 31_500)

        let detailHTML = """
        <meta property="og:duration" content="745" />
        <script>
          html5player.setVideoTitle('Sample HD Stream');
          html5player.setVideoUrlHigh('https://mp4-cdn77.xvideos-cdn.com/vid/high.mp4?e=1');
          html5player.setVideoHLS('https://hls-cdn77.xvideos-cdn.com/vid/hls.m3u8?e=1');
        </script>
        """
        let resolved = try XVideosParser.parseVideoDetailHTML(detailHTML, eid: "oluvoub3603")
        XCTAssertEqual(resolved.preferredPlaybackURL?.host, "hls-cdn77.xvideos-cdn.com")
        XCTAssertEqual(resolved.preferredDownloadURL?.host, "mp4-cdn77.xvideos-cdn.com")
    }

    // MARK: - 91PinSe Listing, HLS .jpg Segment Rewrite & MPEG-TS -> MP4 Remuxing

    func testPinseListingParserAndHLSManifestRewriter() throws {
        let pinseHTML = """
        <div class="tags">
          <a href="/v/search?keyword=%E5%81%A5%E8%BA%AB">健身</a>
        </div>
        <div class="video-grid-4">
          <article class="video-card group/card">
            <a href="/v/478452" aria-label="Sample Pinse Clip">
              <div class="video-thumb" id="preview_478452" data-vid="1271057">
                <img src="https://cdn-image.fplayer.cc/images/1271057.webp" class="video-thumb-img">
                <span class="video-duration">0:04:55</span>
                <span class="video-hd-badge">HD</span>
              </div>
            </a>
            <div class="video-card-body">
              <a href="/v/478452" class="video-card-title">[原创] 健身日常打卡记录</a>
              <div class="video-card-meta">
                <a href="/v/author/Creator91" class="video-card-author"><span class="truncate">Creator91</span></a>
                <span>1.5万</span>
                <span>28分钟前</span>
              </div>
            </div>
          </article>
        </div>
        <div class="pagination"><a href="?page=2">2</a></div>
        """

        let parsed = PinseParser.parseListingHTML(pinseHTML, currentPage: 1, baseRank: 0, showsRank: true)
        XCTAssertEqual(parsed.items.count, 1)
        XCTAssertTrue(parsed.hasNextPage)
        XCTAssertEqual(parsed.discoveredCategories.first?.code, "健身")

        let item = parsed.items[0]
        XCTAssertEqual(item.source, .pinse)
        XCTAssertEqual(item.id, "91pinse:478452")
        XCTAssertEqual(item.pinseVideoID, "478452")
        XCTAssertTrue(item.requiresDynamicStreamResolution)
        XCTAssertEqual(item.title, "[原创] 健身日常打卡记录")
        XCTAssertEqual(item.authorHandle, "Creator91")
        XCTAssertEqual(item.views, 15_000)
        XCTAssertEqual(item.durationSeconds, 295)
        XCTAssertEqual(item.qualityBadge, "HD")
        XCTAssertEqual(item.coverURL.absoluteString, "https://cdn-image.fplayer.cc/images/1271057.webp")

        // Verify .jpg-disguised HLS segment manifest rewriting & sync offset detection
        let m3u8URL = URL(string: "https://cdnawsgoogle.456311.xyz/abc123/pl.m3u8")!
        let m3u8Text = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:8
        #EXTINF:8.000000,
        i0.jpg
        #EXTINF:7.500000,
        i1.jpg
        #EXT-X-ENDLIST
        """

        let segParsed = PinseParser.parseHLSManifestSegments(manifestText: m3u8Text, manifestURL: m3u8URL)
        XCTAssertEqual(segParsed.segmentURLs.count, 2)
        XCTAssertEqual(segParsed.segmentURLs[0].absoluteString, "https://cdnawsgoogle.456311.xyz/abc123/i0.jpg")

        let rewritten = PinseHLSResourceLoader.rewriteManifest(m3u8Text, baseURL: m3u8URL)
        XCTAssertTrue(rewritten.contains("pinsets://segment.local/seg_0.ts?target="))
        XCTAssertTrue(rewritten.contains("pinsets://segment.local/seg_1.ts?target="))

        // Fake 16-byte header before 3x 188-byte MPEG-TS packets
        var fakePrefixed = Data(repeating: 0xFF, count: 16)
        for _ in 0..<3 {
            var pkt = Data(repeating: 0x00, count: 188)
            pkt[0] = 0x47
            fakePrefixed.append(pkt)
        }
        XCTAssertEqual(PinseHLSResourceLoader.detectMPEGTSSyncOffset(in: fakePrefixed), 16)
    }

    func testMPEGTSMP4RemuxerProducesPlayableDualTrackMP4() async throws {
        let tsStream = try Self.makeSyntheticMPEGTSTestStream()
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("remux_test_\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: outURL) }

        try await MPEGTSMP4Remuxer.remuxData(tsStream, to: outURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outURL.path))

        let asset = AVURLAsset(url: outURL)
        let isPlayable = try await asset.load(.isPlayable)
        let tracks = try await asset.load(.tracks)
        let mediaTypes = Set(tracks.map(\.mediaType))

        XCTAssertTrue(isPlayable)
        XCTAssertTrue(mediaTypes.contains(.video))
        XCTAssertTrue(mediaTypes.contains(.audio))
    }

    // MARK: - Four-Source Query Routing & Universal URL Validator

    func testFourSourceQueriesAndUniversalValidator() throws {
        let pinseRank = ClipFeedQuery(source: .pinse, board: .heat, page: 2)
        XCTAssertEqual(pinseRank.pinseEndpointURL()?.absoluteString, "https://91pinse.com/rank/current-hot?page=2")

        let pinseSearch = ClipFeedQuery(source: .pinse, board: .all, searchQuery: "健身", page: 3)
        let psURL = try XCTUnwrap(pinseSearch.pinseEndpointURL())
        let psComp = try XCTUnwrap(URLComponents(url: psURL, resolvingAgainstBaseURL: false))
        let psMap = Dictionary(uniqueKeysWithValues: (psComp.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(psComp.path, "/v/search")
        XCTAssertEqual(psMap["keyword"], "健身")
        XCTAssertEqual(psMap["page"], "3")

        let validX = try TweetURLValidator.validateAnyVideoURL("https://x.com/demo/status/1889900112233")
        XCTAssertEqual(validX.clipIdentifier, "x-1889900112233")

        let validXV = try TweetURLValidator.validateAnyVideoURL("https://www.xvideos.com/video.ucuvbkfda4e/slug")
        XCTAssertEqual(validXV.clipIdentifier, "xvideos:ucuvbkfda4e")

        let validPinse = try TweetURLValidator.validateAnyVideoURL("推荐 https://91pinse.com/v/478452 看一下")
        XCTAssertEqual(validPinse.clipIdentifier, "91pinse:478452")
    }

    @MainActor
    func testFavoritesStoreFourSourceFiltering() throws {
        let schema = Schema([FavoriteClipRecord.self, DownloadedVideoRecord.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])

        let store = FavoritesStore(modelContext: container.mainContext, apiClient: MockTwiClipAPIService())
        let pinseClip = ClipItem(
            id: "91pinse:478452",
            source: .pinse,
            views: 15_000,
            durationSeconds: 295,
            page: "https://91pinse.com/v/478452",
            directCoverURLString: "https://cdn-image.fplayer.cc/images/1271057.webp",
            title: "健身日常打卡",
            qualityBadge: "HD"
        )
        XCTAssertTrue(store.toggleFavorite(pinseClip))

        let onlyPinse = store.filteredClips(sourceFilter: .pinse, sort: .rank, duration: .any, likes: .any, searchQuery: "打卡")
        XCTAssertEqual(onlyPinse.map(\.id), ["91pinse:478452"])
    }

    // MARK: - Real VideoToolbox H.264 + ADTS AAC MPEG-TS Test Fixture Builder

    private static func encodeRealH264Frames() throws -> (sps: Data, pps: Data, idrSlices: [Data]) {
        final class Box: @unchecked Sendable {
            var sps: Data?
            var pps: Data?
            var slices: [Data] = []
        }
        let box = Box()

        var session: VTCompressionSession?
        let statusCreate = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: 64,
            height: 64,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &session
        )
        guard statusCreate == noErr, let compSession = session else {
            throw NSError(domain: "TestH264", code: Int(statusCreate))
        }
        defer { VTCompressionSessionInvalidate(compSession) }

        VTSessionSetProperty(compSession, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanFalse)
        VTSessionSetProperty(compSession, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTCompressionSessionPrepareToEncodeFrames(compSession)

        for idx in 0..<2 {
            var pixelBuffer: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
            guard let pb = pixelBuffer else { continue }

            let pts = CMTime(value: Int64(idx * 3000), timescale: 90_000)
            let dur = CMTime(value: 3000, timescale: 90_000)
            let props: CFDictionary = [kVTEncodeFrameOptionKey_ForceKeyFrame as String: true] as CFDictionary

            VTCompressionSessionEncodeFrame(
                compSession,
                imageBuffer: pb,
                presentationTimeStamp: pts,
                duration: dur,
                frameProperties: props,
                infoFlagsOut: nil
            ) { status, _, sampleBuffer in
                guard status == noErr, let sb = sampleBuffer else { return }
                if box.sps == nil, let fmt = CMSampleBufferGetFormatDescription(sb) {
                    var spsPtr: UnsafePointer<UInt8>?
                    var spsLen: Int = 0
                    var ppsPtr: UnsafePointer<UInt8>?
                    var ppsLen: Int = 0
                    if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 0, parameterSetPointerOut: &spsPtr, parameterSetSizeOut: &spsLen, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr,
                       let sp = spsPtr {
                        box.sps = Data(bytes: sp, count: spsLen)
                    }
                    if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 1, parameterSetPointerOut: &ppsPtr, parameterSetSizeOut: &ppsLen, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr,
                       let pp = ppsPtr {
                        box.pps = Data(bytes: pp, count: ppsLen)
                    }
                }
                if let dataBuf = CMSampleBufferGetDataBuffer(sb) {
                    let totalLen = CMBlockBufferGetDataLength(dataBuf)
                    var avccBytes = Data(count: totalLen)
                    _ = avccBytes.withUnsafeMutableBytes { raw in
                        CMBlockBufferCopyDataBytes(dataBuf, atOffset: 0, dataLength: totalLen, destination: raw.baseAddress!)
                    }
                    // Convert length-prefixed AVCC NALUs into raw NALU slices
                    var cursor = 0
                    while cursor + 4 <= avccBytes.count {
                        let naluLen = (Int(avccBytes[cursor]) << 24)
                            | (Int(avccBytes[cursor + 1]) << 16)
                            | (Int(avccBytes[cursor + 2]) << 8)
                            | Int(avccBytes[cursor + 3])
                        cursor += 4
                        if naluLen > 0, cursor + naluLen <= avccBytes.count {
                            let nalu = avccBytes.subdata(in: cursor..<(cursor + naluLen))
                            let nType = Int(nalu[0] & 0x1F)
                            if nType == 5 || nType == 1 {
                                box.slices.append(nalu)
                            }
                            cursor += naluLen
                        } else {
                            break
                        }
                    }
                }
            }
        }
        VTCompressionSessionCompleteFrames(compSession, untilPresentationTimeStamp: .invalid)

        let validSPS = try XCTUnwrap(box.sps)
        let validPPS = try XCTUnwrap(box.pps)
        XCTAssertFalse(box.slices.isEmpty)
        return (validSPS, validPPS, box.slices)
    }

    private static func makeSyntheticMPEGTSTestStream() throws -> Data {
        func appendMultiPacketTS(pid: Int, payload: Data, cc: inout Int, into out: inout Data) {
            var cursor = 0
            var first = true
            while cursor < payload.count {
                let remaining = payload.count - cursor
                var pkt = Data(repeating: 0xFF, count: 188)
                pkt[0] = 0x47
                let pusiBit: Int = first ? 0x40 : 0x00
                pkt[1] = UInt8(pusiBit | ((pid >> 8) & 0x1F))
                pkt[2] = UInt8(pid & 0xFF)

                if remaining >= 184 {
                    pkt[3] = UInt8(0x10 | (cc & 0x0F))
                    pkt.replaceSubrange(4..<188, with: payload.subdata(in: cursor..<(cursor + 184)))
                    cursor += 184
                } else {
                    let padNeeded = 184 - remaining
                    pkt[3] = UInt8(0x30 | (cc & 0x0F))
                    pkt[4] = UInt8(padNeeded - 1)
                    if padNeeded >= 2 {
                        pkt[5] = 0x00
                    }
                    let dataStart = 4 + padNeeded
                    pkt.replaceSubrange(dataStart..<188, with: payload.subdata(in: cursor..<payload.count))
                    cursor = payload.count
                }
                cc = (cc + 1) & 0x0F
                first = false
                out.append(pkt)
            }
        }

        func encodePTS(_ pts: Int64, markerTop: UInt8 = 0x20) -> [UInt8] {
            let hi = UInt8(((pts >> 30) & 0x07) << 1)
            let mid1 = UInt8((pts >> 22) & 0xFF)
            let mid2 = UInt8(((pts >> 15) & 0x7F) << 1)
            let lo1 = UInt8((pts >> 7) & 0xFF)
            let lo2 = UInt8((pts & 0x7F) << 1)
            return [
                markerTop | hi | 0x01,
                mid1,
                mid2 | 0x01,
                lo1,
                lo2 | 0x01
            ]
        }

        let encoded = try encodeRealH264Frames()
        var stream = Data()
        var patCC = 0
        var pmtCC = 0
        var vidCC = 0
        var audCC = 0

        // 1. PAT (PID 0x0000 -> Program 1 at PMT PID 0x1000)
        let patSection = Data([
            0x00,
            0x00, 0xB0, 0x0D, 0x00, 0x01, 0xC1, 0x00, 0x00,
            0x00, 0x01, 0xF0, 0x00,
            0x2A, 0xB1, 0x04, 0xB2
        ])
        appendMultiPacketTS(pid: 0x0000, payload: patSection, cc: &patCC, into: &stream)

        // 2. PMT (PID 0x1000 -> H.264 0x1B on 0x0100, AAC 0x0F on 0x0101)
        let pmtSection = Data([
            0x00,
            0x02, 0xB0, 0x17, 0x00, 0x01, 0xC1, 0x00, 0x00,
            0xE1, 0x00, 0xF0, 0x00,
            0x1B, 0xE1, 0x00, 0xF0, 0x00,
            0x0F, 0xE1, 0x01, 0xF0, 0x00,
            0x00, 0x00, 0x00, 0x00
        ])
        appendMultiPacketTS(pid: 0x1000, payload: pmtSection, cc: &pmtCC, into: &stream)

        // 3. Real VideoToolbox H.264 Annex-B PES frames
        for (frameIdx, slice) in encoded.idrSlices.enumerated() {
            let pts: Int64 = 90_000 + Int64(frameIdx * 3000)
            var es = Data([0x00, 0x00, 0x00, 0x01, 0x09, 0xF0]) // AUD
            if frameIdx == 0 {
                es.append(contentsOf: [0x00, 0x00, 0x00, 0x01])
                es.append(encoded.sps)
                es.append(contentsOf: [0x00, 0x00, 0x00, 0x01])
                es.append(encoded.pps)
            }
            es.append(contentsOf: [0x00, 0x00, 0x00, 0x01])
            es.append(slice)

            var pes = Data([0x00, 0x00, 0x01, 0xE0, 0x00, 0x00, 0x80, 0x80, 0x05])
            pes.append(contentsOf: encodePTS(pts))
            pes.append(es)
            appendMultiPacketTS(pid: 0x0100, payload: pes, cc: &vidCC, into: &stream)
        }

        // 4. Valid 44.1kHz Stereo AAC-LC ADTS packet
        let rawSilentAAC: [UInt8] = [0x21, 0x10, 0x04, 0x60, 0x8C, 0x1C]
        var adtsFrame = Data([0xFF, 0xF1, 0x50, 0x80, 0x01, 0xBF, 0xFC])
        adtsFrame.append(contentsOf: rawSilentAAC)

        var audioPES = Data([0x00, 0x00, 0x01, 0xC0, 0x00, UInt8(8 + adtsFrame.count), 0x80, 0x80, 0x05])
        audioPES.append(contentsOf: encodePTS(90_000))
        audioPES.append(adtsFrame)
        appendMultiPacketTS(pid: 0x0101, payload: audioPES, cc: &audCC, into: &stream)

        return stream
    }
}

private final class MockTwiClipAPIService: TwiClipAPIServiceProtocol, @unchecked Sendable {
    var clipsResponse = ClipListResponse(total: 0, items: [])
    var favoritesResponse = ClipListResponse(total: 0, items: [])
    var pektinoTagsResponse: [PektinoTag] = []
    var pektinoFavoritesResponse: [ClipItem] = []
    var healthResponse = MediaHealthResponse(status: "unknown")

    func fetchClips(query: ClipFeedQuery) async throws -> ClipListResponse {
        clipsResponse
    }

    func fetchFavorites(
        ids: [String],
        sort: ClipSortOption,
        duration: ClipDurationFilter,
        likes: ClipLikesFilter,
        offset: Int
    ) async throws -> ClipListResponse {
        favoritesResponse
    }

    func fetchPektinoTags() async throws -> [PektinoTag] {
        pektinoTagsResponse
    }

    func fetchPektinoFavorites(numericIDs: [Int]) async throws -> [ClipItem] {
        pektinoFavoritesResponse
    }

    func checkMediaHealth(clipID: String) async throws -> MediaHealthResponse {
        healthResponse
    }

    func reportPektinoBroken(urlCd: String) async {}

    func reportPlay(clip: ClipItem) async {}
}
