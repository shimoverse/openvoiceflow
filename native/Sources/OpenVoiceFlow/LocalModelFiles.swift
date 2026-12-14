import Foundation

enum LocalSpeechError: LocalizedError {
    case unavailable, missing, integrity, language, failed, busy, timeout, saveFailed, changedSetup
    var errorDescription: String? {
        switch self {
        case .saveFailed: return "Couldn’t save the new model. Your previous selection is still in use."
        case .changedSetup: return "Your settings changed. Review your language and dictation mode before switching."
        case .unavailable: return "This model needs the Apple silicon version of OpenVoiceFlow."
        case .missing: return "Open Settings and prepare this model before dictating."
        case .integrity: return "Couldn’t verify the local speech files. Please try preparing the model again."
        case .language: return "Choose a supported language or use Whisper Turbo."
        case .failed: return "The local speech engine stopped. Try again or switch to Whisper Turbo."
        case .busy: return "Finish dictation or meeting transcription before switching models."
        case .timeout: return "Local transcription timed out. Try a shorter recording or another model."
        }
    }
}

struct LocalModelFiles: Decodable {
    struct Asset: Decodable {
        let name: String
        let size: Int64
        let sha256: String
    }
    let repo: String
    let revision: String
    let files: [Asset]

    static func read(_ model: LocalModel, bundle: Bundle = .main) throws -> Self {
        guard let url = bundle.url(forResource: "LocalModels", withExtension: "json"),
              let manifest = try JSONDecoder().decode([String:Self].self, from: Data(contentsOf: url))[model.id]
        else { throw LocalSpeechError.unavailable }
        return manifest
    }

    /// Only a user-initiated preparation may fetch files. Reuse the same
    /// host allowlist, bounded transfers and SHA-256 checks as Whistle.
    func prepare(under root: URL, allowDownload: Bool,
                 progress: @escaping @Sendable (Int64,Int64) -> Void) async throws -> URL {
        let folder = root.appendingPathComponent(revision, isDirectory: true)
        if allowDownload {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        guard WhistleEngine.secureDirectory(folder, permissions: 0o700) else { throw LocalSpeechError.missing }
        let total = files.reduce(Int64(0)) { $0 + $1.size }
        var received: Int64 = 0
        for file in files {
            try Task.checkCancellation()
            let path = folder.appendingPathComponent(file.name)
            if allowDownload {
                let offset = received
                let url = URL(string: "https://huggingface.co/\(repo)/resolve/\(revision)/\(file.name)")!
                do {
                    try await WhistleEngine.fetch(url, path, file.sha256, 0o400, file.size) { count, _ in
                        progress(offset + count, total)
                    }
                } catch is WhistleError { throw LocalSpeechError.integrity }
            } else if !WhistleEngine.verifiedFile(path, digest: file.sha256, permissions: 0o400, maximum: file.size) {
                throw LocalSpeechError.missing
            }
            received += file.size
        }
        // MLX enumerates every weight shard present, even those absent from its index.
        let names = Set(files.map(\.name))
        let entries = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        for entry in entries where !names.contains(entry) {
            // Qwen creates this one derived file from the pinned vocabulary.
            // A transfer may leave a staging file, which no model reads.
            if entry.hasSuffix(".part") { continue }
            if entry == "tokenizer.json", repo.hasPrefix("mlx-community/Qwen3-") {
                let file = folder.appendingPathComponent(entry)
                let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true,
                      let length = info.fileSize, length < 8_000_000 else { throw LocalSpeechError.integrity }
                continue
            }
            throw LocalSpeechError.integrity
        }
        try Task.checkCancellation()
        progress(total, total)
        return folder
    }
}
