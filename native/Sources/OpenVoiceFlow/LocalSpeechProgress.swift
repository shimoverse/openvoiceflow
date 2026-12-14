import Foundation

/// Reuse contiguous, stable sentences or overlapping speech. A scrolling HUD suffix is
/// never a transcript of the missing prefix. Offsets are in 16 kHz frames.
struct LocalSpeechProgress {
    private(set) var through = 0
    private(set) var prefix = ""
    private var candidate: (text: String, end: Int)?
    private var rolling: (text: String, end: Int)?
    private static let overlap = 56_000 // 3.5 seconds at 16 kHz

    /// A continuous speaker may not pause in the first eight seconds. Keep
    /// a contiguous window, re-decoding its tail with fresh context. Only
    /// join on a unique run of four or more words agreed by both passes.
    var previewStart: Int { rolling.map { $0.end - Self.overlap } ?? through }

    private static func joined(_ prefix: String, _ next: String) -> String? {
        let left = prefix.split(whereSeparator: \.isWhitespace)
        let right = next.split(whereSeparator: \.isWhitespace)
        guard left.count >= 4, right.count >= 4 else { return nil }
        let clean: (Substring) -> String = { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        let a = left.suffix(22).map(clean)
        let b = right.prefix(22).map(clean)
        var cuts = Set<Int>()
        for skip in 0...1 {
            // The end of the earlier window and start of the later one
            // may each contain a word clipped by the microphone boundary.
            for start in 0...1 {
                let count = min(a.count - skip,b.count - start)
                guard count >= 4 else { continue }
                for n in stride(from:count, through:4, by:-1) {
                    let phrase = b[start..<(start+n)]
                    guard !phrase.contains(""), Set(phrase).count >= 3,
                          a.dropLast(skip).suffix(n).elementsEqual(phrase) else { continue }
                    let candidate = left.count - skip - n - start
                    guard candidate >= 0 else { continue }
                    // Only permit a disputed boundary if the next decode
                    // completes a clipped word, never an unrelated substitution.
                    if skip == 1 {
                        guard b.count > start+n, b[start+n].hasPrefix(a.last!) else { continue }
                    }
                    if start == 1, !clean(left[candidate]).hasSuffix(b[0]) { continue }
                    cuts.insert(candidate)
                }
            }
        }
        guard cuts.count == 1, let cut = cuts.first, cut >= 0 else { return nil }
        let first = left.prefix(cut).joined(separator:" ")
        // Retain the earlier reading of any clipped initial word.
        let overlapStart = clean(left[cut]) == b[0] ? 0 : 1
        guard cut + overlapStart <= left.count else { return nil }
        var out = first
        if overlapStart == 1 { out += (out.isEmpty ? "" : " ") + left[cut] }
        return out + (out.isEmpty ? "" : " ") + right.dropFirst(overlapStart).joined(separator:" ")
    }

    mutating func observe(_ text: String, samples: [Float], end: Int, language: String) {
        guard ["en","hi","en+hi","auto"].contains(language) else { return }
        if let previous = rolling {
            guard end > previous.end, end - previewStart == samples.count else {
                if end - previewStart > samples.count { rolling = nil }
                return
            }
            if samples.count >= 96_000, let combined = Self.joined(previous.text,text) {
                rolling = (combined, end)
            }
            return
        }
        guard end - through == samples.count, samples.count >= 16_000 else { candidate = nil; return }
        if samples.count >= 96_000, text.split(whereSeparator: \.isWhitespace).count >= 6,
           samples.suffix(6_400).contains(where: { abs($0) > 0.01 }) {
            rolling = (text, end)
            candidate = nil
            return
        }
        guard let last = text.last, ".?!।".contains(last) else {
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
        if let previous = rolling, previous.end <= samples.count, previewStart >= through {
            do {
                let tail = try await decode(Array(samples[previewStart...]))
                try Task.checkCancellation()
                if let joined = Self.joined(previous.text,tail) {
                    return prefix.isEmpty ? joined : prefix + " " + joined
                }
            } catch {
                try Task.checkCancellation()
                if error is CancellationError { throw error }
            }
        }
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
