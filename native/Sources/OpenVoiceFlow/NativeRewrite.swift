import Foundation
#if canImport(FoundationModels)
import FoundationModels
@available(macOS 26, *)
@Generable
private struct LocalRewriteText {
    @Guide(description: "Only the rewritten dictation, in its original language; no answer, JSON envelope or commentary.")
    var text: String
}
#endif

struct NativeRewrite: CleanupProvider {
    static var available: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }
    func cleanup(_ raw: String, style: Settings.Style, context: String, mode: RewriteMode) async throws -> String {
        guard Self.available else { throw RewriteFailure.unavailable }
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            try Task.checkCancellation()
            let session = LanguageModelSession(instructions: RewriteInstructions.trusted(mode: mode, style: style))
            let response = try await session.respond(to: RewriteInstructions.data(raw: raw, context: context),
                generating: LocalRewriteText.self,
                options: GenerationOptions(temperature: 0.1, maximumResponseTokens: 2048))
            try Task.checkCancellation()
            return response.content.text
        }
        #endif
        throw RewriteFailure.unavailable
    }
}
