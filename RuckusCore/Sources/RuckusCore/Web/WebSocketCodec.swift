import Foundation

// The small slice of HTTP/1.1 and WebSocket (RFC 6455) the TV needs to serve the browser
// controller: one page over plain HTTP, then one WebSocket per phone carrying the same JSON
// envelopes the app sends (one envelope per text message). No Network.framework in here, so
// it's all unit-testable; `WebHostTransport` does the sockets.

public enum WebProtocolError: Error, Sendable, Equatable {
    case badRequest(String)
    case headTooLarge
    case messageTooLarge(Int)
    case protocolViolation(String)
}

/// The head of an HTTP request (request line + headers). Bodies aren't needed.
public struct HTTPRequest: Sendable, Equatable {
    public static let maxHeadSize = 16 * 1024

    public var method: String
    /// The path without any query string, e.g. "/ws".
    public var path: String
    /// Header names lowercased.
    public var headers: [String: String]

    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }

    /// True for a browser asking to open a WebSocket.
    public var isWebSocketUpgrade: Bool {
        method == "GET"
            && header("upgrade")?.lowercased().contains("websocket") == true
            && header("connection")?.lowercased().contains("upgrade") == true
            && header("sec-websocket-key") != nil
    }

    /// Parses the request head at the start of `buffer`. Returns nil while the head is
    /// incomplete; otherwise the request and how many bytes the head took (including the
    /// blank line), so anything after it can be kept.
    public static func parse(_ buffer: [UInt8]) throws -> (request: HTTPRequest, headLength: Int)? {
        guard let end = headEnd(in: buffer) else {
            if buffer.count > maxHeadSize { throw WebProtocolError.headTooLarge }
            return nil
        }
        guard end <= maxHeadSize else { throw WebProtocolError.headTooLarge }
        guard let text = String(bytes: buffer[0 ..< end], encoding: .utf8) else {
            throw WebProtocolError.badRequest("Head isn't UTF-8")
        }
        var lines = text.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: true)
        guard requestLine.count >= 2 else {
            throw WebProtocolError.badRequest("Bad request line")
        }
        var headers: [String: String] = [:]
        for line in lines where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = headers[name].map { "\($0), \(value)" } ?? value
        }
        let target = String(requestLine[1])
        let path = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? "/"
        return (HTTPRequest(method: String(requestLine[0]).uppercased(), path: path.isEmpty ? "/" : path, headers: headers), end + 4)
    }

    /// Index of the "\r\n\r\n" that ends the head, if present.
    private static func headEnd(in buffer: [UInt8]) -> Int? {
        guard buffer.count >= 4 else { return nil }
        for i in 0 ... buffer.count - 4
        where buffer[i] == 13 && buffer[i + 1] == 10 && buffer[i + 2] == 13 && buffer[i + 3] == 10 {
            return i
        }
        return nil
    }
}

public enum HTTPResponse {
    /// A complete response that closes the connection afterwards.
    public static func make(status: Int, reason: String, contentType: String? = nil, body: Data = Data()) -> Data {
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        if let contentType {
            head += "Content-Type: \(contentType)\r\n"
        }
        head += "Content-Length: \(body.count)\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "Connection: close\r\n\r\n"
        return Data(head.utf8) + body
    }
}

public enum WebSocket {
    static let magicGUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
    /// Generous for drawing batches, like `FrameCodec.maxFrameSize`.
    public static let maxMessageSize = FrameCodec.maxFrameSize

    public enum Opcode: UInt8, Sendable {
        case continuation = 0x0, text = 0x1, binary = 0x2, close = 0x8, ping = 0x9, pong = 0xA

        var isControl: Bool { rawValue & 0x8 != 0 }
    }

    /// `Sec-WebSocket-Accept` for a client's `Sec-WebSocket-Key`.
    public static func acceptKey(for key: String) -> String {
        Data(SHA1.digest(Data((key.trimmingCharacters(in: .whitespaces) + magicGUID).utf8))).base64EncodedString()
    }

    /// The 101 response that switches the connection to WebSocket.
    public static func handshakeResponse(for request: HTTPRequest) -> Data {
        let accept = acceptKey(for: request.header("sec-websocket-key") ?? "")
        let head = "HTTP/1.1 101 Switching Protocols\r\n"
            + "Upgrade: websocket\r\n"
            + "Connection: Upgrade\r\n"
            + "Sec-WebSocket-Accept: \(accept)\r\n\r\n"
        return Data(head.utf8)
    }

    /// One frame. Servers send unmasked frames; `mask` is for tests acting as a browser.
    public static func encodeFrame(_ opcode: Opcode, payload: Data, fin: Bool = true, mask: [UInt8]? = nil) -> Data {
        var frame = Data()
        frame.append((fin ? 0x80 : 0) | opcode.rawValue)
        let maskBit: UInt8 = mask == nil ? 0 : 0x80
        let count = payload.count
        if count < 126 {
            frame.append(maskBit | UInt8(count))
        } else if count <= 0xFFFF {
            frame.append(maskBit | 126)
            frame.append(UInt8(count >> 8))
            frame.append(UInt8(count & 0xFF))
        } else {
            frame.append(maskBit | 127)
            for shift in stride(from: 56, through: 0, by: -8) {
                frame.append(UInt8(truncatingIfNeeded: UInt64(count) >> UInt64(shift)))
            }
        }
        if let mask {
            precondition(mask.count == 4)
            frame.append(contentsOf: mask)
            frame.append(contentsOf: payload.enumerated().map { $0.element ^ mask[$0.offset % 4] })
        } else {
            frame.append(payload)
        }
        return frame
    }

    public static func textFrame(_ payload: Data) -> Data {
        encodeFrame(.text, payload: payload)
    }

    public static func closeFrame(code: UInt16 = 1000, reason: String = "") -> Data {
        var payload = Data([UInt8(code >> 8), UInt8(code & 0xFF)])
        payload.append(Data(reason.utf8.prefix(120)))
        return encodeFrame(.close, payload: payload)
    }
}

/// Turns bytes from a browser into whole WebSocket messages, reassembling fragments and
/// unmasking. Control frames (ping, pong, close) come out as soon as they arrive.
public struct WebSocketDecoder: Sendable {
    public enum Event: Sendable, Equatable {
        case text(Data)
        case binary(Data)
        case ping(Data)
        case pong(Data)
        case close(code: UInt16?)
    }

    private var buffer: [UInt8] = []
    private var fragments: Data?
    private var fragmentOpcode: WebSocket.Opcode?

    public init() {}

    public var bufferedByteCount: Int { buffer.count }

    public mutating func append(_ data: Data) throws -> [Event] {
        buffer.append(contentsOf: data)
        var events: [Event] = []
        while let event = try nextFrame() {
            if let event { events.append(event) }
        }
        return events
    }

    /// nil: need more bytes. `.some(nil)`: consumed a frame that isn't a whole message yet.
    private mutating func nextFrame() throws -> Event?? {
        guard buffer.count >= 2 else { return nil }
        let fin = buffer[0] & 0x80 != 0
        guard buffer[0] & 0x70 == 0 else { throw WebProtocolError.protocolViolation("Reserved bits set") }
        guard let opcode = WebSocket.Opcode(rawValue: buffer[0] & 0x0F) else {
            throw WebProtocolError.protocolViolation("Unknown opcode \(buffer[0] & 0x0F)")
        }
        let masked = buffer[1] & 0x80 != 0
        var length = UInt64(buffer[1] & 0x7F)
        var offset = 2
        if length == 126 {
            guard buffer.count >= 4 else { return nil }
            length = UInt64(buffer[2]) << 8 | UInt64(buffer[3])
            offset = 4
        } else if length == 127 {
            guard buffer.count >= 10 else { return nil }
            length = buffer[2 ..< 10].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            offset = 10
        }
        guard length <= UInt64(WebSocket.maxMessageSize) else {
            throw WebProtocolError.messageTooLarge(Int(clamping: length))
        }
        if opcode.isControl, length > 125 || !fin {
            throw WebProtocolError.protocolViolation("Bad control frame")
        }
        var mask: [UInt8]?
        if masked {
            guard buffer.count >= offset + 4 else { return nil }
            mask = Array(buffer[offset ..< offset + 4])
            offset += 4
        }
        let total = offset + Int(length)
        guard buffer.count >= total else { return nil }

        var payload = Array(buffer[offset ..< total])
        if let mask {
            for i in payload.indices {
                payload[i] ^= mask[i % 4]
            }
        }
        buffer.removeFirst(total)
        let data = Data(payload)

        switch opcode {
        case .ping:
            return .some(Event.ping(data))
        case .pong:
            return .some(Event.pong(data))
        case .close:
            let code = payload.count >= 2 ? UInt16(payload[0]) << 8 | UInt16(payload[1]) : nil
            return .some(Event.close(code: code))
        case .text, .binary:
            guard fragments == nil else {
                throw WebProtocolError.protocolViolation("New message inside a fragmented one")
            }
            if fin {
                return .some(opcode == .text ? Event.text(data) : Event.binary(data))
            }
            fragments = data
            fragmentOpcode = opcode
            return .some(nil)
        case .continuation:
            guard var collected = fragments, let first = fragmentOpcode else {
                throw WebProtocolError.protocolViolation("Continuation without a message")
            }
            collected.append(data)
            guard collected.count <= WebSocket.maxMessageSize else {
                throw WebProtocolError.messageTooLarge(collected.count)
            }
            guard fin else {
                fragments = collected
                return .some(nil)
            }
            fragments = nil
            fragmentOpcode = nil
            return .some(first == .text ? Event.text(collected) : Event.binary(collected))
        }
    }
}
