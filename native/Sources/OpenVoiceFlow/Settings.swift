import Foundation
import Security

/// User-visible preferences (no secrets). Persisted as JSON in Application
/// Support. API keys live in the Keychain (see `Keychain`), never on disk.
struct Settings: Codable, Equatable {
    /// A failed read is not a blank install. Keep its original file intact.
    private(set) var settingsLoadFailed = false
    /// Runtime-only. Decoded and recovered settings always keep their saved model.
    private(set) var isNewInstall = false
    var hotkey: Hotkey = .fn
    // Persist a backend value the shipped decoder understands. Its unknown-enum
    // failure resets the entire file, including privacy opt-outs. The extra opt-in
    // marker is ignored (and dropped on save) by old versions: downgrade is raw.
    private var storedBackend: Backend = .none
    private var onDeviceRewrite = false
    var backend: Backend {
        get { storedBackend == .none && onDeviceRewrite ? .onDevice : storedBackend }
        set {
            storedBackend = newValue == .onDevice ? .none : newValue
            onDeviceRewrite = newValue == .onDevice
        }
    }
    /// The cloud choice remains editable while the active backend is Off.
    /// Older releases ignore these fields and still see backend=none, so a
    /// downgrade cannot silently reactivate a rejected API key.
    var pausedCloudBackend: Backend? = nil
    var pausedCloudReason: String? = nil
    var whisperModel: String = "base.en"
    var language: String = "en"
    var style: Style = .default
    var rewriteMode: RewriteMode = .automatic
    var appRewriteModes: [String: RewriteMode] = [:]
    var autoPaste: Bool = true
    /// Explicit opt-in: VS Code may keep rendering its accessibility tree until exit.
    /// Effective only with autoPaste and existing macOS Accessibility permission.
    var prepareVSCodeAccessibility: Bool = false
    /// Leave the final (possibly rewritten) dictation on the system clipboard.
    /// Separate from autoPaste: Copy remains useful when no editor is eligible.
    private(set) var copyToClipboard: Bool = false
    private var clipboardCopyChoiceID: UUID?
    var soundFeedback: Bool = true
    /// Registered via SMAppService at launch and from the Settings toggle. A
    /// menu-bar utility that vanishes on reboot reads as broken, so this
    /// defaults on; macOS posts its own "added as a login item" notice.
    var launchAtLogin: Bool = true
    /// One-time flip for installs that predate the login-item UI: their stored
    /// `false` was a silent default nobody chose, not a decision to honor.
    var loginItemMigrated: Bool = false
    /// Words appear in the HUD as they're spoken — proof of hearing, live.
    /// Uses a short rolling audio window while the key is held.
    var liveTranscript: Bool = true
    /// Show a Dock icon (clicking it opens the dashboard). Off ⇒ menu-bar only.
    var showInDock: Bool = true
    var didOnboard: Bool = false
    /// Hard cap on a single take (seconds); a missed hotkey-up can't record forever.
    var maxRecordingSeconds: Double = 300
    /// Optional model id override for the cleanup backend; empty ⇒ the provider default.
    var cleanupModelOverride: String = ""
    /// Sparkle background update checks.
    var automaticUpdates: Bool = true
    /// When the hotkey stopped needing a reminder — the HUD chip shows for 7
    /// days from here, then never. Reset whenever the hotkey changes, because a
    /// new key has to be learned all over again.
    var hotkeyLearnedAt: Date?
    /// Echo the tail of what was typed in the HUD. Some people dictate
    /// passwords or medical notes; off falls back to a word count.
    var echoInsertedText: Bool = true
    /// First ever dictation — powers "since March" on the dashboard.
    var firstUseDate: Date?
    /// Anonymous usage counters (words, minutes saved, streak, which
    /// features are on) plus the leaderboard rank they unlock, tagged by a
    /// random device ID and an editable display name. On by default; never
    /// dictation text, snippets, dictionary, or the Know-Me profile. See
    /// Settings ▸ Privacy and the Analytics & leaderboard privacy-docs
    /// section for the exact fields sent.
    var shareAnalytics: Bool = true
    enum GoogleAnalyticsPreference: String, Codable, CaseIterable {
        case automatic, allow, deny
        var title: String {
            switch self {
            case .automatic: return "Automatic (US only)"
            case .allow: return "Allow"
            case .deny: return "Don’t share"
            }
        }
    }
    var googleAnalyticsPreference: GoogleAnalyticsPreference = .automatic
    /// Earliest automatic satisfaction card display: 24 hours after display
    /// or 15 days after an explicit dismissal.
    var csatNextPromptAt: Date?
    /// Accepted submission permanently stops automatic prompts; manual feedback remains.
    var csatSubmittedAt: Date?

    enum Style: String, Codable, CaseIterable { case `default`, casual, formal, code, email }

    private enum CodingKeys: String, CodingKey {
        case storedBackend = "backend"
        case onDeviceRewrite, pausedCloudBackend, pausedCloudReason, hotkey, whisperModel, language, style, rewriteMode, appRewriteModes
        case autoPaste, prepareVSCodeAccessibility, copyToClipboard, clipboardCopyChoiceID, soundFeedback, launchAtLogin, loginItemMigrated, liveTranscript, showInDock, didOnboard
        case maxRecordingSeconds, cleanupModelOverride, automaticUpdates, hotkeyLearnedAt, echoInsertedText
        case firstUseDate, shareAnalytics, googleAnalyticsPreference, csatNextPromptAt, csatSubmittedAt
    }

    init() {}

    /// Only an explicit UI choice calls this; decoding never enables rewriting.
    @discardableResult
    mutating func selectRewriteBackend(_ selected: Backend, available: Bool) -> Bool {
        guard selected != .onDevice || available else { return false }
        backend = selected
        return true
    }

    /// Called only by the visible Settings toggle. Ordinary saves and migrations
    /// never mint consent, even when an old build persisted its default `true`.
    mutating func selectClipboardCopy(_ enabled: Bool) {
        copyToClipboard = enabled
        clipboardCopyChoiceID = enabled ? UUID() : nil
    }

    // Decode field-by-field so adding a new setting never fails the whole load
    // (a missing key falls back to its default instead of resetting everything).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hotkey = try c.decodeIfPresent(Hotkey.self, forKey: .hotkey) ?? .fn
        let decodedBackend = try c.decodeIfPresent(Backend.self, forKey: .storedBackend) ?? .none
        backend = decodedBackend // Also migrate the earlier development onDevice spelling.
        if decodedBackend == .none, (try? c.decode(Bool.self, forKey: .onDeviceRewrite)) == true {
            backend = .onDevice
        }
        pausedCloudBackend = backend == .none ? (try? c.decode(Backend.self, forKey: .pausedCloudBackend)) : nil
        pausedCloudReason = pausedCloudBackend == nil ? nil : (try? c.decode(String.self, forKey: .pausedCloudReason))
        whisperModel = try c.decodeIfPresent(String.self, forKey: .whisperModel) ?? "base.en"
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "en"
        style = try c.decodeIfPresent(Style.self, forKey: .style) ?? .default
        rewriteMode = (try? c.decode(RewriteMode.self, forKey: .rewriteMode)) ?? .automatic
        appRewriteModes = (try? c.decode([String: RewriteMode].self, forKey: .appRewriteModes)) ?? [:]
        autoPaste = try c.decodeIfPresent(Bool.self, forKey: .autoPaste) ?? true
        prepareVSCodeAccessibility = try c.decodeIfPresent(Bool.self, forKey: .prepareVSCodeAccessibility) ?? false
        clipboardCopyChoiceID = try? c.decode(UUID.self, forKey: .clipboardCopyChoiceID)
        copyToClipboard = clipboardCopyChoiceID != nil && (try? c.decode(Bool.self, forKey: .copyToClipboard)) == true
        soundFeedback = try c.decodeIfPresent(Bool.self, forKey: .soundFeedback) ?? true
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? true
        loginItemMigrated = try c.decodeIfPresent(Bool.self, forKey: .loginItemMigrated) ?? false
        liveTranscript = try c.decodeIfPresent(Bool.self, forKey: .liveTranscript) ?? true
        showInDock = try c.decodeIfPresent(Bool.self, forKey: .showInDock) ?? true
        didOnboard = try c.decodeIfPresent(Bool.self, forKey: .didOnboard) ?? false
        maxRecordingSeconds = try c.decodeIfPresent(Double.self, forKey: .maxRecordingSeconds) ?? 300
        cleanupModelOverride = try c.decodeIfPresent(String.self, forKey: .cleanupModelOverride) ?? ""
        automaticUpdates = try c.decodeIfPresent(Bool.self, forKey: .automaticUpdates) ?? true
        hotkeyLearnedAt = try c.decodeIfPresent(Date.self, forKey: .hotkeyLearnedAt)
        echoInsertedText = try c.decodeIfPresent(Bool.self, forKey: .echoInsertedText) ?? true
        firstUseDate = try c.decodeIfPresent(Date.self, forKey: .firstUseDate)
        shareAnalytics = try c.decodeIfPresent(Bool.self, forKey: .shareAnalytics) ?? true
        googleAnalyticsPreference = (try? c.decode(GoogleAnalyticsPreference.self, forKey: .googleAnalyticsPreference)) ?? .automatic
        csatNextPromptAt = try c.decodeIfPresent(Date.self, forKey: .csatNextPromptAt)
        csatSubmittedAt = try c.decodeIfPresent(Date.self, forKey: .csatSubmittedAt)
    }

    private static var url: URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "OpenVoiceFlow", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "settings.json")
    }

    /// Old releases omit unknown JSON keys when saving settings. Keep an
    /// explicit clipboard opt-out in a separate local file so a rollback and
    /// later update cannot silently turn automatic copying back on.
    private static var copyPreferenceURL: URL {
        url.deletingLastPathComponent().appending(path: "clipboard-copy-preference.json")
    }

    private static func savedCopyPreference() -> Bool? {
        guard let data = try? Data(contentsOf: copyPreferenceURL) else { return nil }
        return try? JSONDecoder().decode(Bool.self, from: data)
    }

    /// A separate versioned file is essential: v0.6.10 overwrites the legacy
    /// Boolean sidecar on every save. It must never be able to manufacture or
    /// overwrite this UI-only consent, including a durable OFF decision.
    private struct ClipboardCopyChoice: Codable {
        var version = 1
        let enabled: Bool
        let id: UUID?
    }

    private static var copyChoiceURL: URL {
        url.deletingLastPathComponent().appending(path: "clipboard-copy-choice.json")
    }

    private static func savedCopyChoice() -> ClipboardCopyChoice? {
        guard let data = try? Data(contentsOf: copyChoiceURL),
              let choice = try? JSONDecoder().decode(ClipboardCopyChoice.self, from: data),
              choice.version == 1, !choice.enabled || choice.id != nil else { return nil }
        return choice
    }

    /// Separate from settings.json so a denied app directory can still persist OFF.
    /// Even an unreadable or malformed marker revokes sharing.
    private static var analyticsOptOutURL: URL {
        url.deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "OpenVoiceFlow-analytics-opt-out")
    }

    private static var analyticsOptOutPresent: Bool {
        let path = analyticsOptOutURL
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: path.path)) != nil { return true }
        do { _ = try Data(contentsOf: path); return true }
        catch {
            let failure = error as NSError
            return failure.domain != NSCocoaErrorDomain || failure.code != NSFileReadNoSuchFileError
        }
    }

    private func saveCopyChoice() {
        let choice = ClipboardCopyChoice(enabled: copyToClipboard, id: clipboardCopyChoiceID)
        if let data = try? JSONEncoder().encode(choice) {
            try? data.write(to: Self.copyChoiceURL, options: [.atomic, .completeFileProtection])
        }
    }

    static func load() -> Settings {
        let file = url
        let isLink = (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) != nil
        let read = Result { try Data(contentsOf: file) }
        let isMissing: Bool
        switch read {
        case .success: isMissing = false
        case .failure(let error):
            let failure = error as NSError
            isMissing = !isLink && failure.domain == NSCocoaErrorDomain && failure.code == NSFileReadNoSuchFileError
        }
        guard !isLink, case .success(let data) = read,
              var decoded = try? JSONDecoder().decode(Settings.self, from: data)
        else {
            var defaults = Settings()
            defaults.isNewInstall = isMissing && !analyticsOptOutPresent
            if !defaults.isNewInstall {
                defaults.settingsLoadFailed = true
                defaults.shareAnalytics = false
            }
            // Missing/corrupt settings cannot revive stale consent. Preserve the
            // unreadable settings file, but invalidate any old ON marker.
            defaults.saveCopyChoice()
            return defaults
        }
        // Earlier development builds persisted a backend the shipped decoder
        // cannot read. Merely accepting it in memory does not make downgrade safe.
        let stored = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if analyticsOptOutPresent {
            decoded.shareAnalytics = false
        }
        var needsSave = stored?["backend"] as? String == Backend.onDevice.rawValue
        struct CopyValue: Decodable { let copyToClipboard: Bool? }
        let jsonCopy = (try? JSONDecoder().decode(CopyValue.self, from: data))?.copyToClipboard
        let legacyExists = FileManager.default.fileExists(atPath: copyPreferenceURL.path)
        let legacyCopy = savedCopyPreference()
        let choice = savedCopyChoice()
        let jsonChoiceExists = stored?["clipboardCopyChoiceID"] != nil
        // Any OFF or malformed sidecar wins; a legacy `true` alone is never
        // evidence of a user choice. If an older decoder drops the choice ID,
        // require a fresh opt-in: an old default-on save is indistinguishable
        // from a user choice and must not revive a stale ON marker.
        let consent = choice?.enabled == true &&
            jsonChoiceExists && decoded.clipboardCopyChoiceID == choice?.id &&
            (stored?["copyToClipboard"] == nil || jsonCopy == true) &&
            (!legacyExists || legacyCopy == true)
        decoded.copyToClipboard = consent
        decoded.clipboardCopyChoiceID = consent ? choice?.id : nil
        if jsonCopy != consent || choice?.enabled != consent || legacyCopy != consent {
            needsSave = true
        }
        if !decoded.loginItemMigrated {
            decoded.launchAtLogin = true
            decoded.loginItemMigrated = true
            needsSave = true
        }
        // 0.5.2 offered a model id that doesn't exist in the WhisperKit repo;
        // anyone who saved it was stuck failing every download. Idempotent.
        if decoded.whisperModel == "large-v3-turbo" {
            decoded.whisperModel = "large-v3-v20240930"
            needsSave = true
        }
        if needsSave { decoded.save() } // Atomic canonical backend=none + explicit local marker.
        return decoded
    }

    @discardableResult
    func save(requiringSettingsWrite: Bool = false) -> Bool {
        guard !settingsLoadFailed, let data = try? JSONEncoder().encode(self) else { return false }
        // Persist the revoke first, independently of the primary settings write.
        let optOutSaved = !shareAnalytics && (try? Data().write(to: Self.analyticsOptOutURL, options: .atomic)) != nil
        saveCopyChoice()
        if let choice = try? JSONEncoder().encode(copyToClipboard) {
            try? choice.write(to: Self.copyPreferenceURL, options: [.atomic, .completeFileProtection])
        }
        let settingsSaved = (try? data.write(to: Self.url, options: [.atomic, .completeFileProtection])) != nil
        if !shareAnalytics { return settingsSaved || (!requiringSettingsWrite && optOutSaved) }
        guard settingsSaved else { return false }
        // A previous OFF always wins until the new ON is durable and the revoke is gone.
        guard Self.analyticsOptOutPresent else { return true }
        return (try? FileManager.default.removeItem(at: Self.analyticsOptOutURL)) != nil
    }
}

/// The LLM cleanup backends (mirrors the Python app's set).
enum Backend: String, Codable, CaseIterable {
    case openrouter, openai, anthropic, groq, ollama, onDevice, none

    var needsAPIKey: Bool {
        switch self {
        case .ollama, .onDevice, .none: return false
        default: return true
        }
    }
}

/// Thin Keychain wrapper for provider API keys. Keys are stored as generic
/// passwords keyed by backend, so they never touch the settings JSON.
enum Keychain {
    private static let service = "app.openvoiceflow.apikeys"

    @discardableResult
    static func setKey(_ key: String?, for backend: Backend) -> Bool {
        setKey(key, account: backend.rawValue)
    }

    // A speech provider must never inherit the key of a text cleanup provider.
    static var routerSpeechKey: String? { key(account: "openrouter.speech") }
    static func setRouterSpeechKey(_ key: String?) -> Bool { setKey(key, account: "openrouter.speech") }
    static var museKey: String? { key(account: "meta.voice.transcribe") }
    static func setMuseKey(_ key: String?) -> Bool { setKey(key, account: "meta.voice.transcribe") }

    private static func setKey(_ key: String?, account: String) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        guard let key, !key.isEmpty else {
            let status = SecItemDelete(base as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        guard let data = key.data(using: .utf8) else { return false }
        let status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func key(for backend: Backend) -> String? { key(account: backend.rawValue) }

    private static func key(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
