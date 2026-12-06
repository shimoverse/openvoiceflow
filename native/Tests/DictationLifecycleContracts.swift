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
        let waiting = update.begin()
        update.recover("synthetic waiting text", operation: waiting, notice: "Copy available")
        precondition(update.resultsNeedingReview(historyIsUncertain: false).count == 1,
                     "an idle updater must wait for unacknowledged speech")
        _ = update.markCompleted(waiting)
        precondition(update.resultsNeedingReview(historyIsUncertain: false).isEmpty,
                     "durably completed text must not block updates forever")
        precondition(update.resultsNeedingReview(historyIsUncertain: true).count == 1,
                     "an uncertain history write still needs a Copy opportunity")
        update.markCopied(waiting)
        precondition(update.resultsNeedingReview(historyIsUncertain: true).isEmpty,
                     "manual Copy acknowledges a result even if history is uncertain")
        let another = update.begin()
        update.recover("another waiting take", operation: another, notice: "Copy available")
        update.removePending(another)
        precondition(update.resultsNeedingReview(historyIsUncertain: true).isEmpty,
                     "explicit dismissal allows the staged update")
        print("PASS: lifecycle supersession, private recovery and update review gate")
    }
}
