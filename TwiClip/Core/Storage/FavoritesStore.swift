import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class FavoritesStore {
    private let modelContext: ModelContext
    private let apiClient: TwiClipAPIServiceProtocol

    private(set) var records: [FavoriteClipRecord] = []
    private(set) var favoriteIDs: Set<String> = []
    private(set) var isSyncing = false
    private(set) var lastSyncError: String?

    init(modelContext: ModelContext, apiClient: TwiClipAPIServiceProtocol = TwiClipAPIClient.shared) {
        self.modelContext = modelContext
        self.apiClient = apiClient
        reloadFromDisk()
    }

    func reloadFromDisk() {
        let descriptor = FetchDescriptor<FavoriteClipRecord>(
            sortBy: [SortDescriptor(\.favoritedAt, order: .reverse)]
        )
        let fetched = (try? modelContext.fetch(descriptor)) ?? []
        self.records = fetched
        self.favoriteIDs = Set(fetched.map(\.clipID))
    }

    func isFavorite(_ clipID: String) -> Bool {
        favoriteIDs.contains(clipID)
    }

    /// Toggles favorite status and returns `true` if now favorited, `false` if removed.
    @discardableResult
    func toggleFavorite(_ item: ClipItem) -> Bool {
        if isFavorite(item.id) {
            removeFavorite(clipID: item.id)
            return false
        } else {
            addFavorite(item)
            return true
        }
    }

    func addFavorite(_ item: ClipItem) {
        if let existing = records.first(where: { $0.clipID == item.id }) {
            existing.update(from: item)
        } else {
            let record = FavoriteClipRecord(from: item)
            modelContext.insert(record)
        }
        try? modelContext.save()
        reloadFromDisk()
    }

    func removeFavorite(clipID: String) {
        if let target = records.first(where: { $0.clipID == clipID }) {
            modelContext.delete(target)
            try? modelContext.save()
            reloadFromDisk()
        }
    }

    func filteredClips(
        sourceFilter: VideoSiteSource? = nil,
        sort: ClipSortOption,
        duration: ClipDurationFilter,
        likes: ClipLikesFilter,
        searchQuery: String
    ) -> [ClipItem] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        var filtered = records.filter { rec in
            if let sourceFilter, rec.source != sourceFilter {
                return false
            }
            guard duration.matches(durationSeconds: rec.durationSeconds) else { return false }
            guard likes.matches(likes: rec.likes) else { return false }
            if !trimmed.isEmpty {
                let matchesID = rec.clipID.lowercased().contains(trimmed)
                let matchesAuthor = rec.authorHandle?.lowercased().contains(trimmed) == true
                let matchesTitle = rec.videoTitle?.lowercased().contains(trimmed) == true
                return matchesID || matchesAuthor || matchesTitle
            }
            return true
        }

        switch sort {
        case .rank, .recent:
            filtered.sort { $0.favoritedAt > $1.favoritedAt }
        case .likes:
            filtered.sort { $0.likes > $1.likes }
        case .views:
            filtered.sort { $0.views > $1.views }
        case .duration:
            filtered.sort { ($0.durationSeconds ?? 0) > ($1.durationSeconds ?? 0) }
        }

        return filtered.map { $0.toClipItem() }
    }

    /// Refreshes likes/views metadata for locally stored favorites across both TwiClip and Pektino while preserving offline items.
    func syncMetadataFromServer() async {
        guard !records.isEmpty, !isSyncing else { return }
        isSyncing = true
        lastSyncError = nil
        defer { isSyncing = false }

        var updatedByID: [String: ClipItem] = [:]

        // 1. Sync TwiClip items
        let twiclipIDs = records.filter { $0.source == .twiclip }.map(\.clipID)
        if !twiclipIDs.isEmpty {
            var offset = 0
            do {
                while offset < twiclipIDs.count {
                    let response = try await apiClient.fetchFavorites(
                        ids: twiclipIDs,
                        sort: .rank,
                        duration: .any,
                        likes: .any,
                        offset: offset
                    )
                    if response.items.isEmpty {
                        break
                    }
                    for item in response.items {
                        updatedByID[item.id] = item
                    }
                    offset += TwiClipConstants.pageSize
                    if offset >= response.total {
                        break
                    }
                }
            } catch {
                lastSyncError = error.localizedDescription
            }
        }

        // 2. Sync Pektino items
        let pektinoNumericIDs = records.compactMap { $0.source == .pektino ? $0.remoteNumericID : nil }
        if !pektinoNumericIDs.isEmpty {
            do {
                let pektinoFresh = try await apiClient.fetchPektinoFavorites(numericIDs: pektinoNumericIDs)
                for item in pektinoFresh {
                    updatedByID[item.id] = item
                }
            } catch {
                if lastSyncError == nil {
                    lastSyncError = error.localizedDescription
                }
            }
        }

        if !updatedByID.isEmpty {
            for record in records {
                if let fresh = updatedByID[record.clipID] {
                    record.update(from: fresh)
                }
            }
            try? modelContext.save()
            reloadFromDisk()
        }
    }
}
