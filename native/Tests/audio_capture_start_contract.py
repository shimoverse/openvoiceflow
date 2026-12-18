#!/usr/bin/env python3
"""Exercise AudioCapture's production start/stop with a throwing audio engine."""
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

native = Path(__file__).resolve().parents[1]
source = (native / "Sources/OpenVoiceFlow/AudioCapture.swift").read_text()

fixture = r'''
extension AudioCapture {
    func checkPreview() {
        let capture = self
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
    }
}

@main struct Probe {
    static func main() throws {
        for failure in [MicFailure.missing, .install, .changed, .prepare, .start] {
            var attempts = 0
            let installs = TestInstalls(), removes = TestRemovals(), stops = TestStops()
            let capture = AudioCapture { attempts += 1; return TestMicrophone(failure) }
            do { try capture.start(); fatalError("persistent failure should fail") }
            catch { precondition(attempts == 2 && capture.stop().isEmpty) }
            let tapped = failure != .missing && failure != .install
            precondition(TestInstalls() - installs == (failure == .missing ? 0 : 2))
            precondition(TestRemovals() - removes == (tapped ? 2 : 0))
            precondition(TestStops() - stops == (tapped ? 2 : 0))
        }
        var remaining: [MicFailure] = [.install, .remove, .none]
        let capture = AudioCapture { TestMicrophone(remaining.removeFirst()) }
        try capture.start()
        try capture.start() // A repeat must never attach a second tap.
        precondition(remaining.count == 1)
        let stops = TestStops()
        capture.checkPreview()
        precondition(TestStops() == stops + 1)
        try capture.start()
        precondition(remaining.isEmpty && capture.stop().isEmpty)
        print("PASS: Objective-C tap exception, fresh retry, route change, missing mic, prepare, start and teardown")
    }
}
'''

with TemporaryDirectory() as folder:
    root = Path(folder)
    probe = root / "CaptureProbe.swift"
    probe.write_text(source + fixture)
    executable = root / "probe"
    subprocess.run(["bash", native / "scripts/build-microphone.sh", root / "mic.o"], check=True)
    subprocess.run(["clang", "-fobjc-arc", "-fobjc-exceptions", "-fmodules", "-c",
                    native / "Tests/MicrophoneFixture.m", "-o", root / "fake.o"], check=True)
    subprocess.run(["swiftc", "-parse-as-library", "-I", native / "Sources/MicrophoneSupport/include",
                    "-import-objc-header", native / "Tests/MicrophoneFixture.h",
                    probe, root / "mic.o", root / "fake.o", "-o", executable], check=True)
    subprocess.run([executable], check=True)
