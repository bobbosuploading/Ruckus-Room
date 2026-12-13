import Foundation

public enum MessageType: String, Codable, Sendable, CaseIterable {
    case hello, welcome, lobbyState, layout, input, motion, haptic, ping, pong, kick, bye
    /// Added in build 4. An older TV answers it with a protocol error and ignores it.
    case setLeader
    /// Added in build 10: per-player options such as kid mode. An older TV ignores it.
    case playerOptions
    /// Added in build 16: the leader removes a player (e.g. a stale browser copy of someone who
    /// switched to the app). An older TV answers it with a protocol error and ignores it.
    case removePlayer
}

public enum Message: Sendable, Equatable {
    case hello(Hello)
    case welcome(Welcome)
    case lobbyState(LobbyState)
    case layout(ControllerLayout)
    case input(Input)
    case motion(Motion)
    case haptic(Haptic)
    case ping(Ping)
    case pong(Pong)
    case kick(Kick)
    case bye(Bye)
    case setLeader(SetLeader)
    case playerOptions(PlayerOptions)
    case removePlayer(RemovePlayer)

    public var type: MessageType {
        switch self {
        case .hello: .hello
        case .welcome: .welcome
        case .lobbyState: .lobbyState
        case .layout: .layout
        case .input: .input
        case .motion: .motion
        case .haptic: .haptic
        case .ping: .ping
        case .pong: .pong
        case .kick: .kick
        case .bye: .bye
        case .setLeader: .setLeader
        case .playerOptions: .playerOptions
        case .removePlayer: .removePlayer
        }
    }
}

/// The one wire envelope every message travels in:
/// `{ "v": 1, "type": "input", "seq": 1042, "t": 183455.221, "from": "player-uuid", "payload": { } }`
public struct Envelope: Codable, Sendable, Equatable {
    public static let protocolVersion = 1

    /// Protocol version of the sender.
    public var v: Int
    /// Per-sender increasing counter.
    public var seq: UInt64
    /// Sender's monotonic clock in seconds.
    public var t: TimeInterval
    /// Sender's player ID (nil for the host, and for a phone before `welcome`).
    public var from: PlayerID?
    public var message: Message

    public var type: MessageType { message.type }

    public init(
        message: Message,
        seq: UInt64,
        t: TimeInterval = MonotonicClock.now(),
        from: PlayerID? = nil,
        v: Int = Envelope.protocolVersion
    ) {
        self.v = v
        self.seq = seq
        self.t = t
        self.from = from
        self.message = message
    }

    private enum CodingKeys: String, CodingKey {
        case v, type, seq, t, from, payload
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decode(Int.self, forKey: .v)
        seq = try c.decode(UInt64.self, forKey: .seq)
        t = try c.decode(TimeInterval.self, forKey: .t)
        from = try c.decodeIfPresent(PlayerID.self, forKey: .from)
        let rawType = try c.decode(String.self, forKey: .type)
        guard let type = MessageType(rawValue: rawType) else {
            throw ProtocolError.unknownMessageType(rawType)
        }
        switch type {
        case .hello: message = .hello(try c.decode(Hello.self, forKey: .payload))
        case .welcome: message = .welcome(try c.decode(Welcome.self, forKey: .payload))
        case .lobbyState: message = .lobbyState(try c.decode(LobbyState.self, forKey: .payload))
        case .layout: message = .layout(try c.decode(ControllerLayout.self, forKey: .payload))
        case .input: message = .input(try c.decode(Input.self, forKey: .payload))
        case .motion: message = .motion(try c.decode(Motion.self, forKey: .payload))
        case .haptic: message = .haptic(try c.decode(Haptic.self, forKey: .payload))
        case .ping: message = .ping(try c.decode(Ping.self, forKey: .payload))
        case .pong: message = .pong(try c.decode(Pong.self, forKey: .payload))
        case .kick: message = .kick(try c.decode(Kick.self, forKey: .payload))
        case .bye: message = .bye(try c.decode(Bye.self, forKey: .payload))
        case .setLeader: message = .setLeader(try c.decode(SetLeader.self, forKey: .payload))
        case .playerOptions: message = .playerOptions(try c.decode(PlayerOptions.self, forKey: .payload))
        case .removePlayer: message = .removePlayer(try c.decode(RemovePlayer.self, forKey: .payload))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(v, forKey: .v)
        try c.encode(type.rawValue, forKey: .type)
        try c.encode(seq, forKey: .seq)
        try c.encode(t, forKey: .t)
        try c.encodeIfPresent(from, forKey: .from)
        switch message {
        case .hello(let p): try c.encode(p, forKey: .payload)
        case .welcome(let p): try c.encode(p, forKey: .payload)
        case .lobbyState(let p): try c.encode(p, forKey: .payload)
        case .layout(let p): try c.encode(p, forKey: .payload)
        case .input(let p): try c.encode(p, forKey: .payload)
        case .motion(let p): try c.encode(p, forKey: .payload)
        case .haptic(let p): try c.encode(p, forKey: .payload)
        case .ping(let p): try c.encode(p, forKey: .payload)
        case .pong(let p): try c.encode(p, forKey: .payload)
        case .kick(let p): try c.encode(p, forKey: .payload)
        case .bye(let p): try c.encode(p, forKey: .payload)
        case .setLeader(let p): try c.encode(p, forKey: .payload)
        case .playerOptions(let p): try c.encode(p, forKey: .payload)
        case .removePlayer(let p): try c.encode(p, forKey: .payload)
        }
    }
}

public enum ProtocolError: Error, Sendable, Equatable {
    case incompatibleVersion(Int)
    case unknownMessageType(String)
    case malformed(String)
    case frameTooLarge(Int)
}

/// JSON encoding for envelopes, with the version check up front so an incompatible
/// peer gets a clear error instead of a confusing decoding failure.
public enum MessageCodec {
    private struct Header: Decodable {
        let v: Int
        let type: String
    }

    public static func encode(_ envelope: Envelope) throws -> Data {
        try JSONEncoder().encode(envelope)
    }

    public static func decode(_ data: Data) throws -> Envelope {
        let header: Header
        do {
            header = try JSONDecoder().decode(Header.self, from: data)
        } catch {
            throw ProtocolError.malformed("Missing or invalid envelope header: \(error)")
        }
        guard header.v == Envelope.protocolVersion else {
            throw ProtocolError.incompatibleVersion(header.v)
        }
        guard MessageType(rawValue: header.type) != nil else {
            throw ProtocolError.unknownMessageType(header.type)
        }
        do {
            return try JSONDecoder().decode(Envelope.self, from: data)
        } catch let error as ProtocolError {
            throw error
        } catch {
            throw ProtocolError.malformed(String(describing: error))
        }
    }
}
