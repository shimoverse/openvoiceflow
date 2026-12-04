import Foundation
import Security

/// User-visible preferences (no secrets). Persisted as JSON in Application
/// Support. API keys live in the Keychain (see `Keychain`), never on disk.
struct Settings: Codable, Equatable {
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
    var copyToClipboard: Bool = true
    var soundFeedback: Bool = true
    /// Registered via SMAppService at launch and from the Settings toggle. A
    /// menu-bar utility that vanishes on reboot reads as broken, so this
    /// defaults on; macOS posts its own "added as a login item" notice.
    var launchAtLogin: Bool = true
    /// One-time flip for installs that predate the login-item UI: their stored
    /// `false` was a silent default nobody chose, not a decision to honor.
    var loginItemMigrated: Bool = false
    /// Words appear in the HUD as they're spoken — proof of hearing, live.
    /// Costs a re-transcription pass every 300 ms while the key is held.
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
    /// Earliest automatic satisfaction card display: 24 hours after display
    /// or 15 days after an explicit dismissal.
    var csatNextPromptAt: Date?
    /// Accepted submission permanently stops automatic prompts; manual feedback remains.
    var csatSubmittedAt: Date?

    enum Style: String, Codable, CaseIterable { case `default`, casual, formal, code, email }

    private enum CodingKeys: String, CodingKey {
        case storedBackend = "backend"
        case onDeviceRewrite, pausedCloudBackend, pausedCloudReason, hotkey, whisperModel, language, style, rewriteMode, appRewriteModes
        case autoPaste, prepareVSCodeAccessibility, copyToClipboard, soundFeedback, launchAtLogin, loginItemMigrated, liveTranscript, showInDock, didOnboard
        case maxRecordingSeconds, cleanupModelOverride, automaticUpdates, hotkeyLearnedAt, echoInsertedText
        case firstUseDate, shareAnalytics, csatNextPromptAt, csatSubmittedAt
    }

    init() {}

    /// Only an explicit UI choice calls this; decoding never enables rewriting.
    @discardableResult
    mutating func selectRewriteBackend(_ selected: Backend, available: Bool) -> Bool {
        guard selected != .onDevice || available else { return false }
        backend = selected
        return true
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
        copyToClipboard = try c.decodeIfPresent(Bool.self, forKey: .copyToClipboard) ?? true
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

    static func load() -> Settings {
        guard let data = try? Data(contentsOf: url),
              var decoded = try? JSONDecoder().decode(Settings.self, from: data)
        else {
            var defaults = Settings()
            if let saved = savedCopyPreference() { defaults.copyToClipboard = saved }
            return defaults
        }
        // Earlier development builds persisted a backend the shipped decoder
        // cannot read. Merely accepting it in memory does not make downgrade safe.
        let stored = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        var needsSave = stored?["backend"] as? String == Backend.onDevice.rawValue
        let jsonCopy = stored?["copyToClipboard"] as? Bool
        let sidecarCopy = savedCopyPreference()
        // False wins: a failed sidecar write must not override an explicit
        // off choice in settings.json, and an old build stripping that key
        // must not override the preserved opt-out in the sidecar.
        if jsonCopy == false || sidecarCopy == false {
            decoded.copyToClipboard = false
            if jsonCopy != false || sidecarCopy != false { needsSave = true }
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

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        if let choice = try? JSONEncoder().encode(copyToClipboard) {
            try? choice.write(to: Self.copyPreferenceURL, options: [.atomic, .completeFileProtection])
        }
        try? data.write(to: Self.url, options: [.atomic, .completeFileProtection])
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
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: backend.rawValue,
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

    static func key(for backend: Backend) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: backend.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
