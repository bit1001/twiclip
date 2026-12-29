import SwiftUI
import UIKit

struct TweetExtractorSheet: View {
    var onDownloadStarted: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(DownloadManager.self) private var downloadManager
    @Environment(ToastManager.self) private var toastManager

    @State private var inputText: String = ""
    @State private var validationError: String?

    private var liveValidated: DirectVideoDownloadTarget? {
        try? TweetURLValidator.validateAnyVideoURL(inputText)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("直链视频解析与下载")
                        .font(.title3.weight(.bold))
                    Text("支持粘贴 X / Twitter 推文链接、XVideos 视频链接或 91PinSe (91pinse.com/v/...) 视频链接，自动提取或封装为高清标准 MP4 保存至离线媒体库。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        TextField("https://x.com/... / xvideos.com/... / 91pinse.com/v/...", text: $inputText, axis: .vertical)
                            .lineLimit(1...3)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .onChange(of: inputText) { _, _ in
                                validationError = nil
                            }

                        if !inputText.isEmpty {
                            Button {
                                inputText = ""
                                validationError = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(12)
                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))

                    HStack(spacing: 10) {
                        Button {
                            if let pasted = UIPasteboard.general.string, !pasted.isEmpty {
                                inputText = pasted
                                validationError = nil
                            } else {
                                toastManager.show("剪贴板为空", style: .info)
                            }
                        } label: {
                            Label("粘贴剪贴板", systemImage: "doc.on.clipboard")
                                .font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.bordered)

                        if let valid = liveValidated {
                            Label("已识别 \(valid.displaySummary)", systemImage: "checkmark.seal.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.green)
                                .lineLimit(1)
                        }
                    }

                    if let validationError {
                        Label(validationError, systemImage: "exclamationmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Button {
                    submitDownload()
                } label: {
                    HStack {
                        Image(systemName: "arrow.down.circle.fill")
                        Text("立即解析并下载")
                            .fontWeight(.bold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Spacer()
            }
            .padding(20)
            .navigationTitle("视频链接下载器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        dismiss()
                    }
                }
            }
            .onAppear {
                if inputText.isEmpty,
                   let clipString = UIPasteboard.general.string,
                   (try? TweetURLValidator.validateAnyVideoURL(clipString)) != nil {
                    inputText = clipString
                }
            }
        }
    }

    private func submitDownload() {
        do {
            let result = try downloadManager.enqueueExternalVideoURL(inputText)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            toastManager.show("已添加 \(result.displaySummary) 到下载队列", style: .success)
            dismiss()
            onDownloadStarted?()
        } catch {
            validationError = error.localizedDescription
        }
    }
}
