import Foundation
import MLX
import MLXAudioSTT

/// One model per process. The parent has already verified the pinned weights.
/// No Hub calls or model-supplied code. EOF also ends the worker if the app exits.
@main struct Worker {
    static func main() async {
        guard CommandLine.arguments.count == 3 else { return }
        let output = FileHandle(fileDescriptor: dup(STDOUT_FILENO), closeOnDealloc: true)
        // Keep any third-party diagnostics off the result pipe.
        dup2(STDERR_FILENO, STDOUT_FILENO)
        let id = CommandLine.arguments[1]
        let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let model: any STTGenerationModel
        do {
            switch id {
            case "parakeet-v3": model = try ParakeetModel.fromDirectory(root, computeDType: .float16)
            case "qwen3-asr-1.7b": model = try await Qwen3ASRModel.fromModelDirectory(root)
            case "tara": model = try await WhisperModel.fromDirectory(root)
            default: return
            }
            Memory.cacheLimit = 128 * 1024 * 1024
            // Trigger Metal's first-use compilation before reporting readiness.
            _ = model.generate(audio: MLXArray.zeros([16_000]),
                               generationParameters: STTGenerateParameters(maxTokens: 2, language: id == "tara" ? "hi" : "en"))
            try SpeechFrames.send(Data("ready".utf8), to: output)
            while true {
                let code = try SpeechFrames.read(.standardInput, limit: 64)
                let language = String(decoding: code, as: UTF8.self)
                let pcm = try SpeechFrames.read(.standardInput, limit: 16000 * 4 * 60 * 60)
                guard !pcm.isEmpty, pcm.count % 4 == 0 else { return }
                let samples = pcm.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                let params: STTGenerateParameters
                if id == "parakeet-v3" {
                    params = STTGenerateParameters(chunkDuration: 30)
                } else if id == "tara" {
                    params = STTGenerateParameters(maxTokens: 432, language: language, chunkDuration: 30, minChunkDuration: 0.1)
                } else {
                    params = STTGenerateParameters(maxTokens: 1024, language: language == "en+hi" ? nil : language,
                                                   chunkDuration: 35, minChunkDuration: 0.1)
                }
                let result = model.generate(audio: MLXArray(samples), generationParameters: params)
                var text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if language == "en+hi", id == "qwen3-asr-1.7b", let detected = result.language {
                    let allowed = ["english","hindi","urdu","en","hi","ur"]
                    if detected.lowercased().split(whereSeparator: { !$0.isLetter }).contains(where: { !allowed.contains(String($0)) }) {
                        text = ""
                    }
                }
                try SpeechFrames.send(Data(text.utf8), to: output)
            }
        } catch { return }
    }
}
