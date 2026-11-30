import Foundation

/// In-memory only. Never serializes transcript data or changes the clipboard.
struct DictationLifecycle {
    struct Pending: Identifiable {
        let id: UUID
        let text: String
        let notice: String
    }
    private(set) var current: UUID?
    private(set) var pending: [Pending] = []

    mutating func begin() -> UUID {
        let id = UUID()
        current = id
        return id
    }
    func isCurrent(_ id: UUID) -> Bool { current == id }
    mutating func invalidate() { current = nil }
    mutating func recover(_ text: String, operation: UUID, notice: String) {
        guard !text.isEmpty, !pending.contains(where: { $0.id == operation }) else { return }
        pending.insert(Pending(id: operation, text: text, notice: notice), at: 0)
        if pending.count > 10 { pending.removeLast(pending.count - 10) }
    }
    mutating func removePending(_ id: UUID) { pending.removeAll { $0.id == id } }
}
