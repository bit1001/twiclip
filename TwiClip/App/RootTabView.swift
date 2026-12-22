import SwiftUI

enum AppTab: Hashable {
    case discover
    case favorites
    case downloads
    case settings
}

struct RootTabView: View {
    @Environment(DownloadManager.self) private var downloadManager
    @Environment(ToastManager.self) private var toastManager

    @State private var selectedTab: AppTab = .discover
    @State private var showingTweetExtractor = false
    @State private var playerContext: PlayerPresentationContext?

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $selectedTab) {
                DiscoverView(
                    onSelectClip: { clips, selected, feedTitle, loadMore in
                        playerContext = PlayerPresentationContext(
                            clips: clips,
                            initialClipID: selected.id,
                            title: feedTitle,
                            onReachEnd: loadMore
                        )
                    },
                    onOpenTweetExtractor: {
                        showingTweetExtractor = true
                    }
                )
                .tabItem {
                    Label("发现", systemImage: "flame.fill")
                }
                .tag(AppTab.discover)

                FavoritesView(
                    onSelectClip: { clips, selected in
                        playerContext = PlayerPresentationContext(
                            clips: clips,
                            initialClipID: selected.id,
                            title: "我的收藏"
                        )
                    }
                )
                .tabItem {
                    Label("收藏", systemImage: "heart.fill")
                }
                .tag(AppTab.favorites)

                DownloadsView(
                    onPlayOfflineClips: { clips, selected in
                        playerContext = PlayerPresentationContext(
                            clips: clips,
                            initialClipID: selected.id,
                            title: "离线媒体库"
                        )
                    },
                    onOpenTweetExtractor: {
                        showingTweetExtractor = true
                    }
                )
                .tabItem {
                    Label("下载库", systemImage: "arrow.down.circle.fill")
                }
                .badge(downloadManager.activeQueueRecords.count)
                .tag(AppTab.downloads)

                SettingsView()
                    .tabItem {
                        Label("设置", systemImage: "gearshape.fill")
                    }
                    .tag(AppTab.settings)
            }
            .tint(Color.accentColor)

            if let toast = toastManager.currentToast {
                ToastBannerView(toast: toast)
                    .padding(.top, 8)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(100)
            }
        }
        .sheet(isPresented: $showingTweetExtractor) {
            TweetExtractorSheet {
                selectedTab = .downloads
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $playerContext) { context in
            ImmersivePlayerView(context: context)
        }
    }
}

private struct ToastBannerView: View {
    let toast: ToastMessage

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.style.iconName)
                .foregroundStyle(toast.style.tintColor)
                .font(.system(size: 17, weight: .semibold))

            Text(toast.text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(.white.opacity(0.14), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
    }
}
