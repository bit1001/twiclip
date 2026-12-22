import SwiftUI

struct FavoritesView: View {
    var onSelectClip: (_ clips: [ClipItem], _ selected: ClipItem) -> Void

    @Environment(FavoritesStore.self) private var favoritesStore
    @Environment(DownloadManager.self) private var downloadManager
    @Environment(ToastManager.self) private var toastManager

    @State private var selectedSourceFilter: VideoSiteSource? = nil
    @State private var selectedSort: ClipSortOption = .rank
    @State private var selectedDuration: ClipDurationFilter = .any
    @State private var selectedLikes: ClipLikesFilter = .any
    @State private var searchText: String = ""

    private let gridColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private var filteredItems: [ClipItem] {
        favoritesStore.filteredClips(
            sourceFilter: selectedSourceFilter,
            sort: selectedSort,
            duration: selectedDuration,
            likes: selectedLikes,
            searchQuery: searchText
        )
    }

    private var sourceFilterTitle: String {
        selectedSourceFilter?.displayName ?? "全部来源"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterBar
                Divider().overlay(.white.opacity(0.08))

                if favoritesStore.records.isEmpty {
                    ContentUnavailableView {
                        Label("暂无收藏视频", systemImage: "heart.slash")
                    } description: {
                        Text("在浏览 TwiClip 或 Pektino 榜单及全屏播放时点击心形按钮（或双击屏幕），即可将喜欢的视频离线记录在此处。")
                    }
                } else if filteredItems.isEmpty {
                    ContentUnavailableView {
                        Label("没有符合筛选条件的收藏", systemImage: "line.3.horizontal.decrease.circle")
                    } description: {
                        Text("尝试重置来源、时长或点赞筛选条件")
                    } actions: {
                        Button("重置筛选") {
                            selectedSourceFilter = nil
                            selectedDuration = .any
                            selectedLikes = .any
                            searchText = ""
                        }
                        .buttonStyle(.bordered)
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: gridColumns, spacing: 10) {
                            ForEach(filteredItems) { item in
                                ClipGridCardView(
                                    item: item,
                                    showsRank: false,
                                    showsSourceBadge: true,
                                    isFavorited: true,
                                    downloadState: downloadManager.record(for: item.id)?.state,
                                    localCoverURL: downloadManager.localCoverFileURL(for: item.id),
                                    onTap: {
                                        onSelectClip(filteredItems, item)
                                    },
                                    onToggleFavorite: {
                                        favoritesStore.removeFavorite(clipID: item.id)
                                        toastManager.show("已从收藏夹移除", style: .info)
                                    },
                                    onDownload: {
                                        downloadManager.enqueueClip(item)
                                        toastManager.show("已加入离线下载队列", style: .success)
                                    }
                                )
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 10)
                        .padding(.bottom, 24)
                    }
                    .refreshable {
                        await favoritesStore.syncMetadataFromServer()
                    }
                }
            }
            .background(Color(red: 0.047, green: 0.055, blue: 0.075))
            .navigationTitle("我的收藏 (\(favoritesStore.records.count))")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "搜索收藏视频 ID 或作者")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if favoritesStore.isSyncing {
                        ProgressView()
                    } else if !favoritesStore.records.isEmpty {
                        Button {
                            Task {
                                await favoritesStore.syncMetadataFromServer()
                                toastManager.show("已同步最新点赞与播放数据", style: .success)
                            }
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        .accessibilityLabel("同步收藏元数据")
                    }
                }
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Button {
                        selectedSourceFilter = nil
                    } label: {
                        HStack {
                            Text("全部来源")
                            if selectedSourceFilter == nil {
                                Image(systemName: "checkmark")
                            }
                        }
                    }

                    ForEach(VideoSiteSource.allCases) { src in
                        Button {
                            selectedSourceFilter = src
                        } label: {
                            HStack {
                                Text("\(src.displayName) (\(src.domainLabel))")
                                if selectedSourceFilter == src {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    FilterChipLabel(
                        icon: "globe",
                        title: sourceFilterTitle,
                        isActive: selectedSourceFilter != nil
                    )
                }

                Menu {
                    ForEach([ClipSortOption.rank, .likes, .views, .duration]) { opt in
                        Button {
                            selectedSort = opt
                        } label: {
                            HStack {
                                Text(opt.displayTitle(isFavorites: true))
                                if selectedSort == opt {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    FilterChipLabel(
                        icon: "arrow.up.arrow.down",
                        title: selectedSort.displayTitle(isFavorites: true),
                        isActive: selectedSort != .rank
                    )
                }

                Menu {
                    ForEach(ClipDurationFilter.allCases) { dur in
                        Button {
                            selectedDuration = dur
                        } label: {
                            HStack {
                                Text(dur.title)
                                if selectedDuration == dur {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    FilterChipLabel(
                        icon: "timer",
                        title: selectedDuration.title,
                        isActive: selectedDuration != .any
                    )
                }

                Menu {
                    ForEach(ClipLikesFilter.allCases) { likeOpt in
                        Button {
                            selectedLikes = likeOpt
                        } label: {
                            HStack {
                                Text(likeOpt.title)
                                if selectedLikes == likeOpt {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    FilterChipLabel(
                        icon: "hand.thumbsup",
                        title: selectedLikes.title,
                        isActive: selectedLikes != .any
                    )
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }
}
