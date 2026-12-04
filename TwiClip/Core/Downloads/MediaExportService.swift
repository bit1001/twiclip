import Foundation
import Photos
import SwiftUI
import UIKit

enum MediaExportError: LocalizedError {
    case fileNotFound
    case photoPermissionDenied
    case saveFailed(String)

    var errorDescription: String? {
        switch self {
        case .fileNotFound:
            return "本地视频文件不存在或已被移除"
        case .photoPermissionDenied:
            return "未获得系统相册写入权限，请在系统「设置 -> 隐私与安全性 -> 照片」中允许 TwiClip 添加照片"
        case .saveFailed(let detail):
            return "保存到相册失败：\(detail)"
        }
    }
}

@MainActor
enum MediaExportService {
    static func saveVideoToPhotoLibrary(fileURL: URL) async throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw MediaExportError.fileNotFound
        }

        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw MediaExportError.photoPermissionDenied
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
            }
        } catch {
            throw MediaExportError.saveFailed(error.localizedDescription)
        }
    }
}

struct DocumentExportPicker: UIViewControllerRepresentable {
    let fileURLs: [URL]
    var onCompletion: ((Result<[URL], Error>) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(onCompletion: onCompletion)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(forExporting: fileURLs, asCopy: true)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onCompletion: ((Result<[URL], Error>) -> Void)?

        init(onCompletion: ((Result<[URL], Error>) -> Void)?) {
            self.onCompletion = onCompletion
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onCompletion?(.success(urls))
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            // User cancelled cleanly
        }
    }
}
