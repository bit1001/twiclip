import AVFoundation
import SwiftUI
import UIKit

struct ImmersivePlayerView: View {
    let context: PlayerPresentationContext

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(FavoritesStore.self) private var favoritesStore
    @Environment(DownloadManager.self) private var downloadManager
    @Environment(AppSettings.self) private var appSettings
    @Environment(ToastManager.self) private var toastManager

    @State private var coordinator = PlayerPoolCoordinator()
    @State private var clips: [ClipItem]
    @State private var activeClipID: String?
    @State private var cleanScreenMode = false
    @State private var showHeartBurst = false
    @State private var sliderValue: Double = 0
    @State private var isDraggingSlider = false

    init(context: PlayerPresentationContext) {
        self.context = context
        _clips = State(initialValue: context.clips)
        _activeClipID = State(initialValue: context.initialClipID)
    }

    private var activeIndex: Int? {
        guard let activeClipID else { return nil }
        return clips.firstIndex(where: { $0.id == activeClipID })
    }

    private var activeClip: ClipItem? {
        guard let activeIndex, clips.indices.contains(activeIndex) else { return nil }
        return clips[activeIndex]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(clips) { clip in
                        PlayerPageCell(
                            clip: clip,
                            isActive: clip.id == activeClipID,
                            coordinator: coordinator,
                            localCoverURL: downloadManager.localCoverFileURL(for: clip.id),
                            showHeartBurst: showHeartBurst && clip.id == activeClipID,
                            onSingleTap: {
                                coordinator.togglePlayPause()
                            },
                            onDoubleTap: {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                if !favoritesStore.isFavorite(clip.id) {
                                    favoritesStore.addFavorite(clip)
                                    toastManager.show("已收藏视频", style: .success)
                                }
                                triggerHeartBurst()
                            }
                        )
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(clip.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $activeClipID)
            .ignoresSafeArea()

            // Chrome Overlay
            if let clip = activeClip {
                VStack {
                    topBar(for: clip)

                    Spacer()

                    if !cleanScreenMode {
                        HStack(alignment: .bottom, spacing: 12) {
                            bottomMetadataAndScrubber(for: clip)
                            rightActionRail(for: clip)
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 18)
                    } else {
                        HStack {
                            Spacer()
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    cleanScreenMode = false
                                }
                            } label: {
                                Label("退出清屏", systemImage: "eye")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(.black.opacity(0.5), in: Capsule())
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                    }
                }
            }
        }
        .statusBarHidden(cleanScreenMode)
        .onAppear {
            coordinator.isMuted = appSettings.startMuted
            coordinator.loopCurrentClip = appSettings.loopSingleClip
            coordinator.autoAdvanceOnFinish = appSettings.autoAdvanceWhenNotLooping
            coordinator.onAdvanceToNextClip = {
                advanceToNextClip()
            }
            activateCurrentSelection()
        }
        .onChange(of: activeClipID) { _, _ in
            activateCurrentSelection()
        }
        .onChange(of: coordinator.currentTime) { _, newValue in
            if !isDraggingSlider {
                sliderValue = newValue
            }
        }
        .onDisappear {
            coordinator.teardown()
        }
    }

    // MARK: - Overlay Components

    private func topBar(for clip: ClipItem) -> some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial, in: Circle())
            }

            if !cleanScreenMode {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(context.title)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)

                        if coordinator.isPlayingOfflineCopy {
                            Text("离线秒播")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green, in: Capsule())
                        }
                    }

                    if let idx = activeIndex {
                        Text("第 \(idx + 1) / \(clips.count) 条")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.72))
                            .monospacedDigit()
                    }
                }
            }

            Spacer()

            if !cleanScreenMode {
                Menu {
                    Button {
                        coordinator.loopCurrentClip.toggle()
                        appSettings.loopSingleClip = coordinator.loopCurrentClip
                    } label: {
                        Label(
                            coordinator.loopCurrentClip ? "单条循环：开启" : "单条循环：关闭（播完自动下一条）",
                            systemImage: "repeat"
                        )
                    }

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            cleanScreenMode = true
                        }
                    } label: {
                        Label("清屏沉浸模式", systemImage: "rectangle.expand.vertical")
                    }

                    Divider()

                    Button {
                        openURL(clip.tweetRedirectURL)
                    } label: {
                        Label((clip.source == .xvideos || clip.source == .pinse) ? "在浏览器打开原网页" : "在 X 打开原推文", systemImage: "arrow.up.right.square")
                    }

                    Button {
                        let copyStr = (clip.source == .xvideos || clip.source == .pinse) ? clip.tweetRedirectURL.absoluteString : clip.streamURL.absoluteString
                        UIPasteboard.general.string = copyStr
                        toastManager.show("已复制视频链接", style: .info)
                    } label: {
                        Label("复制视频链接", systemImage: "doc.on.doc")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    private func sourceTagColor(for source: VideoSiteSource) -> Color {
        switch source {
        case .twiclip: return Color.blue.opacity(0.78)
        case .pektino: return Color.purple.opacity(0.78)
        case .xvideos: return Color.red.opacity(0.78)
        case .pinse: return Color.orange.opacity(0.82)
        }
    }

    private func bottomMetadataAndScrubber(for clip: ClipItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = clip.title, !title.isEmpty {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.5), radius: 3)
            }

            HStack(spacing: 8) {
                if let rankText = clip.formattedRank {
                    Text("#\(rankText)")
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.yellow, in: Capsule())
                }

                Text(clip.source.displayName)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(sourceTagColor(for: clip.source), in: Capsule())

                if let quality = clip.qualityBadge, !quality.isEmpty {
                    Text(quality)
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(.cyan)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.55), in: Capsule())
                }

                if let author = clip.authorHandle, !author.isEmpty {
                    Text((clip.source == .xvideos || clip.source == .pinse) ? author : "@\(author)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.cyan)
                        .lineLimit(1)
                }

                Label("\(clip.formattedViews) 播放", systemImage: "play.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.88))
            }

            // Quick ±10s & Scrubber
            VStack(spacing: 4) {
                if coordinator.duration > 1 {
                    Slider(
                        value: Binding(
                            get: { isDraggingSlider ? sliderValue : min(coordinator.currentTime, coordinator.duration) },
                            set: { sliderValue = $0 }
                        ),
                        in: 0...max(1, coordinator.duration),
                        onEditingChanged: { editing in
                            isDraggingSlider = editing
                            if editing {
                                coordinator.beginScrubbing()
                            } else {
                                coordinator.endScrubbing(at: sliderValue)
                            }
                        }
                    )
                    .tint(.white)
                }

                HStack {
                    Text("\(ClipItem.formatDuration(isDraggingSlider ? sliderValue : coordinator.currentTime)) / \(ClipItem.formatDuration(coordinator.duration))")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.85))

                    Spacer()

                    HStack(spacing: 14) {
                        Button {
                            coordinator.skip(by: -10)
                        } label: {
                            Image(systemName: "gobackward.10")
                                .font(.system(size: 14, weight: .semibold))
                        }

                        Button {
                            coordinator.togglePlayPause()
                        } label: {
                            Image(systemName: coordinator.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 14, weight: .bold))
                        }

                        Button {
                            coordinator.skip(by: 10)
                        } label: {
                            Image(systemName: "goforward.10")
                                .font(.system(size: 14, weight: .semibold))
                        }
                    }
                    .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func rightActionRail(for clip: ClipItem) -> some View {
        let favorited = favoritesStore.isFavorite(clip.id)
        let dlRecord = downloadManager.record(for: clip.id)
        let progress = downloadManager.liveProgress[clip.id]?.fractionCompleted ?? 0

        return VStack(spacing: 18) {
            // Favorite Action
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                let added = favoritesStore.toggleFavorite(clip)
                toastManager.show(added ? "已加入收藏夹" : "已取消收藏", style: .info)
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: favorited ? "heart.fill" : "heart")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(favorited ? .pink : .white)
                        .frame(width: 46, height: 46)
                        .background(.ultraThinMaterial, in: Circle())

                    Text(((clip.source == .xvideos || clip.source == .pinse) && clip.likes == 0) ? "收藏" : clip.formattedLikes)
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
            }

            // Download / Export Action
            Button {
                handleDownloadTap(for: clip, record: dlRecord)
            } label: {
                VStack(spacing: 4) {
                    ZStack {
                        Circle()
                            .fill(.ultraThinMaterial)
                            .frame(width: 46, height: 46)

                        if dlRecord?.state == .downloading {
                            Circle()
                                .trim(from: 0, to: max(0.08, progress))
                                .stroke(Color.cyan, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .frame(width: 42, height: 42)
                            Text("\(Int(progress * 100))%")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                        } else if dlRecord?.state == .completed {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(.green)
                        } else {
                            Image(systemName: "arrow.down.to.line")
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }

                    Text(dlRecord?.state == .completed ? "存相册" : "下载")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                }
            }

            // Speed Toggle
            Button {
                coordinator.cyclePlaybackSpeed()
            } label: {
                VStack(spacing: 4) {
                    Text(String(format: "%.2gx", coordinator.playbackSpeed))
                        .font(.system(size: 13, weight: .heavy))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(.ultraThinMaterial, in: Circle())

                    Text("倍速")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                }
            }

            // Mute Toggle
            Button {
                coordinator.isMuted.toggle()
            } label: {
                Image(systemName: coordinator.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(coordinator.isMuted ? .orange : .white)
                    .frame(width: 46, height: 46)
                    .background(.ultraThinMaterial, in: Circle())
            }
        }
    }

    // MARK: - Logic

    private func activateCurrentSelection() {
        guard let idx = activeIndex, clips.indices.contains(idx) else { return }
        let selected = clips[idx]

        var neighbors: [ClipItem] = [selected]
        if idx - 1 >= 0 { neighbors.append(clips[idx - 1]) }
        if idx + 1 < clips.count { neighbors.append(clips[idx + 1]) }

        coordinator.activateClip(selected, neighbors: neighbors) { clipID in
            downloadManager.localVideoFileURL(for: clipID)
        }

        // Trigger pagination if approaching end of feed
        if idx >= max(0, clips.count - 4), let onReachEnd = context.onReachEnd {
            Task {
                let updated = await onReachEnd()
                if updated.count > clips.count {
                    clips = updated
                }
            }
        }
    }

    private func advanceToNextClip() {
        guard let idx = activeIndex, idx + 1 < clips.count else { return }
        withAnimation(.snappy(duration: 0.28)) {
            activeClipID = clips[idx + 1].id
        }
    }

    private func handleDownloadTap(for clip: ClipItem, record: DownloadedVideoRecord?) {
        if record?.state == .completed, let localURL = downloadManager.localVideoFileURL(for: clip.id) {
            Task {
                do {
                    try await MediaExportService.saveVideoToPhotoLibrary(fileURL: localURL)
                    toastManager.show("已成功保存到系统相册", style: .success)
                } catch {
                    toastManager.show(error.localizedDescription, style: .error)
                }
            }
        } else if record?.state == .downloading {
            toastManager.show("正在后台下载中…", style: .info)
        } else {
            downloadManager.enqueueClip(clip)
            toastManager.show("已开始下载离线视频", style: .success)
        }
    }

    private func triggerHeartBurst() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.55)) {
            showHeartBurst = true
        }
        Task {
            try? await Task.sleep(nanoseconds: 650_000_000)
            withAnimation(.easeOut(duration: 0.2)) {
                showHeartBurst = false
            }
        }
    }
}

private struct PlayerPageCell: View {
    let clip: ClipItem
    let isActive: Bool
    let coordinator: PlayerPoolCoordinator
    let localCoverURL: URL?
    let showHeartBurst: Bool
    let onSingleTap: () -> Void
    let onDoubleTap: () -> Void

    var body: some View {
        ZStack {
            // Poster backdrop while warming up
            CachedCoverImage(url: localCoverURL ?? clip.coverURL, contentMode: .fit)
                .opacity(isActive && !coordinator.isBuffering && coordinator.playbackError == nil ? 0 : 0.85)

            if isActive {
                AVPlayerLayerContainerView(player: coordinator.player)
                    .ignoresSafeArea()
            }

            // Gesture Surface
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2, perform: onDoubleTap)
                .onTapGesture(count: 1, perform: onSingleTap)

            // Status Indicators
            if isActive {
                if let errorText = coordinator.playbackError {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 36))
                            .foregroundStyle(.orange)
                        Text(errorText)
                            .font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 32)
                    }
                    .padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                } else if coordinator.isBuffering {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                } else if !coordinator.isPlaying {
                    Image(systemName: "play.fill")
                        .font(.system(size: 46, weight: .bold))
                        .foregroundStyle(.white.opacity(0.82))
                        .padding(22)
                        .background(.black.opacity(0.4), in: Circle())
                        .allowsHitTesting(false)
                }
            }

            if showHeartBurst {
                Image(systemName: "heart.fill")
                    .font(.system(size: 92, weight: .bold))
                    .foregroundStyle(.pink.gradient)
                    .shadow(color: .pink.opacity(0.5), radius: 18)
                    .scaleEffect(showHeartBurst ? 1.08 : 0.4)
                    .allowsHitTesting(false)
            }
        }
        .background(Color.black)
    }
}

private struct AVPlayerLayerContainerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerBackingUIView {
        let view = PlayerBackingUIView()
        view.backgroundColor = .clear
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerBackingUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    final class PlayerBackingUIView: UIView {
        override static var layerClass: AnyClass {
            AVPlayerLayer.self
        }

        var playerLayer: AVPlayerLayer {
            // Safe: guaranteed by layerClass override above
            layer as! AVPlayerLayer
        }
    }
}
