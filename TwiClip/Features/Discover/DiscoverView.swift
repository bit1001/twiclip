import SwiftUI
import UIKit

struct DiscoverView: View {
    var onSelectClip: (_ clips: [ClipItem], _ selected: ClipItem, _ feedTitle: String, _ onReachEnd: (() async -> [ClipItem])?) -> Void
    var onOpenTweetExtractor: () -> Void

    @Environment(FavoritesStore.self) private var favoritesStore
    @Environment(DownloadManager.self) private var downloadManager
    @Environment(AppSettings.self) private var appSettings
    @Environment(ToastManager.self) private var toastManager

    @State private var viewModel = DiscoverViewModel()
    @State private var showSearchField = false
    @State private var didSyncInitialSource = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                sourceSwitcherBar
                boardTabsBar
                filterToolbar

                if showSearchField {
                    searchInputBar
                }

                Divider()
                    .overlay(.white.opacity(0.08))

                contentArea
            }
            .background(Color(red: 0.047, green: 0.055, blue: 0.075))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 6) {
                        Image(systemName: viewModel.selectedSource.badgeIcon)
                            .foregroundStyle(Color.accentColor)
                            .font(.subheadline.weight(.bold))
                        Text(viewModel.selectedSource.displayName)
                            .font(.headline.weight(.bold))
                        Text(viewModel.selectedSource.domainLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.snappy(duration: 0.22)) {
                            showSearchField.toggle()
                        }
                    } label: {
                        Image(systemName: showSearchField ? "magnifyingglass.circle.fill" : "magnifyingglass")
                    }
                    .accessibilityLabel("搜索视频")

                    Button(action: onOpenTweetExtractor) {
                        Label("链接下载", systemImage: "link.badge.plus")
                    }
                    .accessibilityLabel("粘贴链接下载视频")
                }
            }
            .task {
                if !didSyncInitialSource {
                    didSyncInitialSource = true
                    viewModel.selectedSource = appSettings.activeSource
                    viewModel.selectedSort = viewModel.selectedBoard.defaultSort(for: appSettings.activeSource)
                }
                if viewModel.items.isEmpty {
                    await viewModel.loadFirstPage()
                }
            }
            .onChange(of: appSettings.activeSource) { _, newSource in
                if viewModel.selectedSource != newSource {
                    viewModel.selectSource(newSource)
                }
            }
        }
    }

    // MARK: - Top 4-Source Full-Width Switcher

    private var sourceSwitcherBar: some View {
        HStack(spacing: 4) {
            ForEach(VideoSiteSource.allCases) { source in
                let isSelected = viewModel.selectedSource == source
                Button {
                    guard !isSelected else { return }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.snappy(duration: 0.24)) {
                        appSettings.activeSource = source
                        viewModel.selectSource(source)
                    }
                } label: {
                    Text(source.displayName)
                        .font(.caption.weight(isSelected ? .bold : .medium))
                        .foregroundStyle(isSelected ? .white : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.clear),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(.white.opacity(0.08), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(.white.opacity(0.11), lineWidth: 0.8)
        )
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    // MARK: - Subviews

    private var boardTabsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(viewModel.availableBoards) { board in
                    let isSelected = viewModel.selectedBoard == board
                    Button {
                        viewModel.selectBoard(board)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: board.iconName)
                                .font(.system(size: 12, weight: .semibold))
                            Text(board.title(for: viewModel.selectedSource))
                                .font(.subheadline.weight(isSelected ? .bold : .medium))
                        }
                        .foregroundStyle(isSelected ? .white : .secondary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(
                            isSelected
                                ? AnyShapeStyle(Color.accentColor)
                                : AnyShapeStyle(Color.white.opacity(0.07)),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private var filterToolbar: some View {
        let source = viewModel.selectedSource
        let hasSearch = viewModel.hasNonEmptySearch

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // Sort Menu
                if viewModel.selectedBoard.isSortLocked(for: source, hasSearchQuery: hasSearch) {
                    Label(
                        viewModel.selectedSort.displayTitle(for: viewModel.selectedBoard, source: source),
                        systemImage: viewModel.selectedBoard.iconName
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.14), in: Capsule())
                } else {
                    Menu {
                        ForEach(viewModel.selectedBoard.availableSorts(for: source, hasSearchQuery: hasSearch)) { option in
                            Button {
                                viewModel.updateSort(option)
                            } label: {
                                HStack {
                                    Text(option.displayTitle(for: viewModel.selectedBoard, source: source))
                                    if viewModel.selectedSort == option {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        FilterChipLabel(
                            icon: "arrow.up.arrow.down",
                            title: viewModel.selectedSort.displayTitle(for: viewModel.selectedBoard, source: source),
                            isActive: viewModel.selectedSort != viewModel.selectedBoard.defaultSort(for: source, hasSearchQuery: hasSearch)
                        )
                    }
                }

                // Category Tag Menu (Pektino, XVideos & 91PinSe)
                if source == .pektino || source == .xvideos || source == .pinse {
                    Menu {
                        Button {
                            viewModel.updateCategory("")
                        } label: {
                            HStack {
                                Text("全部分类")
                                if viewModel.selectedCategoryCode.isEmpty {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }

                        if !viewModel.activeCategoryTags.isEmpty {
                            Divider()
                            ForEach(viewModel.activeCategoryTags) { tag in
                                Button {
                                    viewModel.updateCategory(tag.code)
                                } label: {
                                    HStack {
                                        Text(tag.displayTitle)
                                        if viewModel.selectedCategoryCode == tag.code {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        }
                    } label: {
                        FilterChipLabel(
                            icon: "tag",
                            title: viewModel.selectedCategoryTitle,
                            isActive: !viewModel.selectedCategoryCode.isEmpty
                        )
                    }
                }

                // Duration Menu
                Menu {
                    ForEach(ClipDurationFilter.allCases) { dur in
                        Button {
                            viewModel.updateDuration(dur)
                        } label: {
                            HStack {
                                Text(dur.title)
                                if viewModel.selectedDuration == dur {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    FilterChipLabel(
                        icon: "timer",
                        title: viewModel.selectedDuration.title,
                        isActive: viewModel.selectedDuration != .any
                    )
                }

                // Likes Menu (TwiClip specific server filter)
                if source == .twiclip {
                    Menu {
                        ForEach(ClipLikesFilter.allCases) { likeOpt in
                            Button {
                                viewModel.updateLikes(likeOpt)
                            } label: {
                                HStack {
                                    Text(likeOpt.title)
                                    if viewModel.selectedLikes == likeOpt {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        FilterChipLabel(
                            icon: "hand.thumbsup",
                            title: viewModel.selectedLikes.title,
                            isActive: viewModel.selectedLikes != .any
                        )
                    }
                }

                if viewModel.hasActiveFilters {
                    Button {
                        viewModel.resetFilters()
                    } label: {
                        Label("重置", systemImage: "xmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.red.opacity(0.32), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if viewModel.totalCount > 0 && source != .xvideos && source != .pinse {
                    Text("共 \(viewModel.totalCount.formatted()) 条")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    private var searchInputBar: some View {
        let placeholder: String
        switch viewModel.selectedSource {
        case .twiclip:
            placeholder = "输入 TwiClip 视频条目 ID 搜索…"
        case .pektino:
            placeholder = "输入 Pektino 视频代码 (如 Mx-wi6e-o4g698nn)…"
        case .xvideos:
            placeholder = "输入任意关键词搜索，或粘贴 XVideos 链接…"
        case .pinse:
            placeholder = "输入中文关键词搜索，或粘贴 91pinse.com 链接…"
        }

        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $viewModel.searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit {
                    viewModel.applySearch()
                }

            if !viewModel.searchText.isEmpty {
                Button {
                    viewModel.searchText = ""
                    viewModel.applySearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }

            Button("搜索") {
                viewModel.applySearch()
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var contentArea: some View {
        let visible = viewModel.visibleItems
        let source = viewModel.selectedSource

        if viewModel.isLoadingInitial && visible.isEmpty {
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                Text("正在从 \(source.displayName) 加载视频…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.errorMessage, visible.isEmpty {
            ContentUnavailableView {
                Label("\(source.displayName) 加载失败", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("重新加载") {
                    viewModel.reloadFeed()
                }
                .buttonStyle(.borderedProminent)
            }
        } else if visible.isEmpty {
            ContentUnavailableView {
                Label("暂无匹配视频", systemImage: "film.stack")
            } description: {
                Text("尝试放宽筛选条件、切换其他榜单或切换视频站来源")
            } actions: {
                if viewModel.hasActiveFilters {
                    Button("清除筛选条件") {
                        viewModel.resetFilters()
                    }
                    .buttonStyle(.bordered)
                }
            }
        } else {
            ScrollView {
                LazyVGrid(columns: gridColumns, spacing: 10) {
                    ForEach(visible) { item in
                        ClipGridCardView(
                            item: item,
                            showsRank: viewModel.selectedBoard.showsRankBadge(for: source) && !viewModel.hasNonEmptySearch,
                            showsSourceBadge: false,
                            isFavorited: favoritesStore.isFavorite(item.id),
                            downloadState: downloadManager.record(for: item.id)?.state,
                            localCoverURL: downloadManager.localCoverFileURL(for: item.id),
                            onTap: {
                                let snapshot = viewModel.visibleItems
                                let feedTitle = "\(source.displayName) · \(viewModel.selectedBoard.title(for: source))"
                                onSelectClip(snapshot, item, feedTitle) {
                                    await viewModel.loadMoreIfNeeded()
                                }
                            },
                            onToggleFavorite: {
                                let added = favoritesStore.toggleFavorite(item)
                                toastManager.show(added ? "已加入收藏夹" : "已取消收藏", style: .info)
                            },
                            onDownload: {
                                downloadManager.enqueueClip(item)
                                toastManager.show("已加入离线下载队列", style: .success)
                            },
                            onCoverError: {
                                viewModel.handleCoverLoadError(
                                    for: item,
                                    isDownloadedOffline: downloadManager.isDownloaded(item.id)
                                )
                            }
                        )
                        .task {
                            _ = await viewModel.loadMoreIfNeeded(currentItem: item)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 24)

                if viewModel.isLoadingMore {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("加载更多…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 16)
                }
            }
            .refreshable {
                await viewModel.loadFirstPage()
            }
        }
    }
}

struct FilterChipLabel: View {
    let icon: String
    let title: String
    let isActive: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
        }
        .foregroundStyle(isActive ? Color.accentColor : Color.primary.opacity(0.85))
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(
            isActive ? Color.accentColor.opacity(0.18) : Color.white.opacity(0.07),
            in: Capsule()
        )
        .overlay(
            Capsule()
                .strokeBorder(isActive ? Color.accentColor.opacity(0.5) : .clear, lineWidth: 0.8)
        )
    }
}
