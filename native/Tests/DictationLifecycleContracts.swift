import Foundation

@main struct DictationLifecycleContracts {
    static func main() {
        var state = DictationLifecycle()
        let first = state.begin()
        precondition(state.isCurrent(first), "accepted take must own mutations")
        let second = state.begin()
        precondition(!state.isCurrent(first), "new take must reject old async completion")
        precondition(state.isCurrent(second))
        state.invalidate()
        precondition(!state.isCurrent(second), "model change must invalidate outstanding result")
        let retry = state.begin()
        precondition(retry != first && retry != second, "retry must use a fresh operation ID")
        state.recover("original full transcript", operation: first, notice: "Cancelled — copy available")
        precondition(state.pending.first?.text == "original full transcript")
        precondition(state.isCurrent(retry), "recovery must not revive obsolete operation")
        state.recover("original full transcript", operation: first, notice: "Cancelled — copy available")
        precondition(state.pending.count == 1, "same operation must not duplicate private recovery")
        for _ in 0..<12 { state.recover("synthetic", operation: UUID(), notice: "Copy available") }
        guard state.pending.count == 13, state.pending.contains(where: { $0.id == first && $0.text == "original full transcript" }) else {
            print("FAIL: the eleventh uncopied result silently evicts earlier private text"); exit(1)
        }
        let id = state.pending[0].id
        state.removePending(id)
        precondition(!state.pending.contains(where: { $0.id == id }))
        print("PASS: lifecycle supersession, invalidation, retry, private recovery, deduplication and 13 uncopied results retained until explicit dismissal")
    }
}
