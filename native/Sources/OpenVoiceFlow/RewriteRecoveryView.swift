import SwiftUI

/// Deliberately contains no provider response body, key, or transcript. A
/// recovery panel is shown only after the current take's raw delivery ends,
/// so it cannot steal the verified paste target during dispatch.
struct RewriteRecoveryView: View {
    let issue: RewriteRecoveryIssue
    let checking: Bool
    let canCheck: Bool
    let onCheck: (String?, String?) -> Void
    let onDismiss: () -> Void
    @State private var newKey = ""
    @State private var modelDraft: String

    init(issue: RewriteRecoveryIssue, checking: Bool, modelOverride: String, canCheck: Bool = true,
         onCheck: @escaping (String?, String?) -> Void, onDismiss: @escaping () -> Void) {
        self.issue = issue
        self.checking = checking
        self.canCheck = canCheck
        self.onCheck = onCheck
        self.onDismiss = onDismiss
        self._modelDraft = State(initialValue: modelOverride)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(issue.title, systemImage: issue.paused ? "exclamationmark.triangle" : "info.circle")
                .font(.title2.weight(.semibold))
            Text(issue.guidance)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            Text("If a transcript is waiting, open Review results to Copy it before quitting. Results remain in memory until dismissed or the app quits.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if issue.backend.needsAPIKey {
                SecureField("New API key", text: $newKey)
                    .textFieldStyle(.roundedBorder)
                if issue.reason == .invalidModel {
                    TextField("Model (optional)", text: $modelDraft)
                        .textFieldStyle(.roundedBorder)
                }
                Text("Checking your key sends one tiny provider request and may consume API credits. It never includes dictated words.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !canCheck {
                Text("Finish this dictation before checking the key or model again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button(checking ? "Checking…" : issue.paused ? "Check & turn on AI cleanup" : "Check again") {
                    onCheck(newKey.isEmpty ? nil : newKey,
                            issue.reason == .invalidModel ? modelDraft : nil)
                }
                .disabled(checking || !canCheck ||
                          ([RewriteFailure.missingKey, .invalidKey, .storageUnavailable].contains(issue.reason) &&
                           newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                Spacer()
                Button(issue.paused ? "Continue with raw dictation" : "Continue dictating") { onDismiss() }
            }
        }
        .padding(24)
        .frame(width: 520)
        .accessibilityElement(children: .contain)
    }
}
