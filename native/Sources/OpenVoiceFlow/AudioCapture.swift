import AVFoundation
import Foundation

/// Captures microphone audio and hands back a 16 kHz mono `Float` buffer —
/// exactly what WhisperKit expects — using `AVAudioEngine` (no subprocess,
/// no temp WAV files like the Python path).
final class AudioCapture {
    private let engine = AVAudioEngine()
    private var samples: [Float] = []
    private let lock = NSLock()
    private var isRunning = false

    /// Per-buffer RMS level (0…1-ish), called on the audio thread ~43×/s.
    /// The HUD waveform feeds from this (design: RMS buckets → 80 ms EMA).
    var onLevel: ((Double) -> Void)?

    /// WhisperKit's expected input format.
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!

    /// Request microphone access; the completion runs on an arbitrary queue.
    static func requestAccess(_ completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { completion($0) }
        default: completion(false)
        }
    }

    static var isAuthorized: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    /// Begin capturing. Throws if the engine can't start (device busy/missing).
    func start() throws {
        guard !isRunning else { return }
        lock.withLock { samples.removeAll(keepingCapacity: true) }

        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate.isFinite, inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw CocoaError(.featureUnsupported)
        }

        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            self?.append(buffer, converter: converter)
        }
        do {
            engine.prepare()
            try engine.start()
            isRunning = true
        } catch {
            input.removeTap(onBus: 0)
            engine.stop()
            throw error
        }
    }

    /// Stop capturing and return the mono 16 kHz samples collected.
    @discardableResult
    func stop() -> [Float] {
        guard isRunning else { return [] }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
        return lock.withLock { samples }
    }

    /// Read only a new slice, independent of preview and final transcription.
    /// Returning nil abandons a stalled stream without truncating local audio.
    func streamFrames(from offset: Int, limit: Int) -> [Float]? {
        lock.withLock {
            guard offset >= 0, offset <= samples.count, samples.count - offset <= 5 * 16_000,
                  limit > 0, limit <= 1_280 else { return nil }
            let end = min(samples.count, offset + limit)
            return Array(samples[offset..<end])
        }
    }

    /// Only the newest words fit in the live preview. Copy a bounded suffix
    /// so appending on the audio thread never has to copy the whole recording.
    /// The full buffer stays intact for stop() and Retry.
    func preview(after frame: inout Int, from start: Int = 0) -> [Float]? {
        lock.withLock {
            guard samples.count - start > 8_000, samples.count > frame else { return nil }
            frame = samples.count
            return Array(samples.suffix(min(samples.count - start, 8 * 16_000)))
        }
    }

    func discard() {
        guard !isRunning else { return }
        lock.withLock { samples = [] }
    }

    var duration: TimeInterval {
        lock.withLock { Double(samples.count) / 16_000.0 }
    }

    private func append(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter) {
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

        var error: NSError?
        var supplied = false
        converter.convert(to: out, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let channel = out.floatChannelData?[0] else { return }
        let frames = Int(out.frameLength)
        lock.withLock { samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: frames)) }
        if let onLevel, frames > 0 {
            var sum: Float = 0
            for i in 0..<frames { sum += channel[i] * channel[i] }
            onLevel(Double(sqrt(sum / Float(frames))))
        }
    }
}
