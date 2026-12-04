import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var appSettings
    @Environment(DownloadManager.self) private var downloadManager
    @Environment(FavoritesStore.self) private var favoritesStore
    @Environment(ToastManager.self) private var toastManager

    @State private var coverCacheBytes: Int64 = 0
    @State private var showClearDownloadsAlert = false

    var body: some View {
        @Bindable var bindableSettings = appSettings
        @Bindable var bindableDownloads = downloadManager

        NavigationStack {
            Form {
                Section("播放器偏好") {
                    Toggle("单条视频自动循环播放", isOn: $bindableSettings.loopSingleClip)

                    if !appSettings.loopSingleClip {
                        Toggle("播放结束后自动滑至下一条", isOn: $bindableSettings.autoAdvanceWhenNotLooping)
                    }

                    Toggle("进入播放器时默认静音", isOn: $bindableSettings.startMuted)
                }

                Section("下载队列设置") {
                    Stepper(
                        "最大同时下载数：\(downloadManager.maxConcurrentDownloads)",
                        value: $bindableDownloads.maxConcurrentDownloads,
                        in: 1...5
                    )
                }

                Section("存储与缓存管理") {
                    HStack {
                        Text("封面图片缓存")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: coverCacheBytes, countStyle: .file))
                            .foregroundStyle(.secondary)
                    }

                    Button("清理封面图片缓存") {
                        Task {
                            await CoverImageCache.shared.clearCache()
                            coverCacheBytes = await CoverImageCache.shared.diskCacheSizeBytes()
                            toastManager.show("已清理封面缓存", style: .success)
                        }
                    }

                    HStack {
                        Text("离线视频占用")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: downloadManager.totalDiskUsageBytes(), countStyle: .file))
                            .foregroundStyle(.secondary)
                    }

                    if !downloadManager.completedRecords.isEmpty {
                        Button("清空全部离线下载视频 (\(downloadManager.completedRecords.count))", role: .destructive) {
                            showClearDownloadsAlert = true
                        }
                    }
                }

                Section("数据统计与说明") {
                    LabeledContent("本地收藏数量", value: "\(favoritesStore.records.count) 条")
                    LabeledContent("数据源站点", value: "twiclip.app")
                    LabeledContent("版本", value: "1.0.0 (iOS 17+)")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                coverCacheBytes = await CoverImageCache.shared.diskCacheSizeBytes()
            }
            .alert("确认清空所有已下载视频？", isPresented: $showClearDownloadsAlert) {
                Button("取消", role: .cancel) {}
                Button("清空删除", role: .destructive) {
                    downloadManager.deleteAllCompletedDownloads()
                    toastManager.show("已清空全部离线视频", style: .info)
                }
            } message: {
                Text("此操作会删除 App 沙盒内的全部离线 MP4 视频文件（不影响你已导出到系统相册或文件 App 的副本）。")
            }
        }
    }
}
