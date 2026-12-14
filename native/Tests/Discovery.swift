import Foundation

@main
struct DiscoveryTests {
    @MainActor
    static func main() {
        let suite = "OpenVoiceFlow.discovery.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let discovery = DiscoveryState(defaults: defaults)
        precondition(Set(DiscoveryItem.allCases.map(\.id)).count == DiscoveryItem.allCases.count)
        precondition(discovery.unreadCount == 5 && discovery.isUnread(.history))
        precondition(!discovery.isUnread(.compare) && !discovery.isUnread(.relaunch))
        discovery.markRead(.paste)
        discovery.markRead(.paste)
        precondition(discovery.unreadCount == 4)
        let reopened = DiscoveryState(defaults: defaults)
        precondition(!reopened.isUnread(.paste) && reopened.isUnread(.dictionary))
        reopened.markAllRead()
        precondition(DiscoveryState(defaults: defaults).unreadCount == 0)
        // New IDs don't inherit mark-all from an earlier release. Reverting
        // to an earlier build must also preserve unfamiliar read IDs.
        defaults.set(["release.future", DiscoveryItem.paste.id], forKey: "discovery.read.v1")
        let restored = DiscoveryState(defaults: defaults)
        precondition(restored.isUnread(.parakeet) && !restored.isUnread(.paste))
        restored.markAllRead()
        precondition(defaults.stringArray(forKey: "discovery.read.v1")!.contains("release.future"))

        let eligible = ParakeetOfferContext(existingInstall: true, modelID: LocalModel.turbo.id,
            language: "en", mixed: false, cloudSpeech: false, available: true, enoughSpace: true, idle: true)
        precondition(eligible.canSwitch)
        for model in LocalModel.allCases {
            var context = eligible
            context.modelID = model.id
            precondition(context.canSwitch == [.turbo, .large, .medium, .small, .tiny].contains(model))
        }
        for model in ["base.en", "base", "unknown"] {
            var context = eligible
            context.modelID = model
            precondition(context.canSwitch == (model != "unknown"))
        }
        for language in LocalModel.parakeet.codes! + ["hi", "zh", "ur", "auto", ""] {
            var context = eligible
            context.language = language
            precondition(context.canSwitch == LocalModel.parakeet.supports(language))
        }
        for field in [\ParakeetOfferContext.existingInstall, \.mixed, \.cloudSpeech, \.available] {
            var context = eligible
            context[keyPath: field].toggle()
            precondition(!context.suitable && !context.canSwitch)
        }

        var busy = eligible
        busy.idle = false
        precondition(!busy.canSwitch && !restored.shouldOffer(busy))
        var lowDisk = eligible
        lowDisk.enoughSpace = false
        precondition(!lowDisk.canSwitch && !restored.shouldOffer(lowDisk))
        // Eligibility alone never records an impression.
        precondition(restored.shouldOffer(eligible))
        precondition(restored.shouldOffer(eligible))
        precondition(restored.recordOfferShown() && !restored.recordOfferShown())
        precondition(!DiscoveryState(defaults: defaults).shouldOffer(eligible))
        defaults.removeObject(forKey: "discovery.parakeetOffer.v1")
        var usingParakeet = eligible
        usingParakeet.modelID = LocalModel.parakeet.id
        precondition(!restored.shouldOffer(usingParakeet))
        precondition(!DiscoveryState(defaults: defaults).shouldOffer(eligible))
        print("Discovery read history, one-time upgrade and eligibility checks passed")
    }
}
