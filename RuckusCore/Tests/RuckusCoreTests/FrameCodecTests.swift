import Foundation
import Testing
@testable import RuckusCore

@Suite("Length-prefixed framing")
struct FrameCodecTests {
    @Test func encodesBigEndianLength() {
        let frame = FrameCodec.encode(Data([0xAA, 0xBB, 0xCC]))
        #expect(Array(frame) == [0, 0, 0, 3, 0xAA, 0xBB, 0xCC])
    }

    @Test func decodesWholeFrame() throws {
        var decoder = FrameDecoder()
        let frames = try decoder.append(FrameCodec.encode(Data("hello".utf8)))
        #expect(frames == [Data("hello".utf8)])
        #expect(decoder.bufferedByteCount == 0)
    }

    @Test func reassemblesByteByByte() throws {
        var decoder = FrameDecoder()
        let stream = FrameCodec.encode(Data("one".utf8)) + FrameCodec.encode(Data("two".utf8))
        var frames: [Data] = []
        for byte in stream {
            frames += try decoder.append(Data([byte]))
        }
        #expect(frames == [Data("one".utf8), Data("two".utf8)])
    }

    @Test func splitsMergedFrames() throws {
        var decoder = FrameDecoder()
        let stream = FrameCodec.encode(Data("a".utf8)) + FrameCodec.encode(Data()) + FrameCodec.encode(Data("bc".utf8))
        let frames = try decoder.append(stream)
        #expect(frames == [Data("a".utf8), Data(), Data("bc".utf8)])
    }

    @Test func keepsPartialFrameBuffered() throws {
        var decoder = FrameDecoder()
        let frame = FrameCodec.encode(Data("partial".utf8))
        #expect(try decoder.append(frame.prefix(6)).isEmpty)
        #expect(try decoder.append(frame.dropFirst(6)) == [Data("partial".utf8)])
    }

    @Test func rejectsOversizedFrame() {
        var decoder = FrameDecoder()
        #expect(throws: ProtocolError.self) {
            try decoder.append(Data([0xFF, 0xFF, 0xFF, 0xFF]))
        }
    }
}
