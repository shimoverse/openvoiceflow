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

        var update = DictationLifecycle()
        let interrupted = update.begin()
        update.recover("Interrupted raw transcript", operation: interrupted, notice: "Cancelled")
        for _ in 0..<100 {
            let id = update.begin()
            update.recover("Finished but paste blocked", operation: id, notice: "Copy from History")
            precondition(update.markRecorded(id) != nil)
            precondition(update.markRecorded(id) == nil, "replaying must not duplicate History")
        }
        precondition(update.pending.count == 2, "finished dictations must not accumulate in memory")
        precondition(update.interrupted.map(\.id) == [interrupted], "keep only interrupted text for manual recovery")
        update.clearResults()
        precondition(update.pending.isEmpty)
        print("PASS: 100 finished results, latest-only replay and separate interrupted speech")
    }
}
