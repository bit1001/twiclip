import AVFoundation
import SwiftData
import SwiftUI

@main
struct TwiClipApp: App {
    let modelContainer: ModelContainer
    @State private var favoritesStore: FavoritesStore
    @State private var downloadManager: DownloadManager
    @State private var appSettings = AppSettings()
    @State private var toastManager = ToastManager()

    init() {
        let schema = Schema([
            FavoriteClipRecord.self,
            DownloadedVideoRecord.self
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        let container: ModelContainer
        do {
            container = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("Failed to initialize SwiftData ModelContainer: \(error)")
        }

        self.modelContainer = container
        let context = container.mainContext
        _favoritesStore = State(initialValue: FavoritesStore(modelContext: context))
        _downloadManager = State(initialValue: DownloadManager(modelContext: context))

        Self.configureAudioSession()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(favoritesStore)
                .environment(downloadManager)
                .environment(appSettings)
                .environment(toastManager)
                .modelContainer(modelContainer)
                .preferredColorScheme(.dark)
        }
    }

    private static func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
        } catch {
            // Audio session will be re-activated when playback begins
        }
    }
}
