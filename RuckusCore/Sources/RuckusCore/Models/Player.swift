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
}

public struct Player: Identifiable, Codable, Sendable, Equatable {
    public let id: PlayerID
    public var name: String
    public var color: PlayerColor
    public var score: Int
    public var isVIP: Bool
    public var isConnected: Bool
    public var isReady: Bool

    public init(
        id: PlayerID,
        name: String,
        color: PlayerColor,
        score: Int = 0,
        isVIP: Bool = false,
        isConnected: Bool = true,
        isReady: Bool = false
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.score = score
        self.isVIP = isVIP
        self.isConnected = isConnected
        self.isReady = isReady
    }
}
