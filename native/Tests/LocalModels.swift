import Foundation

@main
struct LocalModelsTests {
    static func main() async throws {
        let parakeet = LocalModel.parakeet
        let qwen = LocalModel.qwen
        precondition(Set(parakeet.codes!) == Set("bg hr cs da nl en et fi fr de el hu it lv lt mt pl pt ro ru sk sl es sv uk".split(separator: " ").map(String.init)))
        precondition(parakeet.codes!.count == 25 && !parakeet.supports("hi"))
        precondition(Set(qwen.codes!).count == 30 && qwen.supports("hi") && qwen.supports("yue"))
        precondition(!LocalModel.allowsMixed(parakeet.id) && !LocalModel.allowsMixed("base.en"))
        precondition(LocalModel.allowsMixed(qwen.id) && LocalModel.allowsMixed(LocalModel.tara.id))
        precondition(!LocalModel.tara.supports("fr") && LocalModel.tara.supports("hi"))
        precondition(LocalModel.large.id != LocalModel.turbo.id && !LocalModel.large.usesMLX)
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let models = try JSONDecoder().decode([String:LocalModelFiles].self, from: data)
        precondition(Set(models.keys) == Set(LocalModel.allCases.filter(\.usesMLX).map(\.id)))
        for model in models.values {
            precondition(model.revision.count == 40 && model.revision.allSatisfy(\.isHexDigit))
            precondition(model.files.contains { $0.name.hasSuffix(".safetensors") })
            for file in model.files {
                precondition(file.size > 0 && file.sha256.count == 64 && file.sha256.allSatisfy(\.isHexDigit))
                precondition(!file.name.contains("/") && !file.name.contains(".."))
            }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let loader = models[parakeet.id]!
        let folder = root.appendingPathComponent(loader.revision)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let first = folder.appendingPathComponent(loader.files[0].name)
        try Data("broken".utf8).write(to: first)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: first.path)
        do {
            _ = try await loader.prepare(under: root, allowDownload: false) { _,_ in fatalError("implicit transfer") }
            fatalError("corrupt model accepted")
        } catch LocalSpeechError.missing {}
        precondition(FileManager.default.fileExists(atPath: first.path))
        let pipe = Pipe()
        let input = pipe.fileHandleForReading
        let output = pipe.fileHandleForWriting
        for message in ["English + हिन्दी", "", "next"] {
            try SpeechFrames.send(Data(message.utf8), to: output)
            let read = try SpeechFrames.read(input, limit: 100)
            precondition(String(decoding: read, as: UTF8.self) == message)
        }
        try SpeechFrames.send(Data([1,2]), to: output)
        do {
            _ = try SpeechFrames.read(input, limit: 1)
            fatalError("oversized frame accepted")
        } catch SpeechFrames.Failure.invalidFrame {}
        let worker = LocalSpeechEngine(model: parakeet)
        do {
            try await worker.start(at: root, executable: URL(fileURLWithPath: "/usr/bin/true"))
            fatalError("unexpected EOF reported as ready")
        } catch LocalSpeechError.failed {}
        precondition(!worker.isRunning)
        print("Local model languages, cache integrity, worker exit and framing passed")
    }
}
