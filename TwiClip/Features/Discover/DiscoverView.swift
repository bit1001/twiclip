import SwiftUI

struct DiscoverView: View {
    var onSelectClip: (_ clips: [ClipItem], _ selected: ClipItem, _ onReachEnd: (() async -> [ClipItem])?) -> Void
    var onOpenTweetExtractor: () -> Void

    @Environment(FavoritesStore.self) private var favoritesStore
    @Environment(DownloadManager.self) private var downloadManager
    @Environment(ToastManager.self) private var toastManager

    @State private var viewModel = DiscoverViewModel()
    @State private var showSearchField = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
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
            .navigationTitle("TwiClip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if viewModel.totalCount > 0 {
                        Text("\(viewModel.totalCount.formatted()) 视频")
                            .font(.caption.weight(.medium))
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
                    .accessibilityLabel("按视频 ID 搜索")

                    Button(action: onOpenTweetExtractor) {
                        Label("X 链接下载", systemImage: "link.badge.plus")
                    }
                    .accessibilityLabel("粘贴 X 推文链接下载视频")
                }
            }
            .task {
                if viewModel.items.isEmpty {
                    await viewModel.loadFirstPage()
                }
            }
        }
    }

    // MARK: - Subviews

    private var boardTabsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ClipBoard.allCases) { board in
                    let isSelected = viewModel.selectedBoard == board
                    Button {
                        viewModel.selectBoard(board)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: board.iconName)
                                .font(.system(size: 12, weight: .semibold))
                            Text(board.title)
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
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // Sort Menu (locked on Hot board)
                if viewModel.selectedBoard.isSortLocked {
                    Label(viewModel.selectedSort.displayTitle(for: viewModel.selectedBoard), systemImage: "flame")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                } else {
                    Menu {
                        ForEach(viewModel.selectedBoard.availableSorts) { option in
                            Button {
                                viewModel.updateSort(option)
                            } label: {
                                HStack {
                                    Text(option.displayTitle(for: viewModel.selectedBoard))
                                    if viewModel.selectedSort == option {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        FilterChipLabel(
                            icon: "arrow.up.arrow.down",
                            title: viewModel.selectedSort.displayTitle(for: viewModel.selectedBoard),
                            isActive: viewModel.selectedSort != viewModel.selectedBoard.defaultSort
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

                // Likes Menu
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
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    private var searchInputBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("输入视频条目 ID 搜索…", text: $viewModel.searchText)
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

        if viewModel.isLoadingInitial && visible.isEmpty {
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                Text("正在加载榜单视频…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.errorMessage, visible.isEmpty {
            ContentUnavailableView {
                Label("加载失败", systemImage: "wifi.exclamationmark")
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
                Text("尝试放宽时长、点赞筛选条件或切换其他榜单")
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
                            showsRank: viewModel.selectedBoard.showsRankBadge,
                            isFavorited: favoritesStore.isFavorite(item.id),
                            downloadState: downloadManager.record(for: item.id)?.state,
                            localCoverURL: downloadManager.localCoverFileURL(for: item.id),
                            onTap: {
                                let snapshot = viewModel.visibleItems
                                onSelectClip(snapshot, item) {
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
                                    for: item.id,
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
