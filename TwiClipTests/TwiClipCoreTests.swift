import SwiftData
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
        XCTAssertEqual(first.id, "01a2324c-2795-7e1e-9cc4-c0fc14ea25bc")
        XCTAssertEqual(first.formattedRank, "001")
        XCTAssertEqual(first.formattedDuration, "00:21")
        XCTAssertEqual(first.formattedLikes, "7.8万")
        XCTAssertEqual(first.streamURL.absoluteString, "https://twiclip.app/media/video/01a2324c-2795-7e1e-9cc4-c0fc14ea25bc")
        XCTAssertEqual(first.downloadURL.absoluteString, "https://twiclip.app/media/video/01a2324c-2795-7e1e-9cc4-c0fc14ea25bc?download=1")

        let second = decoded.items[1]
        XCTAssertTrue(second.formattedLikes.hasPrefix("≈"))
        XCTAssertEqual(second.formattedDuration, "38:24")
    }

    // MARK: - Pektino JSON Decoding & Direct Media URLs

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
        XCTAssertEqual(parsed.currentPage, 2)
        XCTAssertEqual(parsed.lastPage, 10)
        XCTAssertEqual(parsed.total, 400)
        XCTAssertEqual(parsed.items.count, 1)

        let clip = parsed.items[0].toClipItem(rank: 41)
        XCTAssertEqual(clip.source, .pektino)
        XCTAssertEqual(clip.id, "pektino:Mx-wi6e-o4g698nn")
        XCTAssertEqual(clip.pektinoUrlCd, "Mx-wi6e-o4g698nn")
        XCTAssertEqual(clip.remoteNumericID, 738093)
        XCTAssertEqual(clip.views, 1988)
        XCTAssertEqual(clip.likes, 39)
        XCTAssertEqual(clip.formattedDuration, "15:22")
        XCTAssertEqual(clip.authorHandle, "demo_creator")
        XCTAssertEqual(clip.streamURL.host, "video.twimg.com")
        XCTAssertEqual(clip.downloadURL.host, "video.twimg.com")
        XCTAssertEqual(clip.coverURL.host, "pbs.twimg.com")

        let tagJSON = """
        [
          {
            "id": 7,
            "code": "anime",
            "name": "アニメ",
            "is_language": false,
            "name_en": "Anime",
            "name_zh_cn": "动漫"
          }
        ]
        """.data(using: .utf8)!
        let tags = try JSONDecoder().decode([PektinoTag].self, from: tagJSON)
        XCTAssertEqual(tags.first?.shortTitle, "动漫")
        XCTAssertEqual(tags.first?.displayTitle, "动漫 · Anime")
    }

    // MARK: - XVideos Listing & Detail Stream Parsing

    func testXVideosListingParserHandlesBothHomeAndBestCardFormats() {
        let sampleHTML = """
        <nav><a href="/c/Asian_Woman-32">Asian</a><a href="/c/ASMR-229">ASMR</a></nav>
        <div class="mozaique">
          <div id="video_oluvoub3603" data-id="92575051" data-eid="oluvoub3603" class="frame-block thumb-block">
            <div class="thumb-inside"><div class="thumb">
              <a href="/video.oluvoub3603/demo_slug_one">
                <img src="https://assets-cdn77.xvideos-cdn.com/blank.gif"
                     data-src="https://thumb-cdn77.xvideos-cdn.com/sample1/xv_26_t.jpg" />
                <span class="top-right-tags"><span class="video-hd-mark">1080p</span></span>
              </a>
            </div></div>
            <div class="thumb-under">
              <p class="title"><a href="/video.oluvoub3603/demo_slug_one" title="First Demo Clip &amp; Title">First Demo <span class="duration">15 min</span></a></p>
              <p class="metadata"><span class="bg"><span class="duration">15 min</span><span><a href="/studio_a"><span class="name">StudioA</span></a><span><span> - </span> 31.5k <span class="sprfluous">Views</span></span></span></span></p>
            </div>
          </div>

          <div id="video-thumb-oucamcb781e" class="thumb-block video" data-video='{"id":"oucamcb781e","sfwThumbUrl":"https:\\/\\/thumb-cdn77.xvideos-cdn.com\\/sample2\\/xv_8_t.jpg"}'>
            <div class="thumb">
              <a class="thumb-link" href="/video.oucamcb781e/demo_slug_two">
                <img src="https://assets-cdn77.xvideos-cdn.com/blank.gif" data-src="https://thumb-cdn77.xvideos-cdn.com/sample2/xv_5_t.jpg" />
              </a>
              <div class="thumb-overlay"><span class="video-hd-mark">1440p</span></div>
            </div>
            <div class="thumb-under">
              <div class="title" title="Second Showcase Clip"><a href="/video.oucamcb781e/demo_slug_two">Second Showcase Clip</a></div>
              <div class="video-metadata">
                <a class="name" href="/creator_b">CreatorB</a>
                <span class="views-count">4.1M</span>
                <span class="duration">1 h 25 min</span>
              </div>
            </div>
          </div>
        </div>
        <div class="pagination"><ul><li><a href="/new/1" class="no-page next-page">Next</a></li></ul></div>
        """

        let result = XVideosParser.parseListingHTML(sampleHTML, baseRank: 0, showsRank: true)
        XCTAssertEqual(result.items.count, 2)
        XCTAssertEqual(result.nextPagePath, "/new/1")
        XCTAssertEqual(result.discoveredCategories.count, 2)

        let item1 = result.items[0]
        XCTAssertEqual(item1.source, .xvideos)
        XCTAssertEqual(item1.id, "xvideos:oluvoub3603")
        XCTAssertEqual(item1.xvideosEID, "oluvoub3603")
        XCTAssertTrue(item1.requiresDynamicStreamResolution)
        XCTAssertEqual(item1.title, "First Demo Clip & Title")
        XCTAssertEqual(item1.authorHandle, "StudioA")
        XCTAssertEqual(item1.qualityBadge, "1080p")
        XCTAssertEqual(item1.views, 31_500)
        XCTAssertEqual(item1.durationSeconds, 900)
        XCTAssertEqual(item1.coverURL.absoluteString, "https://thumb-cdn77.xvideos-cdn.com/sample1/xv_26_t.jpg")

        let item2 = result.items[1]
        XCTAssertEqual(item2.id, "xvideos:oucamcb781e")
        XCTAssertEqual(item2.title, "Second Showcase Clip")
        XCTAssertEqual(item2.authorHandle, "CreatorB")
        XCTAssertEqual(item2.qualityBadge, "1440p")
        XCTAssertEqual(item2.views, 4_100_000)
        XCTAssertEqual(item2.durationSeconds, 5100)
    }

    func testXVideosDetailStreamParserExtractsHLSAndMP4AndMetadata() throws {
        let detailHTML = """
        <html>
        <head><meta property="og:duration" content="745" /></head>
        <body>
        <script>
          var html5player = new HTML5Player('html5video', '92575051');
          html5player.setVideoTitle('Sample HD Stream \\'Episode 1\\' &amp; More');
          html5player.setUploaderName('DemoChannel');
          html5player.setThumbUrl('https://thumb-cdn77.xvideos-cdn.com/poster/thumb.jpg');
          html5player.setVideoUrlLow('https://mp4-cdn77.xvideos-cdn.com/vid/low.mp4?e=1&h=abc');
          html5player.setVideoUrlHigh('https://mp4-cdn77.xvideos-cdn.com/vid/high.mp4?e=1&h=def');
          html5player.setVideoHLS('https://hls-cdn77.xvideos-cdn.com/vid/hls.m3u8?e=1&h=xyz');
        </script>
        </body>
        </html>
        """

        let resolved = try XVideosParser.parseVideoDetailHTML(detailHTML, eid: "oluvoub3603")
        XCTAssertEqual(resolved.eid, "oluvoub3603")
        XCTAssertEqual(resolved.title, "Sample HD Stream 'Episode 1' & More")
        XCTAssertEqual(resolved.uploaderName, "DemoChannel")
        XCTAssertEqual(resolved.durationSeconds, 745)
        XCTAssertEqual(resolved.preferredPlaybackURL?.absoluteString, "https://hls-cdn77.xvideos-cdn.com/vid/hls.m3u8?e=1&h=xyz")
        XCTAssertEqual(resolved.preferredDownloadURL?.absoluteString, "https://mp4-cdn77.xvideos-cdn.com/vid/high.mp4?e=1&h=def")
        XCTAssertTrue(resolved.isFresh())
    }

    // MARK: - Board & Query Rules Across All 3 Sources

    func testBoardSortNormalizationMatchesWebBehavior() {
        XCTAssertTrue(ClipBoard.heat.isSortLocked(for: .twiclip))
        XCTAssertEqual(ClipBoard.heat.normalizedSort(.views, for: .twiclip), .rank)
        XCTAssertEqual(ClipBoard.day1.normalizedSort(.rank, for: .twiclip), .likes)

        let pektinoBoards = ClipBoard.boards(for: .pektino)
        XCTAssertTrue(pektinoBoards.contains(.treasure))
        XCTAssertTrue(pektinoBoards.contains(.random))

        let xvBoards = ClipBoard.boards(for: .xvideos)
        XCTAssertTrue(xvBoards.contains(.treasure))
        XCTAssertTrue(ClipBoard.heat.isSortLocked(for: .xvideos, hasSearchQuery: false))
        XCTAssertFalse(ClipBoard.heat.isSortLocked(for: .xvideos, hasSearchQuery: true))
    }

    func testClipFeedQueryBuildsExpectedEndpointsForAllThreeSources() throws {
        let twiQuery = ClipFeedQuery(
            source: .twiclip,
            board: .day7,
            searchQuery: " pektino ",
            duration: .m5To15,
            likes: .k1,
            sort: .rank,
            offset: 40
        )
        let twiURL = try XCTUnwrap(twiQuery.endpointURL())
        XCTAssertEqual(twiURL.path, "/api/clips")

        let pekQuery = ClipFeedQuery(
            source: .pektino,
            board: .day7,
            categoryCode: "cosplay",
            duration: .m5To15,
            sort: .views,
            page: 3
        )
        let pekURL = try XCTUnwrap(pekQuery.pektinoEndpointURL())
        XCTAssertEqual(pekURL.path, "/api/media")

        // XVideos routes: Home, Page 2, Best, Category, and Keyword Search
        let xvHome = ClipFeedQuery(source: .xvideos, board: .heat, page: 1)
        XCTAssertEqual(xvHome.xvideosEndpointURL()?.absoluteString, "https://www.xvideos.com")

        let xvPage2 = ClipFeedQuery(source: .xvideos, board: .heat, page: 2)
        XCTAssertEqual(xvPage2.xvideosEndpointURL()?.path, "/new/1")

        let xvCat = ClipFeedQuery(source: .xvideos, board: .heat, categoryCode: "ASMR-229", page: 2)
        XCTAssertEqual(xvCat.xvideosEndpointURL()?.path, "/c/ASMR-229/1")

        let xvSearch = ClipFeedQuery(
            source: .xvideos,
            board: .day7,
            searchQuery: "dance",
            duration: .m5To15,
            sort: .views,
            page: 3
        )
        let xvSearchURL = try XCTUnwrap(xvSearch.xvideosEndpointURL())
        let xvComp = try XCTUnwrap(URLComponents(url: xvSearchURL, resolvingAgainstBaseURL: false))
        let xvMap = Dictionary(uniqueKeysWithValues: (xvComp.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(xvMap["k"], "dance")
        XCTAssertEqual(xvMap["sort"], "views")
        XCTAssertEqual(xvMap["datef"], "week")
        XCTAssertEqual(xvMap["durf"], "3-10min")
        XCTAssertEqual(xvMap["p"], "2")
    }

    // MARK: - Universal Video URL Validator (X + XVideos)

    func testUniversalVideoURLValidatorSupportsBothXAndXVideos() throws {
        let v1 = try TweetURLValidator.validate("https://x.com/elonmusk/status/1889900112233445566?s=46&t=abcdef")
        XCTAssertEqual(v1.statusID, "1889900112233445566")

        let anyX = try TweetURLValidator.validateAnyVideoURL("分享 https://mobile.twitter.com/i/web/status/998877665544/video/1")
        XCTAssertEqual(anyX.clipIdentifier, "x-998877665544")

        let anyXV1 = try TweetURLValidator.validateAnyVideoURL("https://www.xvideos.com/video.ucuvbkfda4e/sample_slug")
        XCTAssertEqual(anyXV1.clipIdentifier, "xvideos:ucuvbkfda4e")

        let anyXV2 = try TweetURLValidator.validateAnyVideoURL("看这个 https://fr.xvideos.com/video65982001/another_title")
        XCTAssertEqual(anyXV2.clipIdentifier, "xvideos:65982001")

        XCTAssertThrowsError(try TweetURLValidator.validateAnyVideoURL("https://youtube.com/watch?v=12345")) { err in
            XCTAssertEqual(err as? TweetURLValidationError, .unsupportedHost)
        }
    }

    // MARK: - Multi-Source Favorites Store (In-Memory SwiftData + Mock API)

    @MainActor
    func testFavoritesStoreThreeSourceFilteringAndTitleSearch() async throws {
        let schema = Schema([FavoriteClipRecord.self, DownloadedVideoRecord.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])

        let mockAPI = MockTwiClipAPIService()
        let store = FavoritesStore(modelContext: container.mainContext, apiClient: mockAPI)

        let twiClip = ClipItem(id: "clip-twi", source: .twiclip, likes: 500, views: 80, durationSeconds: 120)
        let pekClip = ClipItem(
            id: "pektino:AbCdEf123456",
            source: .pektino,
            remoteNumericID: 9001,
            likes: 120,
            views: 3400,
            durationSeconds: 600,
            directCoverURLString: "https://pbs.twimg.com/thumb.jpg",
            directVideoURLString: "https://video.twimg.com/vid.mp4",
            authorHandle: "creator_one"
        )
        let xvClip = ClipItem(
            id: "xvideos:oluvoub3603",
            source: .xvideos,
            likes: 0,
            views: 45_000,
            durationSeconds: 900,
            page: "https://www.xvideos.com/video.oluvoub3603/_",
            directCoverURLString: "https://thumb-cdn77.xvideos-cdn.com/t.jpg",
            authorHandle: "StudioX",
            title: "Midnight ASMR Relaxation Session",
            qualityBadge: "1080p"
        )

        XCTAssertTrue(store.toggleFavorite(twiClip))
        XCTAssertTrue(store.toggleFavorite(pekClip))
        XCTAssertTrue(store.toggleFavorite(xvClip))
        XCTAssertEqual(store.records.count, 3)

        // Filter XVideos only
        let xvOnly = store.filteredClips(sourceFilter: .xvideos, sort: .rank, duration: .any, likes: .any, searchQuery: "")
        XCTAssertEqual(xvOnly.map(\.id), ["xvideos:oluvoub3603"])
        XCTAssertEqual(xvOnly.first?.title, "Midnight ASMR Relaxation Session")
        XCTAssertEqual(xvOnly.first?.qualityBadge, "1080p")

        // Search by video title across all sources
        let byTitle = store.filteredClips(sourceFilter: nil, sort: .rank, duration: .any, likes: .any, searchQuery: "asmr relaxation")
        XCTAssertEqual(byTitle.map(\.id), ["xvideos:oluvoub3603"])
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
