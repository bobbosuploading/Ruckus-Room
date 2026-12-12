import Foundation

// Payloads for each message type. See SPEC.md section 5.
// Compatibility rule: `hello`, `welcome`, and `kick` must stay decodable across protocol
// versions so an old phone can always be told to update.

/// phone → TV
public struct Hello: Codable, Sendable, Equatable {
    public var name: String
    public var color: PlayerColor
    public var appVersion: String
    public var rejoinToken: String?

    public init(name: String, color: PlayerColor, appVersion: String, rejoinToken: String? = nil) {
        self.name = name
        self.color = color
        self.appVersion = appVersion
        self.rejoinToken = rejoinToken
    }
}

/// TV → phone
public struct Welcome: Codable, Sendable, Equatable {
    public var playerID: PlayerID
    public var rejoinToken: String
    public var roomName: String

    public init(playerID: PlayerID, rejoinToken: String, roomName: String) {
        self.playerID = playerID
        self.rejoinToken = rejoinToken
        self.roomName = roomName
    }
}

/// TV → all
public struct LobbyState: Codable, Sendable, Equatable {
    public var players: [Player]

    public init(players: [Player]) {
        self.players = players
    }

    public var vip: Player? { players.first(where: \.isVIP) }
}

/// phone → TV. `layoutID` echoes the layout the input was made on.
public struct Input: Codable, Sendable, Equatable {
    public var layoutID: String
    public var value: InputValue

    public init(layoutID: String, value: InputValue) {
        self.layoutID = layoutID
        self.value = value
    }
}

public struct StrokePoint: Codable, Sendable, Equatable {
    /// Normalized 0...1 canvas coordinates, so phone screen size doesn't matter.
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct Stroke: Codable, Sendable, Equatable {
    /// Stroke number within the drawing; batches of the same stroke share an id.
    public var id: Int
    public var color: String
    public var width: Double
    public var points: [StrokePoint]
    /// True on the batch that ends the stroke (finger lifted).
    public var isEnd: Bool

    public init(id: Int, color: String, width: Double, points: [StrokePoint], isEnd: Bool) {
        self.id = id
        self.color = color
        self.width = width
        self.points = points
        self.isEnd = isEnd
    }
}

public enum InputValue: Codable, Sendable, Equatable {
    case button(id: String)
    case tap
    case text(String)
    case strokes([Stroke])
    case vote(optionID: String)
    case ready(Bool)

    private enum Kind: String, Codable {
        case button, tap, text, strokes, vote, ready
    }

    private enum CodingKeys: String, CodingKey {
        case kind, id, text, strokes, optionID, ready
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(Kind.self, forKey: .kind) {
        case .button: self = .button(id: try c.decode(String.self, forKey: .id))
        case .tap: self = .tap
        case .text: self = .text(try c.decode(String.self, forKey: .text))
        case .strokes: self = .strokes(try c.decode([Stroke].self, forKey: .strokes))
        case .vote: self = .vote(optionID: try c.decode(String.self, forKey: .optionID))
        case .ready: self = .ready(try c.decode(Bool.self, forKey: .ready))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .button(let id):
            try c.encode(Kind.button, forKey: .kind)
            try c.encode(id, forKey: .id)
        case .tap:
            try c.encode(Kind.tap, forKey: .kind)
        case .text(let text):
            try c.encode(Kind.text, forKey: .kind)
            try c.encode(text, forKey: .text)
        case .strokes(let strokes):
            try c.encode(Kind.strokes, forKey: .kind)
            try c.encode(strokes, forKey: .strokes)
        case .vote(let optionID):
            try c.encode(Kind.vote, forKey: .kind)
            try c.encode(optionID, forKey: .optionID)
        case .ready(let ready):
            try c.encode(Kind.ready, forKey: .kind)
            try c.encode(ready, forKey: .ready)
        }
    }
}

/// phone → TV. Gravity-based tilt, each axis roughly -1...1.
public struct Motion: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// TV → one
public struct Haptic: Codable, Sendable, Equatable {
    public var style: HapticStyle
    /// A longer buzz for a big moment. Optional so older phones (which play `style`) still
    /// decode it; a pattern this build doesn't know decodes as nil and `style` plays instead.
    public var pattern: HapticPattern?

    public init(style: HapticStyle, pattern: HapticPattern? = nil) {
        self.style = style
        self.pattern = pattern
    }

    private enum CodingKeys: String, CodingKey { case style, pattern }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        style = try container.decode(HapticStyle.self, forKey: .style)
        pattern = (try? container.decodeIfPresent(HapticPattern.self, forKey: .pattern)) ?? nil
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(style, forKey: .style)
        try container.encodeIfPresent(pattern, forKey: .pattern)
    }
}

/// TV → phone, every 2 s. `lastRTT` lets the phone display its own ping.
public struct Ping: Codable, Sendable, Equatable {
    public var id: UInt64
    /// Host monotonic clock when sent.
    public var hostTime: TimeInterval
    public var lastRTT: TimeInterval?

    public init(id: UInt64, hostTime: TimeInterval, lastRTT: TimeInterval? = nil) {
        self.id = id
        self.hostTime = hostTime
        self.lastRTT = lastRTT
    }
}

/// phone → TV, in reply to `ping`.
public struct Pong: Codable, Sendable, Equatable {
    public var id: UInt64
    /// Echo of `Ping.hostTime`.
    public var hostTime: TimeInterval
    /// Phone monotonic clock when replying.
    public var peerTime: TimeInterval

    public init(id: UInt64, hostTime: TimeInterval, peerTime: TimeInterval) {
        self.id = id
        self.hostTime = hostTime
        self.peerTime = peerTime
    }
}

public enum KickReason: String, Codable, Sendable {
    case updateRequired, roomFull, removedByHost, gameEnded
}

/// TV → phone
public struct Kick: Codable, Sendable, Equatable {
    public var reason: KickReason
    public var message: String

    public init(reason: KickReason, message: String) {
        self.reason = reason
        self.message = message
    }
}

/// phone → TV: leaving on purpose (don't hold the slot).
public struct Bye: Codable, Sendable, Equatable {
    public var reason: String?

    public init(reason: String? = nil) {
        self.reason = reason
    }
}

/// phone → TV: the leader (VIP) hands the role to another player. The TV ignores it
/// unless it comes from the current leader.
public struct SetLeader: Codable, Sendable, Equatable {
    public var playerID: PlayerID

    public init(playerID: PlayerID) {
        self.playerID = playerID
    }
}

/// phone → TV: leader only. Removes another player from the room, connected or not. The TV
/// checks that the sender is the leader.
public struct RemovePlayer: Codable, Sendable, Equatable {
    public var playerID: PlayerID

    public init(playerID: PlayerID) {
        self.playerID = playerID
    }
}

/// phone → TV: this player's own options. Sent after every `welcome` (so a rejoin keeps
/// them) and whenever they change. Fields are optional so more can be added later.
public struct PlayerOptions: Codable, Sendable, Equatable {
    /// Kid mode: easier spelling in word games (close-enough guesses count, first letter
    /// shown, word buttons to tap) and two answers instead of four in trivia.
    public var isKid: Bool?
    /// Age band ("Who's playing?"). Added in build 12; an older TV ignores it and uses `isKid`,
    /// so new phones send both. Stays on the local network.
    public var ageBand: AgeBand?

    public init(isKid: Bool? = nil, ageBand: AgeBand? = nil) {
        self.isKid = isKid
        self.ageBand = ageBand
    }
}
