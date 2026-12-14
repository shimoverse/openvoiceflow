import Combine
import Foundation

/// Keep IDs stable across copy changes. Append older releases below the
/// current one. The bell is local, including its read history.
enum DiscoveryItem: String, CaseIterable, Identifiable {
    case history = "release.0.8.2"
    case parakeet = "release.0.8.1"
    case compare = "release.0.8.0"
    case relaunch = "release.0.7.1"
    case paste = "tip.paste"
    case dictionary = "tip.dictionary"
    case performance = "tip.performance"

    var id: String { rawValue }

    var version: String? {
        switch self {
        case .history: return "0.8.2"
        case .parakeet: return "0.8.1"
        case .compare: return "0.8.0"
        case .relaunch: return "0.7.1"
        default: return nil
        }
    }
}

struct ParakeetOfferContext {
    var existingInstall: Bool
    var modelID: String
    var language: String
    var mixed: Bool
    var cloudSpeech: Bool
    var available: Bool
    var enoughSpace: Bool
    var idle: Bool

    var suitable: Bool {
        guard existingInstall, !cloudSpeech, !mixed, available,
              LocalModel.parakeet.supports(language) else { return false }
        if modelID == "base.en" || modelID == "base" { return true }
        switch LocalModel(rawValue: modelID) {
        case .turbo, .large, .medium, .small, .tiny: return true
        default: return false
        }
    }

    var canSwitch: Bool { idle && enoughSpace && suitable }
}

@MainActor
final class DiscoveryState: ObservableObject {
    private let defaults: UserDefaults
    private static let readKey = "discovery.read.v1"
    private static let offerKey = "discovery.parakeetOffer.v1"
    @Published private var read: Set<String>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Historical notes are available to browse without an initial backlog.
        read = Set(defaults.stringArray(forKey: Self.readKey) ?? [
            DiscoveryItem.compare.id, DiscoveryItem.relaunch.id
        ])
    }

    func isUnread(_ item: DiscoveryItem) -> Bool { !read.contains(item.id) }
    var unreadCount: Int { DiscoveryItem.allCases.filter(isUnread).count }

    func markRead(_ item: DiscoveryItem) {
        guard isUnread(item) else { return }
        read.insert(item.id)
        defaults.set(read.sorted(), forKey: Self.readKey)
    }

    func markAllRead() {
        read.formUnion(DiscoveryItem.allCases.map(\.id))
        defaults.set(read.sorted(), forKey: Self.readKey)
    }

    /// Evaluate once on an idle dashboard. Don't nudge someone who has
    /// already chosen another model if they later switch back to Whisper.
    func shouldOffer(_ context: @autoclosure () -> ParakeetOfferContext) -> Bool {
        guard defaults.object(forKey: Self.offerKey) == nil else { return false }
        let snapshot = context()
        guard snapshot.idle else { return false }
        guard snapshot.suitable else {
            defaults.set("ineligible", forKey: Self.offerKey)
            return false
        }
        return snapshot.enoughSpace
    }

    /// Presentation can be deferred or cancelled by SwiftUI. Only consume
    /// this one-time offer when the sheet actually appears.
    func recordOfferShown() -> Bool {
        guard defaults.object(forKey: Self.offerKey) == nil else { return false }
        defaults.set("shown", forKey: Self.offerKey)
        return true
    }
}
