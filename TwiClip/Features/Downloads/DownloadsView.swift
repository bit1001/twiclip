import SwiftUI

struct ExportDocumentTarget: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct DownloadsView: View {
    var onPlayOfflineClips: (_ clips: [ClipItem], _ selected: ClipItem) -> Void
    var onOpenTweetExtractor: () -> Void

    @Environment(DownloadManager.self) private var downloadManager
    @Environment(ToastManager.self) private var toastManager

    @State private var exportTarget: ExportDocumentTarget?
    @State private var savingPhotoClipID: String?

    private let gridColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    summaryHeaderCard

                    if !downloadManager.activeQueueRecords.isEmpty {
                        activeQueueSection
                    }

                    completedLibrarySection
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(Color(red: 0.047, green: 0.055, blue: 0.075))
            .navigationTitle("离线媒体库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onOpenTweetExtractor) {
                        Label("解析 X 链接", systemImage: "plus.circle.fill")
                    }
                }
            }
            .sheet(item: $exportTarget) { target in
                DocumentExportPicker(fileURLs: target.urls) { result in
                    if case .success = result {
                        toastManager.show("已导出至「文件」App", style: .success)
                    }
                }
            }
        }
    }

    // MARK: - Header Summary

    private var summaryHeaderCard: some View {
        let diskUsage = ByteCountFormatter.string(
            fromByteCount: downloadManager.totalDiskUsageBytes(),
            countStyle: .file
        )

        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("已离线缓存 \(downloadManager.completedRecords.count) 部视频")
                    .font(.subheadline.weight(.bold))
                Text("占用存储：\(diskUsage) · 支持无网播放与导出")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: onOpenTweetExtractor) {
                Label("X 链接下载", systemImage: "link.badge.plus")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.accentColor, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Active Queue

    private var activeQueueSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("下载队列 (\(downloadManager.activeQueueRecords.count))")
                .font(.headline)

            ForEach(downloadManager.activeQueueRecords, id: \.clipID) { rec in
                ActiveDownloadRow(
                    record: rec,
                    progress: downloadManager.liveProgress[rec.clipID],
                    onPause: { downloadManager.pauseDownload(clipID: rec.clipID) },
                    onResume: { downloadManager.resumeDownload(clipID: rec.clipID) },
                    onRetry: { downloadManager.retryDownload(clipID: rec.clipID) },
                    onCancel: { downloadManager.deleteDownload(clipID: rec.clipID) }
                )
            }
        }
    }

    // MARK: - Completed Offline Grid

    @ViewBuilder
    private var completedLibrarySection: some View {
        let completed = downloadManager.completedRecords

        VStack(alignment: .leading, spacing: 10) {
            Text("已完成视频")
                .font(.headline)

            if completed.isEmpty {
                ContentUnavailableView {
                    Label("暂无已下载视频", systemImage: "arrow.down.doc")
                } description: {
                    Text("在榜单或播放器点击「下载」，或点击右上角粘贴任意 X 推文链接，即可将视频离线保存在此处。")
                }
                .padding(.top, 24)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(completed, id: \.clipID) { rec in
                        OfflineVideoCard(
                            record: rec,
                            coverURL: downloadManager.localCoverFileURL(for: rec.clipID),
                            videoFileURL: downloadManager.localVideoFileURL(for: rec.clipID),
                            isSavingToPhotos: savingPhotoClipID == rec.clipID,
                            onPlay: {
                                let playableClips = completed.map { $0.toClipItem() }
                                onPlayOfflineClips(playableClips, rec.toClipItem())
                            },
                            onSaveToPhotos: {
                                saveRecordToPhotos(rec)
                            },
                            onExportToFiles: {
                                if let fileURL = downloadManager.localVideoFileURL(for: rec.clipID) {
                                    exportTarget = ExportDocumentTarget(urls: [fileURL])
                                } else {
                                    toastManager.show("未找到本地视频文件", style: .error)
                                }
                            },
                            onDelete: {
                                downloadManager.deleteDownload(clipID: rec.clipID)
                                toastManager.show("已删除离线视频", style: .info)
                            }
                        )
                    }
                }
            }
        }
    }

    private func saveRecordToPhotos(_ rec: DownloadedVideoRecord) {
        guard let fileURL = downloadManager.localVideoFileURL(for: rec.clipID) else {
            toastManager.show("本地视频文件不存在", style: .error)
            return
        }
        savingPhotoClipID = rec.clipID
        Task {
            defer { savingPhotoClipID = nil }
            do {
                try await MediaExportService.saveVideoToPhotoLibrary(fileURL: fileURL)
                toastManager.show("已保存到系统「照片」相册", style: .success)
            } catch {
                toastManager.show(error.localizedDescription, style: .error)
            }
        }
    }
}

private struct ActiveDownloadRow: View {
    let record: DownloadedVideoRecord
    let progress: DownloadLiveProgress?
    let onPause: () -> Void
    let onResume: () -> Void
    let onRetry: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(record.sourceKind.label)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.cyan)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.cyan.opacity(0.16), in: Capsule())

                Text(record.titleLabel)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                Spacer()

                HStack(spacing: 12) {
                    switch record.state {
                    case .downloading:
                        Button(action: onPause) {
                            Image(systemName: "pause.circle.fill")
                                .font(.title3)
                        }
                    case .paused:
                        Button(action: onResume) {
                            Image(systemName: "play.circle.fill")
                                .font(.title3)
                        }
                    case .failed:
                        Button(action: onRetry) {
                            Image(systemName: "arrow.clockwise.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.orange)
                        }
                    case .queued, .completed:
                        EmptyView()
                    }

                    Button(role: .destructive, action: onCancel) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }

            if record.state == .downloading {
                if let progress, progress.expectedBytes > 0 {
                    ProgressView(value: progress.fractionCompleted)
                        .tint(.cyan)
                    HStack {
                        Text(record.state.statusText)
                        Spacer()
                        Text("\(ByteCountFormatter.string(fromByteCount: progress.receivedBytes, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: progress.expectedBytes, countStyle: .file))")
                            .monospacedDigit()
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在解析视频直链并建立传输…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else if let errorMsg = record.errorMessage {
                Text(errorMsg)
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                Text(record.state.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct OfflineVideoCard: View {
    let record: DownloadedVideoRecord
    let coverURL: URL?
    let videoFileURL: URL?
    let isSavingToPhotos: Bool
    let onPlay: () -> Void
    let onSaveToPhotos: () -> Void
    let onExportToFiles: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onPlay) {
                GeometryReader { geo in
                    ZStack {
                        CachedCoverImage(
                            url: coverURL ?? record.toClipItem().coverURL,
                            contentMode: .fill
                        )
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()

                        LinearGradient(
                            colors: [.black.opacity(0.35), .clear, .black.opacity(0.8)],
                            startPoint: .top,
                            endPoint: .bottom
                        )

                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 38))
                            .foregroundStyle(.white.opacity(0.9))
                            .shadow(radius: 6)

                        VStack {
                            HStack {
                                Text(record.sourceKind.label)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(.black.opacity(0.6), in: Capsule())
                                Spacer()
                            }
                            .padding(8)

                            Spacer()

                            HStack {
                                Text(ClipItem.formatDuration(record.durationSeconds))
                                    .font(.caption2.weight(.bold))
                                    .monospacedDigit()
                                Spacer()
                                Text(record.formattedFileSize)
                                    .font(.caption2.weight(.medium))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(.white)
                            .padding(8)
                        }
                    }
                }
                .aspectRatio(9.0 / 12.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            // Action Footer: Save to Photos / Export / More
            HStack(spacing: 6) {
                Button(action: onSaveToPhotos) {
                    HStack(spacing: 4) {
                        if isSavingToPhotos {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "photo.badge.arrow.down")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        Text("存相册")
                            .font(.caption.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.accentColor.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(isSavingToPhotos)

                Menu {
                    Button(action: onExportToFiles) {
                        Label("导出到「文件」App", systemImage: "folder.badge.plus")
                    }

                    if let videoFileURL {
                        ShareLink(item: videoFileURL) {
                            Label("系统分享 / AirDrop", systemImage: "square.and.arrow.up")
                        }
                    }

                    Divider()

                    Button(role: .destructive, action: onDelete) {
                        Label("删除离线视频", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 34, height: 31)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }
}
