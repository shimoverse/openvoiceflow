import Foundation

/// Length-prefixed binary messages over anonymous pipes. Never put speech or
/// text in command-line arguments, temporary files, or diagnostic logs.
enum SpeechFrames {
    enum Failure: Error { case invalidFrame }

    static func read(_ input: FileHandle, limit: Int) throws -> Data {
        func exactly(_ size: Int) throws -> Data {
            var data = Data()
            while data.count < size {
                guard let part = try input.read(upToCount: size - data.count), !part.isEmpty else {
                    throw Failure.invalidFrame
                }
                data.append(part)
            }
            return data
        }
        let length = try exactly(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian }
        guard length <= limit else { throw Failure.invalidFrame }
        return try exactly(Int(length))
    }

    static func send(_ data: Data, to output: FileHandle) throws {
        guard var length = UInt32(exactly: data.count)?.littleEndian else { throw Failure.invalidFrame }
        try withUnsafeBytes(of: &length) { try output.write(contentsOf: $0) }
        try output.write(contentsOf: data)
    }
}
