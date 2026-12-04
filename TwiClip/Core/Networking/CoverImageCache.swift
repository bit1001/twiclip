import CryptoKit
import SwiftUI
import UIKit

actor CoverImageCache {
    static let shared = CoverImageCache()

    private let memoryCache = NSCache<NSString, UIImage>()
    private var inFlightTasks: [String: Task<UIImage, Error>] = [:]
    private let diskDirectoryURL: URL
    private let session: URLSession

    init() {
        memoryCache.totalCostLimit = 80 * 1024 * 1024
        memoryCache.countLimit = 250

        let cachesBase = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = cachesBase.appendingPathComponent("TwiClipCovers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.diskDirectoryURL = dir

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.httpShouldSetCookies = false
        config.httpAdditionalHeaders = [
            "User-Agent": TwiClipConstants.userAgent,
            "Accept": "image/*,*/*;q=0.8"
        ]
        self.session = URLSession(configuration: config, delegate: NoRefererRedirectDelegate.shared, delegateQueue: nil)
    }

    func image(for url: URL) async throws -> UIImage {
        if url.isFileURL {
            if let data = try? Data(contentsOf: url), let localImage = UIImage(data: data) {
                return localImage
            }
            throw URLError(.cannotDecodeContentData)
        }

        let cacheKey = Self.sha256Key(for: url.absoluteString)
        if let cached = memoryCache.object(forKey: cacheKey as NSString) {
            return cached
        }

        let diskURL = diskDirectoryURL.appendingPathComponent(cacheKey + ".img")
        if FileManager.default.fileExists(atPath: diskURL.path),
           let diskData = try? Data(contentsOf: diskURL),
           let diskImage = UIImage(data: diskData) {
            let cost = diskData.count
            memoryCache.setObject(diskImage, forKey: cacheKey as NSString, cost: cost)
            return diskImage
        }

        if let existingTask = inFlightTasks[cacheKey] {
            return try await existingTask.value
        }

        let fetchTask = Task<UIImage, Error> { [session, diskURL] in
            var request = URLRequest(url: url)
            request.setValue(nil, forHTTPHeaderField: "Referer")
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            guard let decoded = UIImage(data: data) else {
                throw URLError(.cannotDecodeContentData)
            }
            try? data.write(to: diskURL, options: .atomic)
            return decoded
        }

        inFlightTasks[cacheKey] = fetchTask
        defer { inFlightTasks[cacheKey] = nil }

        let image = try await fetchTask.value
        let approxCost = Int(image.size.width * image.size.height * 4)
        memoryCache.setObject(image, forKey: cacheKey as NSString, cost: max(1, approxCost))
        return image
    }

    func cachedData(for url: URL) async -> Data? {
        if let img = try? await image(for: url) {
            return img.jpegData(compressionQuality: 0.85)
        }
        return nil
    }

    func diskCacheSizeBytes() -> Int64 {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: diskDirectoryURL,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        var total: Int64 = 0
        for fileURL in urls {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    func clearCache() {
        memoryCache.removeAllObjects()
        try? FileManager.default.removeItem(at: diskDirectoryURL)
        try? FileManager.default.createDirectory(at: diskDirectoryURL, withIntermediateDirectories: true)
    }

    private static func sha256Key(for string: String) -> String {
        let digest = SHA256.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

struct CachedCoverImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var onLoadFailure: (() -> Void)? = nil

    @State private var uiImage: UIImage?
    @State private var didFail = false

    var body: some View {
        ZStack {
            Color(white: 0.11)

            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity.animation(.easeOut(duration: 0.2)))
            } else if didFail {
                VStack(spacing: 6) {
                    Image(systemName: "video.slash")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("封面不可用")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                ProgressView()
                    .tint(.white.opacity(0.6))
            }
        }
        .task(id: url) {
            guard let url else {
                didFail = true
                return
            }
            didFail = false
            do {
                let loaded = try await CoverImageCache.shared.image(for: url)
                if !Task.isCancelled {
                    uiImage = loaded
                }
            } catch {
                if !Task.isCancelled {
                    didFail = true
                    onLoadFailure?()
                }
            }
        }
    }
}
