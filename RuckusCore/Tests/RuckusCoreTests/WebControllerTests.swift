import Foundation
import Testing
@testable import RuckusCore

@Suite("Browser controller: HTTP, WebSocket and page")
struct WebControllerTests {
    // MARK: SHA-1 / handshake

    @Test func sha1KnownVectors() {
        func hex(_ s: String) -> String { SHA1.digest(Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }
        #expect(hex("") == "da39a3ee5e6b4b0d3255bfef95601890afd80709")
        #expect(hex("abc") == "a9993e364706816aba3e25717850c26c9cd0d89d")
        #expect(hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq") == "84983e441c3bd26ebaae4aa1f95129e5e54670f1")
    }

    @Test func acceptKeyMatchesRFCExample() {
        // RFC 6455 section 1.3.
        #expect(WebSocket.acceptKey(for: "dGhlIHNhbXBsZSBub25jZQ==") == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
    }

    // MARK: HTTP

    @Test func parsesUpgradeRequestAndKeepsLeftoverBytes() throws {
        let head = "GET /ws?x=1 HTTP/1.1\r\nHost: 192.168.1.5:8080\r\nUpgrade: websocket\r\nConnection: keep-alive, Upgrade\r\n"
            + "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n"
        let bytes = Array(head.utf8) + [0x81]
        let parsed = try #require(try HTTPRequest.parse(bytes))
        #expect(parsed.request.method == "GET")
        #expect(parsed.request.path == "/ws")
        #expect(parsed.request.header("Host") == "192.168.1.5:8080")
        #expect(parsed.request.isWebSocketUpgrade)
        #expect(parsed.headLength == head.utf8.count)
        let response = String(decoding: WebSocket.handshakeResponse(for: parsed.request), as: UTF8.self)
        #expect(response.hasPrefix("HTTP/1.1 101"))
        #expect(response.contains("Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n"))
    }

    @Test func waitsForWholeHead() throws {
        #expect(try HTTPRequest.parse(Array("GET / HTTP/1.1\r\nHost: x\r\n".utf8)) == nil)
        let page = try #require(try HTTPRequest.parse(Array("GET / HTTP/1.1\r\n\r\n".utf8)))
        #expect(page.request.path == "/")
        #expect(!page.request.isWebSocketUpgrade)
    }

    @Test func rejectsHugeHead() {
        #expect(throws: WebProtocolError.self) {
            try HTTPRequest.parse(Array(repeating: UInt8(ascii: "a"), count: HTTPRequest.maxHeadSize + 1))
        }
    }

    @Test func responseHasLengthAndCloses() {
        let text = String(decoding: HTTPResponse.make(status: 200, reason: "OK", contentType: "text/html", body: Data("hi".utf8)), as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(text.contains("Content-Length: 2\r\n"))
        #expect(text.contains("Connection: close\r\n"))
        #expect(text.hasSuffix("\r\n\r\nhi"))
    }

    // MARK: Frames

    @Test func decodesMaskedTextFrame() throws {
        var decoder = WebSocketDecoder()
        let frame = WebSocket.encodeFrame(.text, payload: Data("Hello".utf8), mask: [0x37, 0xFA, 0x21, 0x3D])
        // RFC 6455 section 5.7 example bytes.
        #expect(Array(frame) == [0x81, 0x85, 0x37, 0xFA, 0x21, 0x3D, 0x7F, 0x9F, 0x4D, 0x51, 0x58])
        #expect(try decoder.append(frame) == [.text(Data("Hello".utf8))])
        #expect(decoder.bufferedByteCount == 0)
    }

    @Test func roundTripsEveryLengthEncoding() throws {
        for size in [0, 125, 126, 65_535, 65_536, 200_000] {
            let payload = Data((0 ..< size).map { UInt8(truncatingIfNeeded: $0) })
            var decoder = WebSocketDecoder()
            let frame = WebSocket.encodeFrame(.text, payload: payload, mask: [1, 2, 3, 4])
            #expect(try decoder.append(frame) == [.text(payload)], "size \(size)")
        }
    }

    @Test func reassemblesByteByByteAndFragments() throws {
        var decoder = WebSocketDecoder()
        let stream = WebSocket.encodeFrame(.text, payload: Data("Hel".utf8), fin: false, mask: [9, 8, 7, 6])
            + WebSocket.encodeFrame(.ping, payload: Data("p".utf8), mask: [1, 1, 1, 1])
            + WebSocket.encodeFrame(.continuation, payload: Data("lo".utf8), mask: [5, 5, 5, 5])
            + WebSocket.closeFrame(code: 1001)
        var events: [WebSocketDecoder.Event] = []
        for byte in stream {
            events += try decoder.append(Data([byte]))
        }
        #expect(events == [.ping(Data("p".utf8)), .text(Data("Hello".utf8)), .close(code: 1001)])
    }

    @Test func serverFramesAreUnmasked() {
        let frame = WebSocket.textFrame(Data("{}".utf8))
        #expect(Array(frame) == [0x81, 0x02, UInt8(ascii: "{"), UInt8(ascii: "}")])
    }

    @Test func rejectsOversizedMessage() {
        var decoder = WebSocketDecoder()
        var header = Data([0x81, 0xFF])
        header.append(contentsOf: [0, 0, 0, 0, 0x7F, 0xFF, 0xFF, 0xFF])
        #expect(throws: WebProtocolError.self) { try decoder.append(header) }
    }

    @Test func envelopeSurvivesTheSocket() throws {
        // What the page sends for a buzz: same JSON envelope the app uses.
        let json = #"{"v":1,"type":"input","seq":7,"t":1733000000.123,"from":"abc","payload":{"layoutID":"lobby-buzz","value":{"kind":"tap"}}}"#
        var decoder = WebSocketDecoder()
        let events = try decoder.append(WebSocket.encodeFrame(.text, payload: Data(json.utf8), mask: [0xA, 0xB, 0xC, 0xD]))
        guard case .text(let data) = try #require(events.first) else { Issue.record("not text"); return }
        let envelope = try MessageCodec.decode(data)
        #expect(envelope.message == .input(Input(layoutID: "lobby-buzz", value: .tap)))
        #expect(envelope.from == PlayerID("abc"))
    }

    // MARK: Page

    @Test func pageIsBundledAndGetsConfig() throws {
        let template = try #require(WebController.template())
        #expect(template.contains(WebController.configMarker))
        let page = String(decoding: WebController.render(template: template, config: .init(roomName: "Room </script> 1", appLink: "https://example.com/x")), as: UTF8.self)
        #expect(!page.contains(WebController.configMarker))
        #expect(page.contains(#""roomName":"Room <\/script> 1""#))
        #expect(page.contains(#""appLink":"https:\/\/example.com\/x""#))
    }

    @Test func pageRendersEveryLayoutKind() throws {
        let template = try #require(WebController.template())
        for kind in ControllerLayout.Kind.allCases {
            #expect(template.contains("    \(kind.rawValue)(l)"), "controller.html has no renderer for \(kind.rawValue)")
        }
    }

    @Test func pageSupportsKidMode() throws {
        let template = try #require(WebController.template())
        #expect(template.contains("send(\"playerOptions\""), "The page should tell the TV about kid mode")
        #expect(template.contains("layout.choices"), "The page should show kid word buttons on text input")
        #expect(template.contains("layout.choicesLockedFor"), "The page should lock kid word buttons after a wrong tap")
    }

    @Test func pageLetsTheLeaderRemovePlayersAndSendsIPhonesToTheApp() throws {
        let template = try #require(WebController.template())
        #expect(template.contains("send(\"removePlayer\""), "The leader's sheet should be able to remove a player")
        #expect(template.contains("getAppScreen()"), "iPhone visitors should see the app prompt before the join form")
    }

    #if canImport(Network)
    @Test func picksTheLANAddress() {
        #expect(LocalAddress.pick(from: [("lo0", "127.0.0.1"), ("utun0", "10.8.0.2"), ("en1", "192.168.1.23")]) == "192.168.1.23")
        #expect(LocalAddress.pick(from: [("en0", "169.254.3.4"), ("en1", "10.0.0.7")]) == "10.0.0.7")
        #expect(LocalAddress.pick(from: [("en0", "192.168.1.2"), ("en1", "192.168.1.3")]) == "192.168.1.2")
        #expect(LocalAddress.pick(from: []) == nil)
    }
    #endif
}
