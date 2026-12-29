import SwiftUI
import UIKit

struct ClipGridCardView: View {
    let item: ClipItem
    var showsRank: Bool = true
    var showsSourceBadge: Bool = false
    var isFavorited: Bool
    var downloadState: DownloadTaskState?
    var localCoverURL: URL? = nil
    var onTap: () -> Void
    var onToggleFavorite: () -> Void
    var onDownload: () -> Void
    var onCoverError: (() -> Void)? = nil

    @Environment(\.openURL) private var openURL

    private var sourceBadgeColor: Color {
        switch item.source {
        case .twiclip: return Color.blue.opacity(0.78)
        case .pektino: return Color.purple.opacity(0.78)
        case .xvideos: return Color.red.opacity(0.78)
        case .pinse: return Color.orange.opacity(0.82)
        }
    }

    var body: some View {
        Button(action: onTap) {
            GeometryReader { geo in
                ZStack {
                    CachedCoverImage(
                        url: localCoverURL ?? item.coverURL,
                        contentMode: .fill,
                        onLoadFailure: onCoverError
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()

                    LinearGradient(
                        colors: [
                            .black.opacity(0.45),
                            .clear,
                            .clear,
                            .black.opacity(0.86)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    VStack {
                        HStack(alignment: .top, spacing: 6) {
                            if showsRank, let rankText = item.formattedRank {
                                RankBadgeView(rank: item.rank ?? 999, text: rankText)
                            } else if showsSourceBadge {
                                Text(item.source.displayName)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(sourceBadgeColor, in: Capsule())
                            }

                            Spacer()

                            if let quality = item.qualityBadge, !quality.isEmpty {
                                Text(quality)
                                    .font(.system(size: 9, weight: .heavy))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2.5)
                                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 5))
                            }

                            if let downloadState {
                                DownloadMiniBadge(state: downloadState)
                            }
                        }
                        .padding(8)

                        Spacer()

                        VStack(alignment: .leading, spacing: 6) {
                            if let title = item.title, !title.isEmpty {
                                Text(title)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.95))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }

                            HStack(alignment: .bottom, spacing: 6) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 4) {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 9, weight: .bold))
                                        Text(item.formattedViews)
                                            .font(.caption2.weight(.semibold))
                                            .monospacedDigit()
                                    }
                                    .foregroundStyle(.white.opacity(0.9))

                                    Text(item.formattedDuration)
                                        .font(.caption2.weight(.bold))
                                        .monospacedDigit()
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.black.opacity(0.55), in: Capsule())
                                }

                                Spacer(minLength: 4)

                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    onToggleFavorite()
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: isFavorited ? "heart.fill" : "heart")
                                            .foregroundStyle(isFavorited ? Color.pink : Color.white)
                                            .font(.system(size: 13, weight: .semibold))
                                        if item.likes > 0 || (item.source != .xvideos && item.source != .pinse) {
                                            Text(item.formattedLikes)
                                                .font(.caption2.weight(.semibold))
                                                .monospacedDigit()
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(.ultraThinMaterial, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(8)
                    }
                }
            }
            .aspectRatio(9.0 / 13.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.08), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(action: onTap) {
                Label("全屏播放", systemImage: "play.circle")
            }

            Button(action: onToggleFavorite) {
                Label(isFavorited ? "取消收藏" : "加入收藏", systemImage: isFavorited ? "heart.slash" : "heart")
            }

            Button(action: onDownload) {
                Label(downloadState == .completed ? "已下载到离线库" : "下载离线视频", systemImage: "arrow.down.circle")
            }
            .disabled(downloadState == .completed || downloadState == .downloading)

            Divider()

            Button {
                openURL(item.tweetRedirectURL)
            } label: {
                Label((item.source == .xvideos || item.source == .pinse) ? "在浏览器打开原网页" : "在 X 查看原推文", systemImage: "arrow.up.right.square")
            }

            Button {
                let copyStr = (item.source == .xvideos || item.source == .pinse) ? item.tweetRedirectURL.absoluteString : item.streamURL.absoluteString
                UIPasteboard.general.string = copyStr
            } label: {
                Label("复制视频链接", systemImage: "doc.on.doc")
            }
        }
    }
}

private struct RankBadgeView: View {
    let rank: Int
    let text: String

    private var badgeGradient: LinearGradient {
        switch rank {
        case 1:
            return LinearGradient(colors: [.yellow, .orange], startPoint: .topLeading, endPoint: .bottomTrailing)
        case 2:
            return LinearGradient(colors: [Color(white: 0.88), Color(white: 0.62)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case 3:
            return LinearGradient(colors: [Color.orange.opacity(0.9), Color.brown], startPoint: .topLeading, endPoint: .bottomTrailing)
        default:
            return LinearGradient(colors: [.black.opacity(0.65), .black.opacity(0.65)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    var body: some View {
        Text(text)
            .font(.caption2.weight(.heavy))
            .monospacedDigit()
            .foregroundStyle(rank <= 3 ? .black : .white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(badgeGradient, in: Capsule())
    }
}

private struct DownloadMiniBadge: View {
    let state: DownloadTaskState

    var body: some View {
        Group {
            switch state {
            case .completed:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .downloading, .queued:
                ProgressView()
                    .controlSize(.mini)
                    .tint(.cyan)
            case .paused:
                Image(systemName: "pause.circle.fill")
                    .foregroundStyle(.yellow)
            case .failed:
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
            }
        }
        .font(.system(size: 14, weight: .bold))
        .padding(5)
        .background(.black.opacity(0.55), in: Circle())
    }
}
