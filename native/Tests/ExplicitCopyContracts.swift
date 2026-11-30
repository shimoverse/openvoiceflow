import AppKit

@MainActor final class CopyClipboard: DictationPasteboard {
    var changeCount = 4
    var items: [[NSPasteboard.PasteboardType: Data]] = [
        [.string: Data("original".utf8), .rtf: Data([1, 2, 3])],
        [.tiff: Data([4, 5, 6])]
    ]
    var writes = 0
    var restores = 0
    var fail = false
    var unreadable = false
    var onSnapshot: (() -> Void)?
    var duringFailure: (() -> Void)?
    func snapshot() -> [[NSPasteboard.PasteboardType: Data]]? {
        guard !unreadable else { return nil }
        let result = items; onSnapshot?(); return result
    }
    func replace(with text: String) -> PasteboardWriteResult {
        writes += 1; items = []; changeCount += 1
        let ownership = changeCount
        if fail { duringFailure?(); return .init(written: false, ownership: ownership) }
        items = [[.string: Data(text.utf8)]]
        return .init(written: true, ownership: ownership)
    }
    func restore(_ saved: [[NSPasteboard.PasteboardType: Data]]) { restores += 1; items = saved; changeCount += 1 }
}
@main struct ExplicitCopyContracts {
    @MainActor static func main() {
        let clipboard = CopyClipboard()
        let original = clipboard.items
        clipboard.fail = true
        precondition(!Paster.copy("result", clipboard: clipboard))
        precondition(clipboard.items == original && clipboard.restores == 1, "failed Copy must restore every item/type")
        clipboard.duringFailure = { clipboard.items = [[.string: Data("newer user copy".utf8)]]; clipboard.changeCount += 1 }
        precondition(!Paster.copy("result", clipboard: clipboard))
        precondition(clipboard.items == [[.string: Data("newer user copy".utf8)]] && clipboard.restores == 1, "never restore over newer data")
        clipboard.duringFailure = nil
        clipboard.onSnapshot = { clipboard.changeCount += 1 }
        let writes = clipboard.writes
        precondition(!Paster.copy("result", clipboard: clipboard) && clipboard.writes == writes)
        clipboard.onSnapshot = nil; clipboard.unreadable = true
        precondition(!Paster.copy("result", clipboard: clipboard) && clipboard.writes == writes)
        clipboard.unreadable = false; clipboard.items = []
        precondition(!Paster.copy("result", clipboard: clipboard) && clipboard.items.isEmpty)
        clipboard.fail = false
        precondition(Paster.copy("result", clipboard: clipboard) && clipboard.items == [[.string: Data("result".utf8)]])
        print("PASS: production explicit Copy preserves all types/empty clipboard on failure, rejects incomplete snapshots, respects newer ownership, and replaces only on success")
    }
}
