import AppKit
import Foundation

/// Local, on-device feature stores ported from the Python app's modules
/// (dictionary.py, snippets.py, styles.py, profile.py, plus transcript logging
/// and stats). Everything persists as JSON in Application Support/OpenVoiceFlow
/// — the same directory Settings uses — and never leaves the machine.
///
/// Each store is an `ObservableObject` so the dashboard panes react to edits,
/// and each exposes a `promptFragment` that the cleanup call injects so the
/// very first dictation already knows your name, jargon, and corrections.

// MARK: - shared JSON persistence

enum AppSupport {
    /// Per-owner snapshot: an absent file is writable; an unreadable, changed,
    /// or failed-write file is not. Never replace an uncertain recovery copy.
    struct GuardedFile {
        let url: URL
        private var snapshot: Data?
        private(set) var failed = false

        init(url: URL) { self.url = url }

        private func readBytes() throws -> Data? {
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil {
                throw CocoaError(.fileReadUnknown)
            }
            do { return try Data(contentsOf: url) }
            catch {
                let error = error as NSError
                if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError { return nil }
                throw error
            }
        }

        mutating func load<T: Decodable>(_ type: T.Type) -> T? {
            do {
                guard let data = try readBytes() else { return nil }
                let value = try JSONDecoder().decode(type, from: data)
                snapshot = data
                return value
            } catch {
                failed = true
                return nil
            }
        }

        mutating func unchanged() -> Bool {
            guard !failed else { return false }
            do {
                if try readBytes() == snapshot { return true }
            } catch {}
            failed = true
            return false
        }

        @discardableResult mutating func save<T: Encodable>(_ value: T) -> Bool {
            guard unchanged() else { return false }
            do {
                let data = try JSONEncoder().encode(value)
                try data.write(to: url, options: [.atomic, .completeFileProtection])
                snapshot = data
                return true
            } catch {
                failed = true
                return false
            }
        }
    }

    static var dir: URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "OpenVoiceFlow", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }
}

// MARK: - Profile (profile.py)

struct Profile: Codable, Equatable {
    var name = ""
    var occupation = ""
    var industry = ""
    var workNames: [String] = []
    var homeNames: [String] = []
    var technicalTerms: [String] = []
    var communicationStyle = ""
    var additionalContext = ""

    var isEmpty: Bool {
        name.isEmpty && occupation.isEmpty && industry.isEmpty
            && workNames.isEmpty && homeNames.isEmpty && technicalTerms.isEmpty
            && communicationStyle.isEmpty && additionalContext.isEmpty
    }
}

@MainActor
final class ProfileStore: ObservableObject {
    private var file: AppSupport.GuardedFile
    var storageFailed: Bool { file.failed }
    @Published var profile: Profile { didSet { file.save(profile) } }

    init(directory: URL = AppSupport.dir) {
        var file = AppSupport.GuardedFile(url: directory.appending(path: "profile.json"))
        let loaded = file.load(Profile.self)
        self.file = file
        profile = loaded ?? Profile()
    }

    var hasProfile: Bool { !profile.isEmpty }

    /// Rich system-prompt fragment (mirrors get_profile_prompt_fragment).
    var promptFragment: String {
        guard !profile.isEmpty else { return "" }
        var lines = ["\n\nPERSONAL CONTEXT —"]

        var intro: [String] = []
        if !profile.name.isEmpty { intro.append("The user's name is \(profile.name).") }
        if !profile.occupation.isEmpty {
            intro.append(profile.industry.isEmpty
                ? "They work as a \(profile.occupation)."
                : "They work as a \(profile.occupation) (\(profile.industry) industry).")
        } else if !profile.industry.isEmpty {
            intro.append("They work in the \(profile.industry) industry.")
        }
        if !intro.isEmpty { lines.append(intro.joined(separator: " ")) }

        if !profile.workNames.isEmpty || !profile.homeNames.isEmpty {
            lines.append("Names they frequently mention:")
            if !profile.workNames.isEmpty { lines.append("  - Work: \(profile.workNames.joined(separator: ", "))") }
            if !profile.homeNames.isEmpty { lines.append("  - Home: \(profile.homeNames.joined(separator: ", "))") }
        }
        if !profile.technicalTerms.isEmpty {
            lines.append("Technical terms to spell correctly: \(profile.technicalTerms.joined(separator: ", "))")
        }
        if !profile.communicationStyle.isEmpty {
            lines.append("Communication style preference: \(profile.communicationStyle)")
        }
        if !profile.additionalContext.isEmpty {
            lines.append("Additional context: \(profile.additionalContext)")
        }
        lines.append("Always use these exact name spellings. When in doubt about a word, consider the user's industry and role for context.")
        return lines.joined(separator: "\n")
    }

    /// Names + terms to seed the dictionary (mirrors profile_to_dictionary).
    var dictionaryWords: [String] {
        var words: [String] = []
        for w in profile.workNames + profile.homeNames + profile.technicalTerms where !words.contains(w) {
            words.append(w)
        }
        for part in profile.name.split(separator: " ").map(String.init) where !part.isEmpty && !words.contains(part) {
            words.append(part)
        }
        return words
    }
}

// MARK: - Dictionary (dictionary.py)

struct DictionaryEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var word: String
    var aliases: [String] = []

    enum CodingKeys: String, CodingKey { case word, aliases }
}

@MainActor
final class DictionaryStore: ObservableObject {
    private var file: AppSupport.GuardedFile
    var storageFailed: Bool { file.failed }
    @Published private(set) var entries: [DictionaryEntry] { didSet { file.save(entries) } }

    init(directory: URL = AppSupport.dir) {
        var file = AppSupport.GuardedFile(url: directory.appending(path: "dictionary.json"))
        let loaded = file.load([DictionaryEntry].self)
        self.file = file
        entries = loaded ?? []
    }

    func add(word: String, aliases: [String] = []) {
        let word = word.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return }
        if let i = entries.firstIndex(where: { $0.word.lowercased() == word.lowercased() }) {
            entries[i].aliases = Array(Set(entries[i].aliases + aliases)).sorted()
        } else {
            entries.append(DictionaryEntry(word: word, aliases: aliases))
        }
    }

    func remove(_ entry: DictionaryEntry) { entries.removeAll { $0.id == entry.id } }

    /// Seed from the profile without clobbering user edits.
    func seed(with words: [String]) {
        for w in words where !entries.contains(where: { $0.word.lowercased() == w.lowercased() }) {
            entries.append(DictionaryEntry(word: w))
        }
    }

    var promptFragment: String {
        guard !entries.isEmpty else { return "" }
        let lines = entries.map { e -> String in
            e.aliases.isEmpty
                ? "  - \"\(e.word)\""
                : "  - \"\(e.word)\" (may be misheard as: \(e.aliases.joined(separator: ", ")))"
        }
        return "\n\nIMPORTANT — Personal dictionary. Always use these exact spellings:\n" + lines.joined(separator: "\n")
    }
}

// MARK: - Snippets (snippets.py)

struct Snippet: Codable, Identifiable, Equatable {
    var id = UUID()
    var trigger: String
    var expansion: String

    enum CodingKeys: String, CodingKey { case trigger, expansion }
}

@MainActor
final class SnippetStore: ObservableObject {
    private var file: AppSupport.GuardedFile
    var storageFailed: Bool { file.failed }
    @Published private(set) var snippets: [Snippet] { didSet { file.save(snippets) } }

    init(directory: URL = AppSupport.dir) {
        var file = AppSupport.GuardedFile(url: directory.appending(path: "snippets.json"))
        let loaded = file.load([Snippet].self)
        self.file = file
        snippets = loaded ?? []
    }

    func add(trigger: String, expansion: String) {
        let key = trigger.lowercased().trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return }
        if let i = snippets.firstIndex(where: { $0.trigger == key }) {
            snippets[i].expansion = expansion
        } else {
            snippets.append(Snippet(trigger: key, expansion: expansion))
        }
    }

    func remove(_ snippet: Snippet) { snippets.removeAll { $0.id == snippet.id } }

    /// Exact, or trigger followed by a word break (mirrors match_snippet).
    func match(_ text: String) -> String? {
        guard !snippets.isEmpty else { return nil }
        let normalized = text.lowercased().trimmingCharacters(in: .whitespaces)
        // Select the longest whole trigger in one pass, without sorting the
        // entire dictionary on every dictation.
        var best: Snippet?
        var length = 0
        for snippet in snippets where normalized.hasPrefix(snippet.trigger) {
            if snippet.trigger == normalized { return snippet.expansion }
            let count = snippet.trigger.count
            guard count > length, let next = normalized.dropFirst(count).first,
                  !next.isLetter, !next.isNumber else { continue }
            best = snippet
            length = count
        }
        return best?.expansion
    }
}

// MARK: - Per-app styles (styles.py + config default map)

@MainActor
final class StyleStore: ObservableObject {
    private var file: AppSupport.GuardedFile
    var storageFailed: Bool { file.failed }
    /// App display name → style id. Seeded with the Python defaults; editable.
    @Published var map: [String: String] { didSet { file.save(map) } }

    init(directory: URL = AppSupport.dir) {
        var file = AppSupport.GuardedFile(url: directory.appending(path: "styles.json"))
        let loaded = file.load([String: String].self)
        self.file = file
        map = loaded ?? Self.defaults
    }

    static let defaults: [String: String] = [
        "Visual Studio Code": "code", "Xcode": "code", "PyCharm": "code", "Zed": "code", "Terminal": "code",
        "iTerm2": "code", "Sublime Text": "code", "Nova": "code",
        "Mail": "email", "Gmail": "email", "Outlook": "email", "Superhuman": "email",
        "Slack": "casual", "Discord": "casual", "Messages": "casual", "WhatsApp": "casual",
        "Telegram": "casual", "Signal": "casual",
        "Microsoft Word": "default", "Pages": "default", "Notion": "default",
        "Safari": "default", "Google Chrome": "default",
    ]

    /// The style for the app the user is dictating into (frontmost app).
    func styleForFrontmostApp(fallback: Settings.Style) -> Settings.Style {
        guard let app = NSWorkspace.shared.frontmostApplication?.localizedName,
              let id = map[app],
              let style = Settings.Style(rawValue: id) else { return fallback }
        return style
    }
}

// MARK: - History + stats (log_transcript + stats)

struct HistoryEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var timestamp: Date
    var app: String
    var text: String
    var words: Int
    // Optional so older history files load without migration.
    var favorite: Bool? = nil
    // Only set for missed pastes. Older entries already counted as delivered.
    var awaitingDelivery: Bool? = nil
    // Local outcome of the original automatic insertion. A later manual Copy
    // completes the take for counting purposes but cannot confirm that edit.
    var pasteIssue: String? = nil
}

@MainActor
final class HistoryStore: ObservableObject {
    private let directory: URL
    private var firstFile: AppSupport.GuardedFile
    private var statsFile: AppSupport.GuardedFile
    private var appStatsFile: AppSupport.GuardedFile
    var storageFailed: Bool { firstFile.failed || statsFile.failed || appStatsFile.failed }
    /// Never write history.json when an existing file could not be decoded/read.
    @Published private(set) var historyLoadFailed: Bool
    @Published private(set) var historyWriteFailed = false
    private var pendingEntries: [HistoryEntry]
    private let pendingLoadFailed: Bool
    private var mainSnapshot: Data?
    private var pendingSnapshot: Data?
    @Published private(set) var entries: [HistoryEntry]
    /// Persisted daily word totals keyed by yyyy-MM-dd (for the week chart + streak).
    @Published private(set) var dailyWords: [String: Int] { didSet { statsFile.save(dailyWords) } }
    /// Persisted running word totals keyed by app name (for the per-app
    /// breakdown). Kept separately from `entries` because `entries` is capped at
    /// `maxEntries`; this counter isn't capped, so it keeps accumulating past
    /// that. Note the initial seed can only cover the entries still on disk (see
    /// init) — a pre-existing heavy user's discarded takes aren't recoverable, so
    /// the breakdown is framed as a distribution, not a complete all-time total.
    @Published private(set) var appWords: [String: Int] { didSet { appStatsFile.save(appWords) } }

    /// The very first dictation, kept **outside** history.json so "Delete
    /// history…" can offer to keep it. It is the one entry a user might want to
    /// hold on to after clearing everything else.
    @Published private(set) var firstEntry: HistoryEntry? { didSet { firstFile.save(firstEntry) } }

    private static let maxEntries = 500

    /// A missing file is an empty store. Every other read or decode error must
    /// keep the file protected, including permission errors where fileExists
    /// can misleadingly return false.
    private static func readHistory(at url: URL) -> (entries: [HistoryEntry], failed: Bool, exists: Bool, data: Data?) {
        // Data(contentsOf:) reports Cocoa 260 for a dangling symlink too.
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil {
            return ([], true, true, nil)
        }
        do {
            let data = try Data(contentsOf: url)
            return (try JSONDecoder().decode([HistoryEntry].self, from: data), false, true, data)
        } catch {
            let failure = error as NSError
            if failure.domain == NSCocoaErrorDomain && failure.code == NSFileReadNoSuchFileError {
                return ([], false, false, nil)
            }
            return ([], true, true, nil)
        }
    }

    private func mainIsUnchanged() -> Bool {
        if historyLoadFailed { return false }
        let current = Self.readHistory(at: directory.appending(path: "history.json"))
        if current.failed || current.data != mainSnapshot {
            historyLoadFailed = true
            return false
        }
        return true
    }

    @discardableResult private func writeHistory(_ newEntries: [HistoryEntry], pending: Bool) -> Bool {
        let name = pending ? "history-pending.json" : "history.json"
        let current = Self.readHistory(at: directory.appending(path: name))
        if current.failed || current.data != (pending ? pendingSnapshot : mainSnapshot) || (pending && pendingLoadFailed) {
            historyWriteFailed = true
            if !pending { historyLoadFailed = true }
            return false
        }
        do {
            let data = try JSONEncoder().encode(newEntries)
            try data.write(to: directory.appending(path: name), options: [.atomic, .completeFileProtection])
            if pending { pendingSnapshot = data } else { mainSnapshot = data }
            return true
        } catch {
            historyWriteFailed = true
            return false
        }
    }

    init(directory: URL = AppSupport.dir) {
        self.directory = directory
        let loaded = Self.readHistory(at: directory.appending(path: "history.json"))
        let pending = Self.readHistory(at: directory.appending(path: "history-pending.json"))
        pendingLoadFailed = pending.failed
        historyLoadFailed = loaded.failed || pending.exists
        pendingEntries = pending.entries
        mainSnapshot = loaded.data
        pendingSnapshot = pending.data
        let loadedEntries = loaded.entries
        entries = pending.entries + loadedEntries
        var firstFile = AppSupport.GuardedFile(url: directory.appending(path: "first_entry.json"))
        let storedFirst: HistoryEntry? = firstFile.load(HistoryEntry?.self) ?? nil
        self.firstFile = firstFile
        let hasFirstFile = FileManager.default.fileExists(atPath: firstFile.url.path)
        let resolvedFirst = hasFirstFile ? storedFirst : loadedEntries.last
        firstEntry = resolvedFirst
        var statsFile = AppSupport.GuardedFile(url: directory.appending(path: "stats.json"))
        let savedStats = statsFile.load([String: Int].self)
        self.statsFile = statsFile
        dailyWords = savedStats ?? [:]
        // Seed the per-app totals from whatever recent history is still on disk
        // (entries are capped at maxEntries, so an existing heavy user's older
        // takes can't be recovered) so the breakdown isn't empty on first run;
        // from then on it accumulates exactly, take by take.
        var appStatsFile = AppSupport.GuardedFile(url: directory.appending(path: "app_stats.json"))
        let savedAppStats = appStatsFile.load([String: Int].self)
        self.appStatsFile = appStatsFile
        if let saved = savedAppStats {
            appWords = saved
        } else {
            let seeded = loadedEntries.reduce(into: [String: Int]()) { $0[$1.app, default: 0] += $1.words }
            appWords = seeded
            if !seeded.isEmpty { self.appStatsFile.save(seeded) }
        }
        // Property observers don't run during init, so the entry migrated out of
        // history.json above would never reach disk on its own — and that
        // quietly breaks the promise the delete dialog makes. Two ways it goes
        // wrong: the next launch re-derives from a history.json whose oldest
        // entry has since rotated past the 500 cap, so the "permanent" first
        // dictation changes; or the user picks "Delete, keep my first words",
        // which empties history and leaves nothing to re-derive from at all.
        // Write it explicitly, from the local rather than the property — reading
        // `firstEntry` back before every stored property is initialized doesn't
        // compile.
        if !hasFirstFile, let migrated = resolvedFirst {
            self.firstFile.save(migrated)
        }
    }

    @discardableResult func record(app: String, text: String, words: Int, now: Date = Date(), id: UUID = UUID(),
                delivered: Bool = true) -> Bool {
        var entry = HistoryEntry(id: id, timestamp: now, app: app, text: text, words: words)
        if firstEntry == nil { firstEntry = entry }
        if !delivered { entry.awaitingDelivery = true }
        let usePending = !mainIsUnchanged()
        var updated = entries
        updated.insert(entry, at: 0)
        if !usePending {
            while updated.count > Self.maxEntries {
                // Reserve space for the newest result even at the cap.
                let index = updated.lastIndex { $0.favorite != true } ?? updated.count - 1
                updated.remove(at: index == 0 ? updated.count - 1 : index)
            }
        }
        let saved: Bool
        if !usePending && writeHistory(updated, pending: false) {
            saved = true
        } else {
            pendingEntries.insert(entry, at: 0)
            saved = writeHistory(pendingEntries, pending: true)
        }
        entries = updated
        dailyWords[Self.key(now), default: 0] += words
        appWords[app, default: 0] += words
        return saved
    }

    /// Consume the first successful delivery once, even if Copy happens after relaunch.
    /// A read-only history must never be overwritten just to update a counter.
    func acknowledgeDelivery(_ id: UUID) -> String? {
        guard let index = entries.firstIndex(where: { $0.id == id }),
              entries[index].awaitingDelivery == true else { return nil }
        guard updateDelivery(at: index, change: { $0.awaitingDelivery = nil }) else { return nil }
        return entries[index].text
    }

    func notePasteIssue(_ reason: String, for id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        updateDelivery(at: index) { $0.pasteIssue = reason }
    }

    @discardableResult
    private func updateDelivery(at index: Int, change: (inout HistoryEntry) -> Void) -> Bool {
        let id = entries[index].id
        if let pendingIndex = pendingEntries.firstIndex(where: { $0.id == id }) {
            var updated = pendingEntries
            change(&updated[pendingIndex])
            guard writeHistory(updated, pending: true) else { return false }
            pendingEntries = updated
            entries[index] = updated[pendingIndex]
        } else {
            guard !historyLoadFailed else { return false }
            var updated = entries
            change(&updated[index])
            guard writeHistory(updated, pending: false) else { return false }
            entries = updated
        }
        return true
    }

    func matching(_ query: String, favoritesOnly: Bool) -> [HistoryEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty && !favoritesOnly { return entries }
        return entries.filter {
            (!favoritesOnly || $0.favorite == true) && (term.isEmpty ||
                $0.text.localizedStandardContains(term) || $0.app.localizedStandardContains(term))
        }
    }

    /// The aggregate counters measure speech at dictation time. Editing a
    /// transcript never adds a second take or rewrites past activity.
    @discardableResult
    func revise(_ original: HistoryEntry, text: String? = nil, favorite: Bool? = nil, delete: Bool = false) -> Bool {
        guard !historyLoadFailed, !historyWriteFailed, !storageFailed, mainIsUnchanged(),
              let index = entries.firstIndex(of: original), firstFile.unchanged() else { return false }
        var updated = entries
        if delete {
            updated.remove(at: index)
        } else {
            if let text {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return false }
                updated[index].text = trimmed
                updated[index].words = trimmed.split(whereSeparator: \.isWhitespace).count
            }
            if let favorite {
                guard !favorite || entries.filter({ $0.favorite == true }).count < Self.maxEntries - 1 else { return false }
                updated[index].favorite = favorite
            }
        }
        guard writeHistory(updated, pending: false) else { return false }
        entries = updated
        if firstEntry?.id == original.id { firstEntry = delete ? nil : updated[index] }
        return !firstFile.failed
    }

    var onDailyWordsCleared: (() -> Void)?

    /// Clear the log. `keepingFirst` is asked at deletion time — the first-words
    /// card on Home is the only thing a user is likely to miss.
    func clearAll(keepingFirst: Bool = true) {
        guard !historyLoadFailed && !historyWriteFailed else { return } // Don't erase an uncertain history.
        guard firstFile.unchanged(), statsFile.unchanged(), appStatsFile.unchanged() else { return }
        guard mainIsUnchanged(), writeHistory([], pending: false) else { return }
        entries = []
        dailyWords = [:]
        if !statsFile.failed { onDailyWordsCleared?() }
        appWords = [:]
        if !keepingFirst { firstEntry = nil }
    }

    // MARK: minutes
    //
    // Words are the app's unit; nobody wants more words. Minutes returned is
    // the thing worth counting, at the same 40 wpm divisor "time back" uses so
    // the two figures can never disagree.
    //
    // This is typing time avoided — how long the same words would have taken to
    // type — not a net saving. Dictating them took real time too, and nothing
    // here subtracts it. Every surface therefore says "time back", never
    // "saved"; onboarding shows both numbers side by side rather than the
    // difference. The wire field and column stay `minutesSaved`/`minutes_saved`
    // for compatibility with already-shipped clients.
    static let wordsPerMinute = 40.0

    static func minutes(fromWords words: Int) -> Int {
        Int((Double(words) / wordsPerMinute).rounded())
    }

    /// Last 7 days in minutes, oldest first.
    var minutesLastWeek: [Int] { lastWeek.map { Self.minutes(fromWords: $0) } }

    /// Total minutes returned, ever.
    var totalMinutes: Int { Self.minutes(fromWords: totalWords) }

    /// Word totals per app (a running count, seeded from recent history),
    /// largest first, each with its share of the total. Powers the "Where you
    /// dictate" breakdown. Empty until there is at least one recorded word.
    var appDistribution: [(app: String, words: Int, fraction: Double)] {
        let total = appWords.values.reduce(0, +)
        guard total > 0 else { return [] }
        return appWords
            .map { (app: $0.key, words: $0.value, fraction: Double($0.value) / Double(total)) }
            .sorted { $0.words > $1.words }
    }

    // Stats derived from dailyWords.
    var wordsToday: Int { dailyWords[Self.key(Date())] ?? 0 }
    var totalWords: Int { dailyWords.values.reduce(0, +) }

    /// Consecutive days up to today with at least one word.
    var streak: Int { Self.streak(in: dailyWords) }

    static func streak(in days: [String: Int]) -> Int {
        var count = 0
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        var day = Date()
        while (days[formatter.string(from: day)] ?? 0) > 0 {
            count += 1
            day = Calendar.current.date(byAdding: .day, value: -1, to: day)!
        }
        return count
    }

    /// Last 7 days Mon…Sun-style, oldest first, for the Home chart.
    var lastWeek: [Int] {
        (0..<7).reversed().map { offset in
            let day = Calendar.current.date(byAdding: .day, value: -offset, to: Date())!
            return dailyWords[Self.key(day)] ?? 0
        }
    }

    /// The earliest day anything was ever dictated, or nil if nothing was.
    ///
    /// Read off `dailyWords` rather than `entries`: the daily totals are keyed
    /// by day and never pruned, while the entry log is capped at `maxEntries`.
    /// The keys are `yyyy-MM-dd`, so lexicographic order is chronological.
    var firstDictationDay: Date? {
        dailyWords.keys.min().flatMap(Self.date(fromKey:))
    }

    private static func key(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    private static func date(fromKey key: String) -> Date? {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: key)
    }
}
