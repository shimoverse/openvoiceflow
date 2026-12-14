import Foundation

/// Reuse only contiguous, stable sentences. A scrolling HUD suffix is
/// never a transcript of the missing prefix. Offsets are in 16 kHz frames.
struct LocalSpeechProgress {
    private(set) var through = 0
    private(set) var prefix = ""
    private var candidate: (text: String, end: Int)?

    mutating func observe(_ text: String, samples: [Float], end: Int, language: String) {
        guard language == "en" || language == "hi",
              end - through == samples.count, samples.count >= 16_000,
              let last = text.last, ".?!।".contains(last) else {
            candidate = nil
            return
        }
        guard let prior = candidate, prior.text == text, prior.end < end,
              samples.suffix(6_400).allSatisfy({ abs($0) < 0.001 }),
              samples.contains(where: { abs($0) > 0.01 }) else {
            candidate = (text, end)
            return
        }
        prefix = prefix.isEmpty ? text : prefix + " " + text
        through = end
        candidate = nil
    }

    /// No text is published until release. Decode all remaining audio once.
    /// If the split looks unsafe, prefer a fresh full pass. Retry always gets
    /// the original, unsplit recording.
    func finish(_ samples: [Float], decode: ([Float]) async throws -> String) async throws -> String {
        guard through > 0, through <= samples.count else { return try await decode(samples) }
        let rest = samples[through...]
        if rest.allSatisfy({ abs($0) < 0.0001 }) { return prefix }
        // Very quiet or short endings need the full context.
        if rest.count >= 12_000, rest.contains(where: { abs($0) > 0.01 }) {
            do {
                let tail = try await decode(Array(rest)).trimmingCharacters(in: .whitespacesAndNewlines)
                try Task.checkCancellation()
                if !tail.isEmpty { return prefix + " " + tail }
            } catch {
                try Task.checkCancellation()
                if error is CancellationError { throw error }
            }
        }
        return try await decode(samples)
    }
}
