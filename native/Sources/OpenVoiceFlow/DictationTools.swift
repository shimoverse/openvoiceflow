import Foundation
import Combine

@MainActor final class DictationTools: ObservableObject {
    struct Measurement {
        let provider: String
        let waitMS: Int
        let speechMS: Int
        let wpm: Int
        let cost: Double
    }

    @Published private(set) var metrics: [Measurement] = []
    @Published private(set) var rules: [Correction]
    @Published private(set) var storageFailed: Bool
    private var corrections: AppSupport.GuardedFile
    @Published var formatting: Bool { didSet { prefs.set(formatting, forKey:"smartFormatting") } }
    @Published var mixed: Bool { didSet { prefs.set(mixed, forKey:"mixedEnglishHindi") } }
    private let prefs: UserDefaults
    private var release = Date()
    private var audioSeconds = 0.0
    private var speechMS = 0

    init(directory: URL = AppSupport.dir, prefs: UserDefaults = .standard) {
        self.prefs = prefs
        var file = AppSupport.GuardedFile(url: directory.appendingPathComponent("local-corrections.json"))
        rules = file.load([Correction].self) ?? []
        storageFailed = file.failed
        corrections = file
        formatting = prefs.bool(forKey:"smartFormatting")
        mixed = prefs.bool(forKey:"mixedEnglishHindi")
    }

    @discardableResult private func save(_ items:[Correction]) -> Bool {
        guard corrections.save(items) else { storageFailed = true; return false }
        rules = items
        return true
    }
    func learn(_ rule: Correction) -> Bool {
        let item = Correction(heard:rule.heard.trimmingCharacters(in:.whitespacesAndNewlines),
                              replacement:rule.replacement.trimmingCharacters(in:.whitespacesAndNewlines))
        guard !item.heard.isEmpty, !item.replacement.isEmpty, item.heard != item.replacement else { return false }
        return save([item] + rules.filter { $0.id != item.id })
    }
    func remove(_ rule: Correction) { save(rules.filter { $0.id != rule.id }) }

    func start(seconds: Double) {
        release = Date()
        audioSeconds = seconds
        speechMS = 0
    }
    private var elapsed: Int { max(0,Int(Date().timeIntervalSince(release) * 1000)) }
    func recognized() { speechMS = elapsed }

    func finish(text: String, provider: String, cloud: Bool) {
        let words = text.split(whereSeparator:\.isWhitespace).count
        let wpm = Int(Double(words) * 60 / max(0.5,audioSeconds))
        if metrics.count >= 100 { metrics.removeFirst() }
        metrics.append(Measurement(provider:provider, waitMS:elapsed, speechMS:speechMS,
                                   wpm:wpm, cost:cloud ? audioSeconds * 0.18 / 3600 : 0))
    }
    func clearMetrics() { metrics.removeAll() }

    func transform(_ text: String) -> String {
        let formatted = formatting ? SpeechFormatting.apply(text) : text
        return Correction.apply(rules, to: formatted)
    }
}