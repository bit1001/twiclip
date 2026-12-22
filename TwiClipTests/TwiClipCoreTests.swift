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
        XCTAssertEqual(clip.tweetRedirectURL.absoluteString, "https://x.com/demo_creator/status/2126706542523347243")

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

    // MARK: - Board & Query Rules Across Sources

    func testBoardSortNormalizationMatchesWebBehavior() {
        XCTAssertTrue(ClipBoard.heat.isSortLocked(for: .twiclip))
        XCTAssertEqual(ClipBoard.heat.normalizedSort(.views, for: .twiclip), .rank)

        // 1d / 7d / 30d omit `rank` and fall back to `likes`
        XCTAssertEqual(ClipBoard.day1.normalizedSort(.rank, for: .twiclip), .likes)
        XCTAssertEqual(ClipBoard.day7.normalizedSort(.views, for: .twiclip), .views)
        XCTAssertEqual(ClipBoard.day30.defaultSort(for: .twiclip), .likes)

        // Pektino board list & locked boards
        let pektinoBoards = ClipBoard.boards(for: .pektino)
        XCTAssertTrue(pektinoBoards.contains(.treasure))
        XCTAssertTrue(pektinoBoards.contains(.random))
        XCTAssertFalse(pektinoBoards.contains(.realtime))
        XCTAssertTrue(ClipBoard.treasure.isSortLocked(for: .pektino))
        XCTAssertFalse(ClipBoard.random.showsRankBadge(for: .pektino))
    }

    func testClipFeedQueryBuildsExpectedEndpointsForBothSources() throws {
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
        let twiComp = try XCTUnwrap(URLComponents(url: twiURL, resolvingAgainstBaseURL: false))
        let twiMap = Dictionary(uniqueKeysWithValues: (twiComp.queryItems ?? []).map { ($0.name, $0.value ?? "") })

        XCTAssertEqual(twiComp.path, "/api/clips")
        XCTAssertEqual(twiMap["board"], "7d")
        XCTAssertEqual(twiMap["q"], "pektino")
        XCTAssertEqual(twiMap["duration"], "15")
        XCTAssertEqual(twiMap["likes"], "1000")
        XCTAssertEqual(twiMap["sort"], "likes")
        XCTAssertEqual(twiMap["offset"], "40")

        let pekQuery = ClipFeedQuery(
            source: .pektino,
            board: .day7,
            categoryCode: "cosplay",
            duration: .m5To15,
            sort: .views,
            page: 3
        )
        let pekURL = try XCTUnwrap(pekQuery.pektinoEndpointURL())
        let pekComp = try XCTUnwrap(URLComponents(url: pekURL, resolvingAgainstBaseURL: false))
        let pekMap = Dictionary(uniqueKeysWithValues: (pekComp.queryItems ?? []).map { ($0.name, $0.value ?? "") })

        XCTAssertEqual(pekComp.path, "/api/media")
        XCTAssertEqual(pekMap["range"], "weekly")
        XCTAssertEqual(pekMap["page"], "3")
        XCTAssertEqual(pekMap["category"], "cosplay")
        XCTAssertEqual(pekMap["sort"], "pv")
        XCTAssertEqual(pekMap["min_time"], "300")
        XCTAssertEqual(pekMap["max_time"], "900")
        XCTAssertEqual(pekMap["lang"], "en")
    }

    // MARK: - Tweet URL Validator

    func testTweetURLValidatorExtractsAndNormalizesVariousFormats() throws {
        let v1 = try TweetURLValidator.validate("https://x.com/elonmusk/status/1889900112233445566?s=46&t=abcdef")
        XCTAssertEqual(v1.statusID, "1889900112233445566")
        XCTAssertEqual(v1.clipIdentifier, "x-1889900112233445566")
        XCTAssertEqual(v1.canonicalTweetURL.absoluteString, "https://x.com/elonmusk/status/1889900112233445566")
        XCTAssertTrue(v1.saveEndpointURL.absoluteString.hasPrefix("https://twiclip.app/save?url="))

        let v2 = try TweetURLValidator.validate("分享视频 https://mobile.twitter.com/i/web/status/998877665544/video/1 快看")
        XCTAssertEqual(v2.statusID, "998877665544")
        XCTAssertEqual(v2.canonicalTweetURL.absoluteString, "https://x.com/i/web/status/998877665544")
    }

    func testTweetURLValidatorRejectsInvalidURLs() {
        XCTAssertThrowsError(try TweetURLValidator.validate("   ")) { err in
            XCTAssertEqual(err as? TweetURLValidationError, .emptyInput)
        }

        XCTAssertThrowsError(try TweetURLValidator.validate("https://youtube.com/watch?v=12345")) { err in
            XCTAssertEqual(err as? TweetURLValidationError, .unsupportedHost)
        }

        XCTAssertThrowsError(try TweetURLValidator.validate("https://x.com/someuser/likes")) { err in
            XCTAssertEqual(err as? TweetURLValidationError, .missingStatusID)
        }
    }

    // MARK: - Multi-Source Favorites Store (In-Memory SwiftData + Mock API)

    @MainActor
    func testFavoritesStoreMultiSourceFilteringAndServerSync() async throws {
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

        XCTAssertTrue(store.toggleFavorite(twiClip))
        XCTAssertTrue(store.toggleFavorite(pekClip))
        XCTAssertEqual(store.records.count, 2)

        // Source filtering
        let pektinoOnly = store.filteredClips(sourceFilter: .pektino, sort: .rank, duration: .any, likes: .any, searchQuery: "")
        XCTAssertEqual(pektinoOnly.map(\.id), ["pektino:AbCdEf123456"])
        XCTAssertEqual(pektinoOnly.first?.streamURL.absoluteString, "https://video.twimg.com/vid.mp4")

        // Author search
        let byAuthor = store.filteredClips(sourceFilter: nil, sort: .rank, duration: .any, likes: .any, searchQuery: "creator_one")
        XCTAssertEqual(byAuthor.count, 1)

        // Dual-source server refresh updates both TwiClip and Pektino favorites
        mockAPI.favoritesResponse = ClipListResponse(
            total: 1,
            items: [ClipItem(id: "clip-twi", source: .twiclip, likes: 2200, views: 350, durationSeconds: 120)]
        )
        mockAPI.pektinoFavoritesResponse = [
            ClipItem(
                id: "pektino:AbCdEf123456",
                source: .pektino,
                remoteNumericID: 9001,
                likes: 450,
                views: 5000,
                durationSeconds: 600,
                directCoverURLString: "https://pbs.twimg.com/thumb.jpg",
                directVideoURLString: "https://video.twimg.com/vid.mp4"
            )
        ]
        await store.syncMetadataFromServer()

        let allSynced = store.filteredClips(sourceFilter: nil, sort: .likes, duration: .any, likes: .any, searchQuery: "")
        XCTAssertEqual(allSynced.first?.likes, 2200)
        XCTAssertEqual(allSynced.last?.likes, 450)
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
