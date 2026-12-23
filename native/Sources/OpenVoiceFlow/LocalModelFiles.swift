import Darwin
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

    /// Cache-only loads never fetch files. Both the first-run Parakeet
    /// transfer and manual downloads use Whistle's host allowlist, bounded
    /// transfers and SHA-256 checks.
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

/// Keep a speculative Parakeet download out of the user's model cache until
/// they choose it. The transfer and its worker retain this owner until done.
final class ParakeetStaging: Sendable {
    let root: URL
    private let revision: String
    private let cache: Directory
    private let scratch: Directory

    static func make() throws -> ParakeetStaging? {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenVoiceFlow/LocalModels", isDirectory: true)
        return try make(base: base, revision: LocalModelFiles.read(.parakeet).revision)
    }

    static func make(base: URL, revision: String) throws -> ParakeetStaging? {
        try Task.checkCancellation()
        guard revision.count == 40, revision.allSatisfy(\.isHexDigit) else { throw LocalSpeechError.integrity }
        // Even an empty folder, a partial download or a dangling link belongs
        // to someone else. Do not repair, reuse or remove it speculatively.
        var existing = stat()
        if lstat(base.appendingPathComponent(revision).path, &existing) == 0 { return nil }
        guard errno == ENOENT else { throw LocalSpeechError.integrity }
        return try ParakeetStaging(base: base, revision: revision)
    }

    private init(base: URL, revision: String) throws {
        self.revision = revision
        let fm = FileManager.default
        try fm.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        cache = try Directory(base)
        var info = stat()
        guard fstat(cache.fd, &info) == 0, info.st_mode & 0o022 == 0,
              WhistleEngine.secureDirectory(base, permissions: info.st_mode & 0o777) else {
            throw LocalSpeechError.integrity
        }
        root = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: base, create: true)
        scratch = try Directory(root)
        guard WhistleEngine.secureDirectory(root, permissions: 0o700) else { throw LocalSpeechError.integrity }
    }

    /// Call only after normal model verification and worker readiness.
    func promote() throws {
        let source = root.appendingPathComponent(revision, isDirectory: true)
        guard scratch.isCurrent, cache.isCurrent,
              WhistleEngine.secureDirectory(source, permissions: 0o700) else { throw LocalSpeechError.integrity }
        try Task.checkCancellation()
        // One syscall. No replacement if another task won, no copy on EXDEV.
        guard renameatx_np(scratch.fd, revision, cache.fd, revision, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    deinit {
        DispatchQueue.global(qos: .utility).async { [scratch] in
            guard scratch.isCurrent else { return }
            try? FileManager.default.removeItem(at: scratch.url)
        }
    }

    /// Pin both parent directories so a replacement can't redirect the move
    /// or cause cleanup to remove a new folder at a reused path.
    private final class Directory: Sendable {
        let url: URL
        let fd: Int32

        init(_ url: URL) throws {
            self.url = url
            fd = open(url.path, O_DIRECTORY | O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw LocalSpeechError.integrity }
        }

        var isCurrent: Bool {
            var original = stat(), current = stat()
            return fstat(fd, &original) == 0 && lstat(url.path, &current) == 0
                && current.st_dev == original.st_dev && current.st_ino == original.st_ino
        }

        deinit { close(fd) }
    }
}
