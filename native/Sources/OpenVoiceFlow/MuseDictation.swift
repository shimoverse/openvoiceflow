import Combine
import Foundation

/// Controls only hotkey dictation. Meetings, onboarding and Retry use the
/// local transcriber. The consent token is captured with the key-down event.
@MainActor final class MuseDictation: ObservableObject {
    private enum Preference {
        static let consent = "museVoiceOptIn"
        static let bilingual = "museEnglishHindi"
        static let saved = "museKeySaved"
    }

    @Published private(set) var consent: UUID?
    @Published private(set) var hasKey: Bool
    @Published private(set) var checking = false
    @Published private(set) var message: String?
    @Published var bilingual: Bool {
        didSet { defaults.set(bilingual, forKey: Preference.bilingual) }
    }

    private let defaults: UserDefaults
    private let read: () -> String?
    private let write: (String?) -> Bool
    private let makeStream: @MainActor () -> MuseStream
    private var validation: MuseStream?
    private var active: (id: UUID, stream: MuseStream)?

    init(defaults: UserDefaults = .standard, read: @escaping () -> String? = { Keychain.museKey },
         write: @escaping (String?) -> Bool = Keychain.setMuseKey,
         makeStream: @escaping @MainActor () -> MuseStream = { MuseStream(socket: MetaSocket()) }) {
        self.defaults = defaults
        self.read = read
        self.write = write
        self.makeStream = makeStream
        hasKey = defaults.bool(forKey: Preference.saved)
        bilingual = defaults.bool(forKey: Preference.bilingual)
        consent = defaults.string(forKey: Preference.consent).flatMap(UUID.init(uuidString:))
    }

    /// Only an explicit button press can store a key or grant consent. The
    /// connection check sends credentials to Meta, never sample audio.
    func enable(_ draft: String) async {
        guard !Task.isCancelled, validation == nil, consent == nil else { return }
        let candidate = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let key = candidate.isEmpty ? read() : candidate, !key.isEmpty,
              !key.contains(where: \.isWhitespace) else {
            message = "Enter a Meta Model API key."
            return
        }
        let check = makeStream()
        validation = check
        checking = true
        message = "Checking your key with Meta…"
        let valid = await check.check(key: key)
        guard validation === check else { return }
        validation = nil
        checking = false
        guard !Task.isCancelled, valid else {
            message = "Couldn’t connect to Meta. Check your key, account and network. Dictation stays on this Mac."
            return
        }
        guard candidate.isEmpty || (write(key) && read() == key) else {
            message = "Keychain couldn’t save the key. Dictation stays on this Mac."
            return
        }
        hasKey = true
        defaults.set(true, forKey: Preference.saved)
        let token = UUID()
        defaults.set(token.uuidString, forKey: Preference.consent)
        consent = token
        message = nil
    }

    func disable(removeKey: Bool = false) {
        consent = nil
        defaults.removeObject(forKey: Preference.consent)
        validation?.cancel()
        validation = nil
        checking = false
        cancel()
        message = nil
        if removeKey {
            guard write(nil) else {
                message = "Meta is off. Keychain couldn’t remove the key."
                return
            }
            hasKey = false
            defaults.removeObject(forKey: Preference.saved)
        }
    }

    func cancel() {
        active?.stream.cancel()
        active = nil
    }

    func begin(id: UUID, captured: UUID?, frames: @escaping MuseStream.Frames,
               preview: @escaping (String) -> Void) -> Bool {
        cancel()
        guard let captured, captured == consent else { return false }
        guard let key = read(), !key.isEmpty else {
            disable()
            message = "Meta key unavailable. Using local transcription."
            return false
        }
        let stream = makeStream()
        active = (id, stream)
        stream.start(key: key, bilingual: bilingual, frames: frames, preview: preview)
        return true
    }

    func finish(sampleCount: Int) { active?.stream.finish(sampleCount: sampleCount) }
    func hasActiveStream(for id: UUID) -> Bool { active?.id == id }

    /// An empty or interrupted stream cannot supply final text. In particular,
    /// never submit the last partial to cleanup, paste or History.
    func finalText(for id: UUID) async -> String? {
        guard let current = active, current.id == id else { return nil }
        let text = await current.stream.result()
        guard active?.id == id, !Task.isCancelled else { return nil }
        active = nil
        message = text == nil ? "Meta didn’t return a final transcript. Using this Mac. Check your key and connection." : nil
        return text
    }
}
