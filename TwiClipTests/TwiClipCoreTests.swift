import SwiftData
import XCTest
@testable import TwiClip

final class TwiClipCoreTests: XCTestCase {

    // MARK: - JSON Decoding & Formatting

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

    // MARK: - Board & Query Rules

    func testBoardSortNormalizationMatchesWebBehavior() {
        XCTAssertTrue(ClipBoard.heat.isSortLocked)
        XCTAssertEqual(ClipBoard.heat.normalizedSort(.views), .rank)

        // 1d / 7d / 30d omit `rank` and fall back to `likes`
        XCTAssertEqual(ClipBoard.day1.normalizedSort(.rank), .likes)
        XCTAssertEqual(ClipBoard.day7.normalizedSort(.views), .views)
        XCTAssertEqual(ClipBoard.day30.defaultSort, .likes)

        // `all` hides rank badge, others display it
        XCTAssertFalse(ClipBoard.all.showsRankBadge)
        XCTAssertTrue(ClipBoard.realtime.showsRankBadge)
    }

    func testClipFeedQueryBuildsExpectedEndpointURL() throws {
        let query = ClipFeedQuery(
            board: .day7,
            searchQuery: " pektino ",
            duration: .m5To15,
            likes: .k1,
            sort: .rank, // Should normalize to `likes` on 7d board
            offset: 40
        )

        let url = try XCTUnwrap(query.endpointURL())
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let map = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })

        XCTAssertEqual(components.path, "/api/clips")
        XCTAssertEqual(map["board"], "7d")
        XCTAssertEqual(map["q"], "pektino")
        XCTAssertEqual(map["duration"], "15")
        XCTAssertEqual(map["likes"], "1000")
        XCTAssertEqual(map["sort"], "likes")
        XCTAssertEqual(map["offset"], "40")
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

    // MARK: - Favorites Store (In-Memory SwiftData + Mock API)

    @MainActor
    func testFavoritesStorePersistenceFilteringAndServerSync() async throws {
        let schema = Schema([FavoriteClipRecord.self, DownloadedVideoRecord.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])

        let mockAPI = MockTwiClipAPIService()
        let store = FavoritesStore(modelContext: container.mainContext, apiClient: mockAPI)

        let shortClip = ClipItem(id: "clip-short", likes: 500, views: 80, durationSeconds: 120)
        let longClip = ClipItem(id: "clip-long", likes: 5000, views: 900, durationSeconds: 1500)

        XCTAssertTrue(store.toggleFavorite(shortClip))
        XCTAssertTrue(store.toggleFavorite(longClip))
        XCTAssertEqual(store.records.count, 2)
        XCTAssertTrue(store.isFavorite("clip-short"))

        // Filter 1,000+ likes
        let highLiked = store.filteredClips(sort: .likes, duration: .any, likes: .k1, searchQuery: "")
        XCTAssertEqual(highLiked.map(\.id), ["clip-long"])

        // Server refresh updates likes without deleting unreturned offline items
        mockAPI.favoritesResponse = ClipListResponse(
            total: 1,
            items: [ClipItem(id: "clip-short", likes: 2200, views: 350, durationSeconds: 120)]
        )
        await store.syncMetadataFromServer()

        let refreshed = store.filteredClips(sort: .likes, duration: .any, likes: .k1, searchQuery: "")
        XCTAssertEqual(refreshed.count, 2)
        XCTAssertEqual(refreshed.first?.id, "clip-long")
        XCTAssertEqual(refreshed.last?.likes, 2200)

        // Toggle off removes favorite
        XCTAssertFalse(store.toggleFavorite(shortClip))
        XCTAssertEqual(store.records.count, 1)
    }
}

private final class MockTwiClipAPIService: TwiClipAPIServiceProtocol, @unchecked Sendable {
    var clipsResponse = ClipListResponse(total: 0, items: [])
    var favoritesResponse = ClipListResponse(total: 0, items: [])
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

    func checkMediaHealth(clipID: String) async throws -> MediaHealthResponse {
        healthResponse
    }

    func reportPlay(clipID: String) async {}
}
