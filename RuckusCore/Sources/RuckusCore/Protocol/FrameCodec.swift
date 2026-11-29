import Foundation

/// Length-prefixed framing for the reliable (TCP) channel:
/// a 4-byte big-endian payload length followed by the payload (one JSON envelope).
public enum FrameCodec {
    /// Generous for drawing batches; anything larger is a bug or an attack.
    public static let maxFrameSize = 1 << 20

    public static func encode(_ payload: Data) -> Data {
        var frame = Data(capacity: 4 + payload.count)
        withUnsafeBytes(of: UInt32(payload.count).bigEndian) { frame.append(contentsOf: $0) }
        frame.append(payload)
        return frame
    }
}

/// Reassembles frames from arbitrary TCP chunks (which may split or merge frames).
public struct FrameDecoder: Sendable {
    private var buffer = Data()

    public init() {}

    public var bufferedByteCount: Int { buffer.count }

    /// Appends received bytes and returns every complete frame now available, in order.
    public mutating func append(_ data: Data) throws -> [Data] {
        buffer.append(data)
        var frames: [Data] = []
        while buffer.count >= 4 {
            let start = buffer.startIndex
            let length = buffer[start ..< start + 4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            guard Int(length) <= FrameCodec.maxFrameSize else {
                throw ProtocolError.frameTooLarge(Int(length))
            }
            let total = 4 + Int(length)
            guard buffer.count >= total else { break }
            frames.append(Data(buffer[start + 4 ..< start + total]))
            buffer = Data(buffer.dropFirst(total))
        }
        return frames
    }
}
