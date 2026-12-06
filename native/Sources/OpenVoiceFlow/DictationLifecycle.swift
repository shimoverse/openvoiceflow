import Foundation

/// In-memory only. Never serializes transcript data or changes the clipboard.
struct DictationLifecycle {
    struct Pending: Identifiable {
        let id: UUID
        let text: String
        var notice: String
        let appName: String
        var completed = false
        var acknowledged = false
    }
    private(set) var current: UUID?
    private(set) var pending: [Pending] = []

    /// Waiting results, plus completed ones when their disk history is uncertain.
    /// Completed/durable takes remain available in Review results without
    /// filling Home or indefinitely postponing an update.
    func resultsNeedingReview(historyIsUncertain: Bool) -> [Pending] {
        pending.filter { !$0.acknowledged && (!$0.completed || historyIsUncertain) }
    }

    mutating func begin() -> UUID {
        let id = UUID()
        current = id
        return id
    }
    func isCurrent(_ id: UUID) -> Bool { current == id }
    mutating func invalidate() { current = nil }
    mutating func recover(_ text: String, operation: UUID, notice: String, appName: String = "Unknown") {
        guard !text.isEmpty else { return }
        let result = Pending(id: operation, text: text, notice: notice, appName: appName)
        if let index = pending.firstIndex(where: { $0.id == operation }) {
            // A dispatch finishing after cancellation supersedes its raw recovery.
            if !pending[index].completed { pending[index] = result }
        } else {
            pending.insert(result, at: 0)
        }
        // Never evict unacknowledged speech to make room for a new take.
        // Private, session-only results are released by explicit Dismiss or quit.
    }
    mutating func markCompleted(_ id: UUID) -> Pending? {
        guard let index = pending.firstIndex(where: { $0.id == id }), !pending[index].completed else { return nil }
        pending[index].completed = true
        return pending[index]
    }
    mutating func markCopied(_ id: UUID) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        pending[index].notice = "Copied — paste manually"
        pending[index].acknowledged = true
    }
    mutating func removePending(_ id: UUID) { pending.removeAll { $0.id == id } }
}
