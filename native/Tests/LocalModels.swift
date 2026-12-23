import Foundation

@main
struct LocalModelsTests {
    static func main() async throws {
        let parakeet = LocalModel.parakeet
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == parakeet.id {
            // A deterministic worker with a preview blocked until the parent simulates key-up.
            let folder = URL(fileURLWithPath: CommandLine.arguments[2])
            try SpeechFrames.send(Data("ready".utf8), to: .standardOutput)
            for response in ["draft", "final"] {
                _ = try SpeechFrames.read(.standardInput, limit: 64)
                _ = try SpeechFrames.read(.standardInput, limit: 128_000)
                if response == "draft" {
                    try Data().write(to: folder.appendingPathComponent("preview-started"))
                    for _ in 0..<500 {
                        if FileManager.default.fileExists(atPath: folder.appendingPathComponent("release").path) { break }
                        try await Task.sleep(for: .milliseconds(10))
                    }
                }
                try SpeechFrames.send(Data(response.utf8), to: .standardOutput)
            }
            return
        }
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
        try await stagingContracts(base: root.appendingPathComponent("cache"), revision: loader.revision)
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
        let previewWorker = LocalSpeechEngine(model: parakeet)
        try await previewWorker.start(at: root, executable: URL(fileURLWithPath: CommandLine.arguments[0]))
        defer { previewWorker.stop() }
        let sample = [Float](repeating: 0, count: 16_000)
        let draft = Task { await previewWorker.preview(sample, language: "en") }
        let started = root.appendingPathComponent("preview-started").path
        for _ in 0..<300 {
            if FileManager.default.fileExists(atPath: started) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(FileManager.default.fileExists(atPath: started))
        draft.cancel()
        try Data().write(to: root.appendingPathComponent("release"))
        let final = try await previewWorker.transcribe(sample, language: "en")
        let cancelled = await draft.value
        precondition(cancelled == nil && final == "final", "cancelled previews must drain without killing final transcription")
        let worker = LocalSpeechEngine(model: parakeet)
        do {
            try await worker.start(at: root, executable: URL(fileURLWithPath: "/usr/bin/true"))
            fatalError("unexpected EOF reported as ready")
        } catch LocalSpeechError.failed {}
        precondition(!worker.isRunning)
        print("Local model languages, cache integrity, worker exit and framing passed")
    }

    private static func stagingContracts(base: URL, revision: String) async throws {
        let fm = FileManager.default
        let target = base.appendingPathComponent(revision)
        let bytes = Data("synthetic model".utf8)
        func seed(_ folder: URL) throws {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let file = folder.appendingPathComponent("weights")
            try bytes.write(to: file)
            try fm.setAttributes([.posixPermissions: 0o400], ofItemAtPath: file.path)
        }
        func staged() throws -> ParakeetStaging {
            guard let stage = try ParakeetStaging.make(base: base, revision: revision) else {
                fatalError("unexpected prior model")
            }
            precondition(WhistleEngine.secureDirectory(stage.root, permissions: 0o700))
            try seed(stage.root.appendingPathComponent(revision))
            return stage
        }
        func checkCleanup(_ url: URL) async throws {
            for _ in 0..<200 {
                if !fm.fileExists(atPath: url.path) { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            fatalError("staging folder was not removed")
        }
        // The first attempt was cancelled. No partial model should be published.
        let abandoned = try await Task {
            let stage = try staged()
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                try stage.promote()
                fatalError("cancelled transfer published")
            } catch is CancellationError {}
            return stage.root
        }.value
        try await checkCleanup(abandoned)
        precondition(!fm.fileExists(atPath: target.path))

        // A second owner may arrive after the initial existence check. Even
        // an empty directory must survive, though ordinary rename replaces it.
        let collision: URL
        do {
            let stage = try staged()
            collision = stage.root
            try fm.createDirectory(at: target, withIntermediateDirectories: false)
            do { try stage.promote(); fatalError("overwrote a competing cache") }
            catch let error as POSIXError { precondition(error.code == .EEXIST) }
        }
        try await checkCleanup(collision)
        let existing = try fm.contentsOfDirectory(atPath: target.path)
        precondition(existing.isEmpty)
        try seed(target)
        let prior = try ParakeetStaging.make(base: base, revision: revision)
        let saved = try Data(contentsOf: target.appendingPathComponent("weights"))
        precondition(prior == nil && saved == bytes)
        try fm.removeItem(at: target)
        try fm.createSymbolicLink(atPath: target.path, withDestinationPath: "missing")
        let link = try ParakeetStaging.make(base: base, revision: revision)
        let destination = try fm.destinationOfSymbolicLink(atPath: target.path)
        precondition(link == nil && destination == "missing")
        try fm.removeItem(at: target)

        // Publication moves the exact prepared directory. Releasing the
        // owner removes the empty scratch folder only.
        let promoted: URL
        do {
            let stage = try staged()
            promoted = stage.root
            var before = stat(), after = stat()
            precondition(lstat(stage.root.appendingPathComponent(revision).path, &before) == 0)
            try stage.promote()
            precondition(lstat(target.path, &after) == 0)
            precondition(before.st_dev == after.st_dev && before.st_ino == after.st_ino)
        }
        try await checkCleanup(promoted)
        let published = try Data(contentsOf: target.appendingPathComponent("weights"))
        precondition(published == bytes)
        print("Parakeet staging cancellation, collision, prior cache, symlink and promotion passed")
    }
}
