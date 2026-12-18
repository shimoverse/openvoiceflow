import AVFoundation
import Foundation
import MicrophoneSupport

/// Captures microphone audio and hands back a 16 kHz mono `Float` buffer —
/// exactly what WhisperKit expects — using `AVAudioEngine` (no subprocess,
/// no temp WAV files like the Python path).
final class AudioCapture {
    private var engine: AVAudioEngine?
    private let makeEngine: () -> AVAudioEngine

    init(makeEngine: @escaping () -> AVAudioEngine = { AVAudioEngine() }) {
        self.makeEngine = makeEngine
    }

    private var samples: [Float] = []
    private let lock = NSLock()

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
        guard engine == nil else { return }
        // A graph retained across takes can still describe the previous mic.
        // Retry one transient route change without requiring another keypress.
        for _ in 0..<2 {
            let candidate = makeEngine()
            guard let format = OVFInputFormat(candidate),
                  let converter = AVAudioConverter(from: format, to: targetFormat) else { continue }
            lock.withLock {
                samples.removeAll(keepingCapacity: true)
                engine = candidate
            }
            if OVFStartMicrophone(candidate, format, 1024, { [weak self, weak candidate] buffer, _ in
                guard let candidate, buffer.format.isEqual(format) else { return }
                self?.append(buffer, converter: converter, from: candidate)
            }) { return }
            lock.withLock { engine = nil; samples.removeAll(keepingCapacity: true) }
        }
        throw CocoaError(.featureUnsupported)
    }

    /// Stop capturing and return the mono 16 kHz samples collected.
    @discardableResult
    func stop() -> [Float] {
        guard let engine else { return [] }
        OVFStopMicrophone(engine)
        return lock.withLock {
            self.engine = nil
            return samples
        }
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
        guard engine == nil else { return }
        lock.withLock { samples = [] }
    }

    var duration: TimeInterval {
        lock.withLock { Double(samples.count) / 16_000.0 }
    }

    private func append(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter, from source: AVAudioEngine) {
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
        // An in-flight callback from a discarded engine cannot join a new take.
        let accepted = lock.withLock {
            guard engine === source else { return false }
            samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: frames))
            return true
        }
        guard accepted else { return }
        if let onLevel, frames > 0 {
            var sum: Float = 0
            for i in 0..<frames { sum += channel[i] * channel[i] }
            onLevel(Double(sqrt(sum / Float(frames))))
        }
    }
}
