import Foundation

/// Stable identity for a player within a room. Assigned by the host in `welcome`.
public struct PlayerID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public static func random() -> PlayerID {
        PlayerID(UUID().uuidString.lowercased())
    }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }
}

public enum PlayerColor: String, Codable, Sendable, CaseIterable {
    case red, orange, yellow, green, teal, blue, purple, pink
    /// Added in build 13 for rooms of 9 to 12. A phone from before build 13 can't read these,
    /// so the TV only falls back to them once the first eight are taken (see
    /// `HostSession.uniqueColor`). Everyone should be on build 13 or later for 9+ players.
    case lime, brown, navy, maroon

    /// The colors every app version knows.
    public static let classic: [PlayerColor] = [.red, .orange, .yellow, .green, .teal, .blue, .purple, .pink]

    /// A color from a newer app version reads as teal instead of failing the whole message.
    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PlayerColor(rawValue: raw) ?? .teal
    }
}

public struct Player: Identifiable, Codable, Sendable, Equatable {
    public let id: PlayerID
    public var name: String
    public var color: PlayerColor
    public var score: Int
    public var isVIP: Bool
    public var isConnected: Bool
    public var isReady: Bool
    /// Score in the last finished game (nil until one finishes). Added in build 5.
    public var lastGameScore: Int?
    /// Sum of all finished games since the TV app started. Added in build 5.
    public var totalScore: Int?
    /// Kid mode, set from the phone with `PlayerOptions`. Added in build 10.
    public var isKid: Bool?
    /// Age band, set from the phone with `PlayerOptions`. Added in build 12. Only ever on the
    /// local network (phone → TV → lobby state); never stored or sent anywhere else.
    public var ageBand: AgeBand?

    public init(
        id: PlayerID,
        name: String,
        color: PlayerColor,
        score: Int = 0,
        isVIP: Bool = false,
        isConnected: Bool = true,
        isReady: Bool = false,
        lastGameScore: Int? = nil,
        totalScore: Int? = nil,
        isKid: Bool? = nil,
        ageBand: AgeBand? = nil
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.score = score
        self.isVIP = isVIP
        self.isConnected = isConnected
        self.isReady = isReady
        self.lastGameScore = lastGameScore
        self.totalScore = totalScore
        self.isKid = isKid
        self.ageBand = ageBand
    }

    /// The player's age band. A phone from before build 12 only says "kid mode", which plays
    /// like 7–9 (the old kid mode).
    public var band: AgeBand { ageBand ?? (isKid == true ? .sevenToNine : .grownUp) }

    /// True for any band under 13 (or kid mode from an older phone).
    public var kid: Bool { band.isKid }
}
