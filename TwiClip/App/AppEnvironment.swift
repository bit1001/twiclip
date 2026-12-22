import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class AppSettings {
    var activeSource: VideoSiteSource {
        didSet { UserDefaults.standard.set(activeSource.rawValue, forKey: "twiclip.activeSource") }
    }

    var loopSingleClip: Bool {
        didSet { UserDefaults.standard.set(loopSingleClip, forKey: "twiclip.loopSingleClip") }
    }

    var autoAdvanceWhenNotLooping: Bool {
        didSet { UserDefaults.standard.set(autoAdvanceWhenNotLooping, forKey: "twiclip.autoAdvance") }
    }

    var startMuted: Bool {
        didSet { UserDefaults.standard.set(startMuted, forKey: "twiclip.startMuted") }
    }

    init() {
        let defaults = UserDefaults.standard
        if let rawSource = defaults.string(forKey: "twiclip.activeSource"),
           let parsedSource = VideoSiteSource(rawValue: rawSource) {
            self.activeSource = parsedSource
        } else {
            self.activeSource = .twiclip
        }

        if defaults.object(forKey: "twiclip.loopSingleClip") == nil {
            self.loopSingleClip = true
        } else {
            self.loopSingleClip = defaults.bool(forKey: "twiclip.loopSingleClip")
        }

        if defaults.object(forKey: "twiclip.autoAdvance") == nil {
            self.autoAdvanceWhenNotLooping = true
        } else {
            self.autoAdvanceWhenNotLooping = defaults.bool(forKey: "twiclip.autoAdvance")
        }

        self.startMuted = defaults.bool(forKey: "twiclip.startMuted")
    }
}

struct ToastMessage: Identifiable, Equatable {
    enum Style {
        case info
        case success
        case error

        var iconName: String {
            switch self {
            case .info: return "info.circle.fill"
            case .success: return "checkmark.circle.fill"
            case .error: return "exclamationmark.triangle.fill"
            }
        }

        var tintColor: Color {
            switch self {
            case .info: return .cyan
            case .success: return .green
            case .error: return .orange
            }
        }
    }

    let id = UUID()
    let text: String
    let style: Style
}

@MainActor
@Observable
final class ToastManager {
    private(set) var currentToast: ToastMessage?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    func show(_ text: String, style: ToastMessage.Style = .info, duration: TimeInterval = 2.4) {
        dismissTask?.cancel()
        let message = ToastMessage(text: text, style: style)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
            currentToast = message
        }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                if self?.currentToast?.id == message.id {
                    self?.currentToast = nil
                }
            }
        }
    }
}

struct PlayerPresentationContext: Identifiable {
    let id = UUID()
    var clips: [ClipItem]
    let initialClipID: String
    var title: String
    var onReachEnd: (() async -> [ClipItem])? = nil
}
