import Foundation
import Observation

@MainActor
@Observable
final class DiscoverViewModel {
    private let apiClient: TwiClipAPIServiceProtocol

    var selectedBoard: ClipBoard = .heat
    var selectedSort: ClipSortOption = .rank
    var selectedDuration: ClipDurationFilter = .any
    var selectedLikes: ClipLikesFilter = .any
    var searchText: String = ""

    private(set) var items: [ClipItem] = []
    private(set) var totalCount: Int = 0
    private(set) var isLoadingInitial = false
    private(set) var isLoadingMore = false
    private(set) var errorMessage: String?

    private var omittedClipIDs: Set<String> = []
    @ObservationIgnored private var healthCheckingIDs: Set<String> = []
    @ObservationIgnored private var nextOffset: Int = 0
    @ObservationIgnored private var hasMorePages = true
    @ObservationIgnored private var currentFetchTask: Task<Void, Never>?

    init(apiClient: TwiClipAPIServiceProtocol = TwiClipAPIClient.shared) {
        self.apiClient = apiClient
    }

    var visibleItems: [ClipItem] {
        items.filter { !omittedClipIDs.contains($0.id) }
    }

    var hasActiveFilters: Bool {
        selectedDuration != .any || selectedLikes != .any || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func selectBoard(_ board: ClipBoard) {
        guard selectedBoard != board else { return }
        selectedBoard = board
        selectedSort = board.normalizedSort(selectedSort)
        reloadFeed()
    }

    func updateSort(_ sort: ClipSortOption) {
        let normalized = selectedBoard.normalizedSort(sort)
        guard selectedSort != normalized else { return }
        selectedSort = normalized
        reloadFeed()
    }

    func updateDuration(_ duration: ClipDurationFilter) {
        guard selectedDuration != duration else { return }
        selectedDuration = duration
        reloadFeed()
    }

    func updateLikes(_ likes: ClipLikesFilter) {
        guard selectedLikes != likes else { return }
        selectedLikes = likes
        reloadFeed()
    }

    func applySearch() {
        reloadFeed()
    }

    func resetFilters() {
        selectedDuration = .any
        selectedLikes = .any
        searchText = ""
        selectedSort = selectedBoard.defaultSort
        reloadFeed()
    }

    func reloadFeed() {
        currentFetchTask?.cancel()
        currentFetchTask = Task {
            await loadFirstPage()
        }
    }

    func loadFirstPage() async {
        isLoadingInitial = true
        errorMessage = nil
        nextOffset = 0
        hasMorePages = true

        let query = ClipFeedQuery(
            board: selectedBoard,
            searchQuery: searchText,
            duration: selectedDuration,
            likes: selectedLikes,
            sort: selectedBoard.normalizedSort(selectedSort),
            offset: 0
        )

        do {
            let response = try await apiClient.fetchClips(query: query)
            guard !Task.isCancelled else { return }
            self.items = response.items
            self.totalCount = response.total
            self.nextOffset = response.items.count
            self.hasMorePages = !response.items.isEmpty && self.nextOffset < response.total
        } catch {
            guard !Task.isCancelled else { return }
            self.errorMessage = error.localizedDescription
        }

        isLoadingInitial = false
    }

    @discardableResult
    func loadMoreIfNeeded(currentItem: ClipItem? = nil) async -> [ClipItem] {
        if let currentItem {
            let visible = visibleItems
            guard let index = visible.firstIndex(where: { $0.id == currentItem.id }),
                  index >= max(0, visible.count - 6) else {
                return visible
            }
        }

        guard !isLoadingInitial, !isLoadingMore, hasMorePages else {
            return visibleItems
        }

        isLoadingMore = true
        defer { isLoadingMore = false }

        let query = ClipFeedQuery(
            board: selectedBoard,
            searchQuery: searchText,
            duration: selectedDuration,
            likes: selectedLikes,
            sort: selectedBoard.normalizedSort(selectedSort),
            offset: nextOffset
        )

        do {
            let response = try await apiClient.fetchClips(query: query)
            guard !Task.isCancelled else { return visibleItems }

            if response.items.isEmpty {
                hasMorePages = false
            } else {
                let existingIDs = Set(items.map(\.id))
                let uniqueNew = response.items.filter { !existingIDs.contains($0.id) }
                items.append(contentsOf: uniqueNew)
                totalCount = response.total
                nextOffset += response.items.count
                hasMorePages = nextOffset < response.total
            }
        } catch {
            // Keep existing items when pagination fails silently
        }

        return visibleItems
    }

    /// Mirrors twiclip.app's broken cover handling: checks `/media/check/<id>` and omits dead/expired cards.
    func handleCoverLoadError(for clipID: String, isDownloadedOffline: Bool) {
        guard !isDownloadedOffline,
              !omittedClipIDs.contains(clipID),
              !healthCheckingIDs.contains(clipID) else {
            return
        }

        healthCheckingIDs.insert(clipID)
        Task {
            defer { healthCheckingIDs.remove(clipID) }
            do {
                let health = try await apiClient.checkMediaHealth(clipID: clipID)
                if health.isExpired {
                    omittedClipIDs.insert(clipID)
                }
            } catch {
                // Keep card if network is temporarily offline
            }
        }
    }
}
