import Foundation
import Observation

@MainActor
@Observable
final class DiscoverViewModel {
    private let apiClient: TwiClipAPIServiceProtocol

    var selectedSource: VideoSiteSource = .twiclip
    var selectedBoard: ClipBoard = .heat
    var selectedSort: ClipSortOption = .rank
    var selectedDuration: ClipDurationFilter = .any
    var selectedLikes: ClipLikesFilter = .any
    var selectedCategoryCode: String = ""
    var searchText: String = ""

    private(set) var items: [ClipItem] = []
    private(set) var totalCount: Int = 0
    private(set) var pektinoTags: [PektinoTag] = []
    private(set) var xvideosTags: [PektinoTag] = XVideosParser.defaultCategories
    private(set) var pinseTags: [PektinoTag] = PinseParser.defaultCategories
    private(set) var isLoadingInitial = false
    private(set) var isLoadingMore = false
    private(set) var errorMessage: String?

    private var omittedClipIDs: Set<String> = []
    @ObservationIgnored private var healthCheckingIDs: Set<String> = []
    @ObservationIgnored private var nextOffset: Int = 0
    @ObservationIgnored private var currentPage: Int = 1
    @ObservationIgnored private var nextXVideosPath: String?
    @ObservationIgnored private var hasMorePages = true
    @ObservationIgnored private var hasLoadedPektinoTags = false
    @ObservationIgnored private var currentFetchTask: Task<Void, Never>?

    init(apiClient: TwiClipAPIServiceProtocol = TwiClipAPIClient.shared) {
        self.apiClient = apiClient
    }

    var availableBoards: [ClipBoard] {
        ClipBoard.boards(for: selectedSource)
    }

    var activeCategoryTags: [PektinoTag] {
        switch selectedSource {
        case .twiclip: return []
        case .pektino: return pektinoTags
        case .xvideos: return xvideosTags
        case .pinse: return pinseTags
        }
    }

    var hasNonEmptySearch: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var visibleItems: [ClipItem] {
        items.filter { !omittedClipIDs.contains($0.id) }
    }

    var selectedCategoryTitle: String {
        guard !selectedCategoryCode.isEmpty else { return "全部分类" }
        return activeCategoryTags.first(where: { $0.code == selectedCategoryCode })?.shortTitle ?? selectedCategoryCode
    }

    var hasActiveFilters: Bool {
        selectedDuration != .any
            || (selectedSource == .twiclip && selectedLikes != .any)
            || ((selectedSource == .pektino || selectedSource == .xvideos || selectedSource == .pinse) && !selectedCategoryCode.isEmpty)
            || hasNonEmptySearch
    }

    func selectSource(_ source: VideoSiteSource) {
        guard selectedSource != source else { return }
        selectedSource = source

        let validBoards = ClipBoard.boards(for: source)
        if !validBoards.contains(selectedBoard) {
            selectedBoard = .heat
        }
        selectedCategoryCode = ""
        searchText = ""
        nextXVideosPath = nil
        selectedSort = selectedBoard.normalizedSort(selectedSort, for: source, hasSearchQuery: false)
        omittedClipIDs.removeAll()

        if source == .pektino {
            loadPektinoTagsIfNeeded()
        }
        reloadFeed()
    }

    func selectBoard(_ board: ClipBoard) {
        guard selectedBoard != board || board == .random else { return }
        selectedBoard = board
        selectedSort = board.normalizedSort(selectedSort, for: selectedSource, hasSearchQuery: hasNonEmptySearch)
        reloadFeed()
    }

    func updateSort(_ sort: ClipSortOption) {
        let normalized = selectedBoard.normalizedSort(sort, for: selectedSource, hasSearchQuery: hasNonEmptySearch)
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

    func updateCategory(_ code: String) {
        guard selectedCategoryCode != code else { return }
        selectedCategoryCode = code
        reloadFeed()
    }

    func applySearch() {
        selectedSort = selectedBoard.normalizedSort(selectedSort, for: selectedSource, hasSearchQuery: hasNonEmptySearch)
        reloadFeed()
    }

    func resetFilters() {
        selectedDuration = .any
        selectedLikes = .any
        selectedCategoryCode = ""
        searchText = ""
        nextXVideosPath = nil
        selectedSort = selectedBoard.defaultSort(for: selectedSource, hasSearchQuery: false)
        reloadFeed()
    }

    func reloadFeed() {
        currentFetchTask?.cancel()
        currentFetchTask = Task {
            await loadFirstPage()
        }
    }

    func loadPektinoTagsIfNeeded() {
        guard !hasLoadedPektinoTags else { return }
        hasLoadedPektinoTags = true
        Task {
            do {
                let tags = try await apiClient.fetchPektinoTags()
                self.pektinoTags = tags
            } catch {
                self.hasLoadedPektinoTags = false
            }
        }
    }

    func loadFirstPage() async {
        if selectedSource == .pektino {
            loadPektinoTagsIfNeeded()
        }

        isLoadingInitial = true
        errorMessage = nil
        nextOffset = 0
        currentPage = 1
        nextXVideosPath = nil
        hasMorePages = true

        let activeSource = selectedSource
        let query = ClipFeedQuery(
            source: activeSource,
            board: selectedBoard,
            searchQuery: searchText,
            categoryCode: selectedCategoryCode,
            duration: selectedDuration,
            likes: selectedLikes,
            sort: selectedBoard.normalizedSort(selectedSort, for: activeSource, hasSearchQuery: hasNonEmptySearch),
            offset: 0,
            page: 1,
            xvideosNextPath: nil
        )

        do {
            let response = try await apiClient.fetchClips(query: query)
            guard !Task.isCancelled, selectedSource == activeSource else { return }
            self.items = response.items
            self.totalCount = response.total
            self.nextOffset = response.items.count
            self.currentPage = 1
            self.nextXVideosPath = response.nextPagePath

            if activeSource == .xvideos, let discovered = response.discoveredTags, !discovered.isEmpty {
                mergeXVideosCategories(discovered)
            } else if activeSource == .pinse, let discovered = response.discoveredTags, !discovered.isEmpty {
                mergePinseCategories(discovered)
            }

            if let explicitHasNext = response.hasNextPage {
                self.hasMorePages = explicitHasNext
            } else {
                self.hasMorePages = !response.items.isEmpty && self.nextOffset < response.total
            }
        } catch {
            guard !Task.isCancelled, selectedSource == activeSource else { return }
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

        let activeSource = selectedSource
        let targetPage = currentPage + 1
        let query = ClipFeedQuery(
            source: activeSource,
            board: selectedBoard,
            searchQuery: searchText,
            categoryCode: selectedCategoryCode,
            duration: selectedDuration,
            likes: selectedLikes,
            sort: selectedBoard.normalizedSort(selectedSort, for: activeSource, hasSearchQuery: hasNonEmptySearch),
            offset: nextOffset,
            page: targetPage,
            xvideosNextPath: activeSource == .xvideos ? nextXVideosPath : nil
        )

        do {
            let response = try await apiClient.fetchClips(query: query)
            guard !Task.isCancelled, selectedSource == activeSource else { return visibleItems }

            if response.items.isEmpty {
                hasMorePages = false
            } else {
                let existingIDs = Set(items.map(\.id))
                let uniqueNew = response.items.filter { !existingIDs.contains($0.id) }
                items.append(contentsOf: uniqueNew)
                totalCount = max(totalCount, response.total)
                nextOffset += response.items.count
                currentPage = targetPage
                nextXVideosPath = response.nextPagePath

                if let explicitHasNext = response.hasNextPage {
                    hasMorePages = explicitHasNext && !uniqueNew.isEmpty
                } else {
                    hasMorePages = nextOffset < response.total
                }
            }
        } catch {
            // Keep existing items when pagination fails silently
        }

        return visibleItems
    }

    private func mergeXVideosCategories(_ discovered: [PektinoTag]) {
        var existingCodes = Set(xvideosTags.map(\.code))
        var combined = xvideosTags
        for tag in discovered where !existingCodes.contains(tag.code) {
            existingCodes.insert(tag.code)
            combined.append(tag)
        }
        xvideosTags = combined
    }

    private func mergePinseCategories(_ discovered: [PektinoTag]) {
        var existingCodes = Set(pinseTags.map(\.code))
        var combined = pinseTags
        for tag in discovered where !existingCodes.contains(tag.code) {
            existingCodes.insert(tag.code)
            combined.append(tag)
        }
        pinseTags = combined
    }

    func handleCoverLoadError(for item: ClipItem, isDownloadedOffline: Bool) {
        let clipID = item.id
        guard !isDownloadedOffline,
              !omittedClipIDs.contains(clipID),
              !healthCheckingIDs.contains(clipID) else {
            return
        }

        switch item.source {
        case .twiclip:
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

        case .pektino:
            omittedClipIDs.insert(clipID)
            if let code = item.pektinoUrlCd {
                Task {
                    await apiClient.reportPektinoBroken(urlCd: code)
                }
            }

        case .xvideos, .pinse:
            omittedClipIDs.insert(clipID)
        }
    }
}
