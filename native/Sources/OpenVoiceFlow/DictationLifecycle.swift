import Foundation

/// In-memory only. Never serializes transcript data or changes the clipboard.
struct DictationLifecycle {
    struct Pending: Identifiable {
        let id: UUID
        let text: String
        var notice: String
        let appName: String
        var completed = false
        var recorded = false
    }
    private(set) var current: UUID?
    private(set) var pending: [Pending] = []

    // Only unfinished, superseded speech needs session-only recovery.
    var interrupted: [Pending] { pending.filter { !$0.recorded } }

    mutating func begin() -> UUID {
        // Only the latest finished take is eligible for Paste Last. Older text lives in History.
        pending.removeAll { $0.recorded }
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
            if !pending[index].recorded { pending[index] = result }
        } else {
            pending.insert(result, at: 0)
        }
    }
    mutating func markRecorded(_ id: UUID) -> Pending? {
        guard let index = pending.firstIndex(where: { $0.id == id }), !pending[index].recorded else { return nil }
        pending[index].recorded = true
        return pending[index]
    }
    mutating func markCompleted(_ id: UUID) -> Pending? {
        guard let index = pending.firstIndex(where: { $0.id == id }), !pending[index].completed else { return nil }
        pending[index].completed = true
        return pending[index]
    }
    mutating func clearResults() { pending.removeAll() }
    mutating func removePending(_ id: UUID) { pending.removeAll { $0.id == id } }
}
