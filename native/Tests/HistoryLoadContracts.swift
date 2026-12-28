import Foundation

// FeatureStores.swift references Settings.Style in the unrelated StyleStore.
struct Settings {
    enum Style: String { case `default`, code, email, casual }
}

@main @MainActor struct HistoryLoadContracts {
    static func main() throws {
        if let selected = ProcessInfo.processInfo.environment["OVF_HISTORY_CASE"] {
            switch selected {
            case "changed-main": try changedMain()
            case "dangling-link": try danglingLink()
            case "failed-clear": try failedClear()
            case "changed-pending": try changedPending()
            default: fatalError("Unknown history case: \(selected)")
            }
            return
        }
        let directory = FileManager.default.temporaryDirectory.appending(path: "ovf-history-contract-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let historyURL = directory.appending(path: "history.json")
        let pendingURL = directory.appending(path: "history-pending.json")
        let malformed = Data("not-json-synthetic".utf8)
        try malformed.write(to: historyURL)

        let store = HistoryStore(directory: directory)
        precondition(store.historyLoadFailed, "malformed existing history must be distinguishable from empty")
        precondition(store.entries.isEmpty)
        store.record(app: "Synthetic Editor", text: "synthetic new take", words: 3)
        let afterRecord = try Data(contentsOf: historyURL)
        precondition(afterRecord == malformed, "record must not overwrite malformed history")
        precondition(FileManager.default.fileExists(atPath: pendingURL.path), "new takes should persist separately")
        let restarted = HistoryStore(directory: directory)
        precondition(restarted.historyLoadFailed)
        precondition(restarted.entries.count == 1)
        precondition(restarted.entries[0].text == "synthetic new take")
        restarted.record(app: "Synthetic Editor", text: "second synthetic take", words: 3)
        let twiceRestarted = HistoryStore(directory: directory)
        precondition(twiceRestarted.entries.map(\.text) == ["second synthetic take", "synthetic new take"])
        restarted.clearAll(keepingFirst: false)
        let afterClear = try Data(contentsOf: historyURL)
        let pendingAfterClear = try JSONDecoder().decode([HistoryEntry].self, from: Data(contentsOf: pendingURL))
        precondition(afterClear == malformed, "clear must not overwrite unreadable history")
        precondition(pendingAfterClear.count == 2,
                     "clear must not erase pending takes when history cannot load")
        print("Malformed history preserved across record, restart, and clear; pending take persisted")

        // A genuinely absent file is an empty history, not a load error.
        let fresh = directory.appending(path: "fresh")
        try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)
        let empty = HistoryStore(directory: fresh)
        precondition(!empty.historyLoadFailed && empty.entries.isEmpty)
        empty.record(app: "Synthetic Editor", text: "fresh take", words: 2)
        let freshEntries = try JSONDecoder().decode([HistoryEntry].self,
                     from: Data(contentsOf: fresh.appending(path: "history.json")))
        precondition(freshEntries.count == 1)
        print("Missing history starts empty and records normally")

        let missed = UUID()
        empty.record(app: "Synthetic Editor", text: "Missed paste", words: 2, id: missed, delivered: false)
        empty.notePasteIssue("caretMismatch", for: missed)
        let afterUpdate = HistoryStore(directory: fresh)
        precondition(afterUpdate.entries.first?.pasteIssue == "caretMismatch")
        precondition(afterUpdate.acknowledgeDelivery(freshEntries[0].id) == nil)
        precondition(afterUpdate.acknowledgeDelivery(missed) == "Missed paste")
        precondition(afterUpdate.acknowledgeDelivery(missed) == nil)
        let afterCopy = HistoryStore(directory: fresh)
        precondition(afterCopy.entries.count == 2 && afterCopy.acknowledgeDelivery(missed) == nil)
        precondition(afterCopy.entries.first?.pasteIssue == "caretMismatch")
        precondition(afterCopy.entries.first?.awaitingDelivery == nil && afterCopy.entries.last?.pasteIssue == nil)
        print("Recovery counts once and retains the original paste issue across restart")

        let valid = directory.appending(path: "valid")
        try FileManager.default.createDirectory(at: valid, withIntermediateDirectories: true)
        let existing = HistoryEntry(timestamp: Date(timeIntervalSince1970: 1_700_000_000),
                                    app: "Synthetic Editor", text: "older synthetic take", words: 3)
        try JSONEncoder().encode([existing]).write(to: valid.appending(path: "history.json"))
        let loaded = HistoryStore(directory: valid)
        precondition(!loaded.historyLoadFailed && loaded.entries == [existing])
        loaded.record(app: "Synthetic Editor", text: "new synthetic take", words: 3)
        let validEntries = try JSONDecoder().decode([HistoryEntry].self,
            from: Data(contentsOf: valid.appending(path: "history.json")))
        precondition(validEntries.count == 2 && validEntries[1] == existing)
        print("Valid history loads and appends without losing earlier takes")

        // Even if the original file later becomes readable, a pending sidecar
        // must remain loaded and must not be dropped by subsequent writes.
        let recoveredMain = try Data(contentsOf: valid.appending(path: "history.json"))
        try recoveredMain.write(to: historyURL)
        let awaitingMerge = HistoryStore(directory: directory)
        precondition(awaitingMerge.historyLoadFailed && awaitingMerge.entries.count == 4)
        awaitingMerge.record(app: "Synthetic Editor", text: "third synthetic take", words: 3)
        let unchangedMain = try Data(contentsOf: historyURL)
        precondition(unchangedMain == recoveredMain)
        precondition(HistoryStore(directory: directory).entries.count == 5)
        print("Readable original plus pending sidecar remain distinct and durable")

        let unreadable = directory.appending(path: "unreadable")
        try FileManager.default.createDirectory(at: unreadable, withIntermediateDirectories: true)
        let unreadableHistory = unreadable.appending(path: "history.json")
        try FileManager.default.createDirectory(at: unreadableHistory, withIntermediateDirectories: false)
        let unavailable = HistoryStore(directory: unreadable)
        precondition(unavailable.historyLoadFailed)
        unavailable.record(app: "Synthetic Editor", text: "separate synthetic take", words: 3)
        let existingType = try FileManager.default.attributesOfItem(atPath: unreadableHistory.path)[.type] as? FileAttributeType
        precondition(existingType == .typeDirectory)
        print("Unreadable existing history path preserved")

        let badPending = directory.appending(path: "bad-pending")
        try FileManager.default.createDirectory(at: badPending, withIntermediateDirectories: true)
        try malformed.write(to: badPending.appending(path: "history-pending.json"))
        let blocked = HistoryStore(directory: badPending)
        precondition(blocked.historyLoadFailed)
        blocked.record(app: "Synthetic Editor", text: "unsaved synthetic take", words: 3)
        let pendingBytes = try Data(contentsOf: badPending.appending(path: "history-pending.json"))
        precondition(pendingBytes == malformed && blocked.historyWriteFailed,
                     "unreadable pending file must not be overwritten or claim the new take saved")
        print("Malformed pending file preserved and unsaved-take warning exposed")
        let sibling = directory.appending(path: "malformed-siblings")
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        for name in ["first_entry.json", "stats.json", "app_stats.json"] {
            try malformed.write(to: sibling.appending(path: name))
        }
        let siblings = HistoryStore(directory: sibling)
        siblings.record(app: "Synthetic Editor", text: "new synthetic take", words: 3)
        for name in ["first_entry.json", "stats.json", "app_stats.json"] {
            let bytes = try Data(contentsOf: sibling.appending(path: name))
            precondition(bytes == malformed,
                         "\(name) must survive init and record")
        }
        let siblingRestart = HistoryStore(directory: sibling)
        precondition(siblingRestart.entries.first?.text == "new synthetic take")
        print("Malformed sibling stores preserved; new history take survives restart")
        let cleared = directory.appending(path: "cleared")
        try FileManager.default.createDirectory(at: cleared, withIntermediateDirectories: true)
        let clearedStore = HistoryStore(directory: cleared)
        clearedStore.record(app: "Synthetic Editor", text: "synthetic", words: 1)
        clearedStore.clearAll(keepingFirst: false)
        let clearedRestart = HistoryStore(directory: cleared)
        precondition(!clearedRestart.storageFailed && clearedRestart.firstEntry == nil,
                     "a deliberately cleared first entry must remain a valid nil on restart")
        let changedStats = directory.appending(path: "changed-stats")
        try FileManager.default.createDirectory(at: changedStats, withIntermediateDirectories: true)
        let statsURL = changedStats.appending(path: "stats.json")
        let originalStats = try JSONEncoder().encode(["2023-01-01": 5])
        try originalStats.write(to: statsURL)
        let statsStore = HistoryStore(directory: changedStats)
        precondition(statsStore.totalWords == 5 && !statsStore.storageFailed)
        let externalStats = try JSONEncoder().encode(["2023-01-01": 8])
        try externalStats.write(to: statsURL)
        statsStore.record(app: "Synthetic Editor", text: "synthetic", words: 2)
        let preservedStats = try Data(contentsOf: statsURL)
        precondition(statsStore.storageFailed && preservedStats == externalStats,
                     "external stats edit must survive a record and signal failure")
        precondition(HistoryStore(directory: changedStats).entries.count == 1,
                     "new history take must survive separately when stats cannot save")
        let blockedClear = directory.appending(path: "blocked-clear")
        try FileManager.default.createDirectory(at: blockedClear, withIntermediateDirectories: true)
        let clearStore = HistoryStore(directory: blockedClear)
        clearStore.record(app: "Synthetic Editor", text: "keep synthetic", words: 2)
        let clearHistory = blockedClear.appending(path: "history.json")
        let historyBeforeClear = try Data(contentsOf: clearHistory)
        let clearStats = blockedClear.appending(path: "stats.json")
        try Data("external-synthetic".utf8).write(to: clearStats)
        clearStore.clearAll(keepingFirst: false)
        let historyAfterClear = try Data(contentsOf: clearHistory)
        precondition(historyAfterClear == historyBeforeClear && clearStore.firstEntry != nil,
                     "changed stats must block history deletion before any owner is cleared")
        try changedMain()
        try danglingLink()
        try failedClear()
        try changedPending()
    }

    private static func withDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "ovf-history-regression-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    private static func changedMain() throws {
        try withDirectory { directory in
            let main = directory.appending(path: "history.json")
            let original = HistoryEntry(timestamp: Date(timeIntervalSince1970: 1), app: "Editor", text: "original", words: 1)
            let external = HistoryEntry(timestamp: Date(timeIntervalSince1970: 2), app: "Editor", text: "external", words: 1)
            try JSONEncoder().encode([original]).write(to: main)
            let store = HistoryStore(directory: directory)
            let externalBytes = try JSONEncoder().encode([external, original])
            try externalBytes.write(to: main)
            store.record(app: "Editor", text: "new", words: 1)
            let currentBytes = try Data(contentsOf: main)
            precondition(currentBytes == externalBytes, "external history edit must survive record")
            precondition(store.historyLoadFailed, "changed history must be flagged")
            let restarted = HistoryStore(directory: directory)
            precondition(restarted.entries.first?.text == "new", "new take must survive in pending sidecar")
            print("Changed main file preserved; new take persisted in pending sidecar")
        }
    }

    private static func danglingLink() throws {
        try withDirectory { directory in
            let main = directory.appending(path: "history.json")
            try FileManager.default.createSymbolicLink(atPath: main.path, withDestinationPath: "missing-target.json")
            let store = HistoryStore(directory: directory)
            precondition(store.historyLoadFailed, "dangling symlink is not an absent file")
            store.record(app: "Editor", text: "new", words: 1)
            let destination = try FileManager.default.destinationOfSymbolicLink(atPath: main.path)
            precondition(destination == "missing-target.json",
                         "record must preserve dangling symlink")
            precondition(HistoryStore(directory: directory).entries.first?.text == "new")
            print("Dangling history symlink preserved; new take persisted in pending sidecar")
        }
    }

    private static func failedClear() throws {
        try withDirectory { directory in
            let main = directory.appending(path: "history.json")
            let store = HistoryStore(directory: directory)
            store.record(app: "Editor", text: "first", words: 7)
            let statsBefore = try Data(contentsOf: directory.appending(path: "stats.json"))
            let firstBefore = try Data(contentsOf: directory.appending(path: "first_entry.json"))
            try FileManager.default.removeItem(at: main)
            try FileManager.default.createDirectory(at: main, withIntermediateDirectories: false)
            store.clearAll(keepingFirst: false)
            precondition(store.totalWords == 7 && store.firstEntry?.text == "first",
                         "failed history clear must not zero in-memory stats or first take")
            let statsAfter = try Data(contentsOf: directory.appending(path: "stats.json"))
            let firstAfter = try Data(contentsOf: directory.appending(path: "first_entry.json"))
            precondition(statsAfter == statsBefore)
            precondition(firstAfter == firstBefore)
            precondition(store.historyLoadFailed || store.historyWriteFailed)
            print("Failed clear preserves stats and first take")
        }
    }

    private static func changedPending() throws {
        try withDirectory { directory in
            let pending = directory.appending(path: "history-pending.json")
            let existing = HistoryEntry(timestamp: Date(timeIntervalSince1970: 1), app: "Editor", text: "pending", words: 1)
            try JSONEncoder().encode([existing]).write(to: pending)
            let store = HistoryStore(directory: directory)
            let changed = Data("external-pending-edit".utf8)
            try changed.write(to: pending)
            store.record(app: "Editor", text: "new", words: 1)
            let pendingAfter = try Data(contentsOf: pending)
            precondition(pendingAfter == changed, "changed pending file must not be overwritten")
            precondition(store.historyWriteFailed, "unsaved new take must be reported")
            print("Changed pending file preserved; unsaved take reported")
        }
    }
}
