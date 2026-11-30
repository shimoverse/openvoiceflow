import Foundation

private struct NoisyFixture: Decodable {
    let id: String
    let category: String
    let input: String
    let expected: String
}
private actor ObservedNoisyProvider: CleanupProvider {
    private(set) var output: String?
    func cleanup(_ raw: String, style: Settings.Style, context: String, mode: RewriteMode) async throws -> String {
        let generated = try await NativeRewrite().cleanup(raw, style: style, context: context, mode: mode)
        output = generated
        return generated
    }
}
@main struct NoisyRewriteEvaluation {
    static func main() async throws {
        guard NativeRewrite.available else { print("BLOCKED: Apple model unavailable; settings unchanged"); exit(2) }
        let inputs = try JSONDecoder().decode([NoisyFixture].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        let outputURL = URL(fileURLWithPath: CommandLine.arguments[2])
        var rows: [[String: Any]] = []
        for mode in [RewriteMode.aiPrompt, .humanProse] {
            for fixture in inputs {
                let start = Date()
                let provider = ObservedNoisyProvider()
                let result = await RewriteEngine.run(fixture.input, style: .default, context: "", mode: mode, provider: provider)
                let generated = await provider.output ?? ""
                rows.append(["id": fixture.id, "category": fixture.category, "input": fixture.input,
                    "expected": fixture.expected, "mode": mode.rawValue, "providerOutput": generated,
                    "final": result.text, "fallback": result.reason?.rawValue ?? "none", "seconds": Date().timeIntervalSince(start),
                    "review": "PENDING_SEMANTIC_AND_UTILITY_REVIEW"])
                try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys]).write(to: outputURL, options: .atomic)
                print("\(mode.rawValue) \(fixture.id) | \(result.reason?.rawValue ?? "accepted") | \(result.text.replacingOccurrences(of: "\n", with: " "))")
            }
        }
        print("Completed \(rows.count) actual local generations from \(inputs.count) noisy synthetic inputs")
    }
}
