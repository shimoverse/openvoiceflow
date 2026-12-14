import Foundation

enum LocalModel: String, CaseIterable, Identifiable {
    case turbo = "large-v3-v20240930"
    case large = "large-v3"
    case parakeet = "parakeet-v3"
    case qwen = "qwen3-asr-1.7b"
    case tara, small, medium, tiny, whistle

    var id: String { rawValue }
    var usesMLX: Bool { self == .parakeet || self == .qwen || self == .tara }
    var showsLivePreview: Bool { self == .parakeet || (!usesMLX && self != .whistle) }
    var needsPreparation: Bool { usesMLX || self == .large }
    var available: Bool {
        #if arch(arm64)
        return !usesMLX || FileManager.default.isExecutableFile(atPath: Self.helper.path)
        #else
        return !usesMLX && self != .whistle
        #endif
    }
    static var helper: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/LocalSpeech.app/Contents/MacOS/LocalSpeech")
    }
    var name: String {
        switch self {
        case .turbo: return "Whisper Large v3 Turbo"
        case .large: return "Whisper Large v3"
        case .parakeet: return "NVIDIA Parakeet V3"
        case .qwen: return "Qwen3-ASR 1.7B"
        case .tara: return "Trelis Tara"
        case .small: return "Whisper Small"
        case .medium: return "Whisper Medium"
        case .tiny: return "Whisper Tiny"
        case .whistle: return "Whistle (Beta)"
        }
    }
    var size: String {
        switch self {
        case .turbo: return "1.6 GB"
        case .large: return "3.1 GB"
        case .parakeet: return "2.5 GB"
        case .qwen: return "1.6 GB"
        case .tara: return "1.7 GB"
        case .tiny: return "39 MB"
        case .small: return "466 MB"
        case .medium: return "1.5 GB"
        case .whistle: return "Separate download"
        }
    }
    var guidance: String {
        switch self {
        case .turbo: return "Live previews and broader language support, including Hindi and Hinglish."
        case .large: return "Try the full model for difficult recordings or words Turbo misses. Allow more time and memory."
        case .parakeet: return "Recommended for fast dictation in English and 24 other languages. Live previews while you speak. No Hindi or Hinglish."
        case .qwen: return "Try Qwen for multilingual dictation, including English, Hindi, Cantonese and Arabic."
        case .tara: return "Recommended for Hindi or Hinglish. Turn on English + Hindi to mix both within a sentence."
        case .tiny: return "For quick tests or limited storage. Expect more mistakes."
        case .small: return "Recommended for Intel Macs or limited storage. A light everyday option."
        case .medium: return "A middle ground when Small misses words and Large takes too long."
        case .whistle: return "Experimental option for seven languages on Apple silicon."
        }
    }
    // nil uses the app's existing 99-language Whisper list. Parakeet detects
    // automatically. The other codes also drive the recognizer's language hint.
    var codes: [String]? {
        switch self {
        case .parakeet: return ["bg","hr","cs","da","nl","en","et","fi","fr","de","el","hu","it","lv","lt","mt","pl","pt","ro","ru","sk","sl","es","sv","uk"]
        case .qwen: return ["zh","en","yue","ar","de","fr","es","pt","id","it","ko","ru","th","vi","ja","tr","hi","ms","nl","sv","da","fi","pl","cs","tl","fa","el","hu","mk","ro"]
        case .tara: return ["en","hi"]
        case .whistle: return ["en","fr","de","es","it","pl","nl"]
        default: return nil
        }
    }
    var languages: String {
        switch self {
        case .parakeet: return "25 languages · automatic"
        case .tara: return "English, Hindi & Hinglish"
        case .qwen: return "30 languages · includes Hindi"
        case .whistle: return "7 languages"
        default: return "99 languages · includes Hindi"
        }
    }
    func supports(_ language: String) -> Bool { codes?.contains(language) ?? true }
    static func allowsMixed(_ id: String) -> Bool {
        guard let model = Self(rawValue: id) else { return !id.hasSuffix(".en") }
        return model.supports("hi") && model.supports("en")
    }
    static func displayName(_ code: String) -> String {
        if code == "tl" { return "Filipino" }
        if code == "yue" { return "Cantonese" }
        return Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
    }
}

/// First-install recommendation only. A saved choice, including an interrupted
/// setup, is the authority on every subsequent launch.
enum OnboardingModelPolicy {
    // Leave space for a temporary copy while verifying the 2.5 GB model.
    private static let parakeetMinimum: Int64 = 6_000_000_000

    static var freeBytes: Int64 {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return (try? home.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]
        ))?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    static var hasParakeetSpace: Bool { freeBytes >= parakeetMinimum }

    static func recommended(language: String, mixed: Bool) -> LocalModel {
        #if arch(arm64)
        return recommended(appleSilicon: true, helperAvailable: LocalModel.parakeet.available,
                           availableBytes: freeBytes, language: language, mixed: mixed)
        #else
        return .small
        #endif
    }

    static func recommended(appleSilicon: Bool, helperAvailable: Bool,
                            availableBytes: Int64, language: String, mixed: Bool) -> LocalModel {
        guard appleSilicon else { return .small }
        if helperAvailable, availableBytes >= parakeetMinimum, !mixed,
           LocalModel.parakeet.supports(language) {
            return .parakeet
        }
        return availableBytes >= 5_000_000_000 ? .turbo : .small
    }
}
