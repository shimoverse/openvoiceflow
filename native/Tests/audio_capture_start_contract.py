#!/usr/bin/env python3
"""Exercise AudioCapture's production start/stop with a throwing audio engine."""
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

source = (Path(__file__).resolve().parents[1] / "Sources/OpenVoiceFlow/AudioCapture.swift").read_text()


def member(signature):
    start = source.index(signature)
    opening = source.index("{", start)
    depth = 0
    for end in range(opening, len(source)):
        if source[end] == "{":
            depth += 1
        elif source[end] == "}":
            depth -= 1
            if depth == 0:
                return source[start : end + 1]
    raise AssertionError(signature)


fixture = r'''import Foundation
struct Format { var sampleRate = 48_000.0; var channelCount = 1 }
final class AVAudioConverter { init?(from: Format, to: Format) {} }
final class Input {
    var installed = false
    var installs = 0
    var removals = 0
    var format = Format()
    func outputFormat(forBus: Int) -> Format { format }
    func installTap(onBus: Int, bufferSize: Int, format: Format, block: @escaping (Int, Int) -> Void) {
        precondition(!installed, "retry installed a second tap without cleanup")
        installed = true
        installs += 1
    }
    func removeTap(onBus: Int) { precondition(installed); installed = false; removals += 1 }
}
final class Engine {
    let inputNode = Input()
    var fails = true
    var stops = 0
    func prepare() {}
    func start() throws { if fails { throw NSError(domain: "synthetic startup", code: 1) } }
    func stop() { stops += 1 }
}
final class Capture {
    let engine = Engine()
    let targetFormat = Format()
    var samples: [Float] = []
    let lock = NSLock()
    var isRunning = false
    func append(_ value: Int, converter: AVAudioConverter) {}
    __PREVIEW__
    __START__
    __STOP__
}
@main struct Probe {
    static func main() {
        let capture = Capture()
        do { try capture.start(); fatalError("startup should fail") }
        catch { precondition((error as NSError).domain == "synthetic startup") }
        precondition(!capture.engine.inputNode.installed, "throw must remove the installed tap")
        capture.engine.inputNode.format.channelCount = 0
        do { try capture.start(); fatalError("missing microphone should fail") } catch {}
        precondition(capture.engine.inputNode.installs == 1)
        capture.engine.inputNode.format = Format()
        precondition(capture.stop().isEmpty, "stop after failed start is safe")
        capture.engine.fails = false
        do { try capture.start() } catch { fatalError("retry failed: \(error)") }
        precondition(capture.engine.inputNode.installed && capture.engine.inputNode.installs == 2)
        var cursor = 0
        capture.samples = Array(repeating: 0, count: 8_000)
        precondition(capture.preview(after: &cursor) == nil)
        capture.samples = (0..<(300 * 16_000)).map { Float($0) }
        let preview = capture.preview(after: &cursor)!
        precondition(preview.count == 8 * 16_000 && preview.first == Float(292 * 16_000))
        precondition(capture.preview(after: &cursor) == nil, "unchanged samples must not be decoded again")
        capture.samples.append(-1)
        precondition(capture.preview(after: &cursor)?.last == -1)
        precondition(capture.streamFrames(from: 0, limit: 1280) == nil, "never skip ahead on a stalled stream")
        let count = capture.samples.count
        precondition(capture.streamFrames(from: count-1, limit: 1280) == [-1])
        var segment = 0
        precondition(capture.preview(after: &segment, from: count-9000)?.count == 9000)
        let full = capture.stop()
        precondition(full.count == 300 * 16_000 + 1 && full.first == 0 && full.last == -1)
        print("PASS: 5 minute take, 128000 preview frames, all 4800001 frames kept for final transcription")
        precondition(!capture.engine.inputNode.installed && capture.engine.inputNode.removals == 2)
        print("PASS: failed start unwinds tap; stop and retry remain safe")
    }
}
'''.replace("__START__", member("func start() throws")).replace("__STOP__", member("func stop() -> [Float]"))

fixture = fixture.replace("__PREVIEW__", member("func preview(") + "\n" + member("func streamFrames("))

with TemporaryDirectory() as folder:
    probe = Path(folder) / "CaptureProbe.swift"
    probe.write_text(fixture)
    executable = Path(folder) / "probe"
    subprocess.run(["swiftc", "-parse-as-library", str(probe), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
