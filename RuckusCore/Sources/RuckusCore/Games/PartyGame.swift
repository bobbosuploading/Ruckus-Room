import Foundation

/// Name and player limits shown in the TV's game picker.
public struct GameInfo: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var tagline: String
    public var minPlayers: Int
    public var maxPlayers: Int
    /// Split-second reactions decide it (buzzers, reaction races). The TV notes that the
    /// iPhone app is a bit quicker than the browser controller for these.
    public var isFastReaction: Bool
    /// Offered when the TV's crowd is Kids. Off by default, so a new game has to opt in.
    public var isKidFriendly: Bool
    /// Which row of the game picker it sits in.
    public var category: GameCategory

    public init(id: String, name: String, tagline: String, category: GameCategory = .party, minPlayers: Int = 1, maxPlayers: Int = 12, isFastReaction: Bool = false, isKidFriendly: Bool = false) {
        self.id = id
        self.name = name
        self.tagline = tagline
        self.minPlayers = minPlayers
        self.maxPlayers = maxPlayers
        self.isFastReaction = isFastReaction
        self.isKidFriendly = isKidFriendly
        self.category = category
    }

    /// Whether the lobby offers this game for `crowd`.
    public func isOffered(for crowd: Crowd) -> Bool {
        crowd != .kids || isKidFriendly
    }

    /// Whether `count` players fit this game's player limits.
    public func fits(playerCount count: Int) -> Bool {
        (minPlayers...max(minPlayers, maxPlayers)).contains(count)
    }

    /// "2–12 players" style text for the picker.
    public var playerRange: String {
        minPlayers == maxPlayers ? "\(minPlayers) players" : "\(minPlayers)–\(maxPlayers) players"
    }
}

/// Sounds a game asks the TV to play. The TV decides what they sound like.
public enum GameSound: Sendable, Equatable {
    /// A player's buzz, pitched by their color.
    case buzz(PlayerColor)
    /// Someone locked in an answer.
    case lockIn
    case correct
    case wrong
    case timeUp
    case gameOver
    /// A clock tick over a timer's last few seconds (the TV decides when, from
    /// `PausableGame.countdownTimeLeft`).
    case countdown(secondsLeft: Int)
    /// Dice rattling and landing (board and dice games).
    case diceRoll
    /// A short rattle, repeated while someone shakes the dice before rolling.
    case diceShake
    /// A piece knocked back to its start: crash, then a whistle as it flies home.
    case knockout
    /// A surprise square: a rising "ta-da".
    case surprise
    /// A big cartoon explosion: a boom, crackle and debris (the potato popping).
    case explosion
    /// A sizzling fuse tick. The TV plays these closer together as `heat` (0...1) rises.
    case fuseTick(heat: Double)
    /// "GO!": an air-horn blast when a race starts.
    case go
    /// Someone is out of the game: a falling "wah-wah" with a thud.
    case eliminated
}

/// What a game can do to the room. The TV implements it on top of `HostSession`; tests use a fake.
/// Games never touch sockets or the transport.
@MainActor
public protocol GameContext: AnyObject {
    /// Everyone in the room, in join order, including players whose spot is held after a drop.
    var players: [Player] { get }
    func showLayout(_ layout: ControllerLayout, to player: PlayerID)
    func playHaptic(_ style: HapticStyle, for player: PlayerID)
    /// A longer buzz for a big moment (the potato blowing up on you, winning).
    func playHapticPattern(_ pattern: HapticPattern, for player: PlayerID)
    /// A phone's timestamp in host time (offset-corrected). Nil until that phone's clock syncs.
    func hostTime(of envelope: Envelope, from player: PlayerID) -> TimeInterval?
    /// Replaces the scores shown in the lobby state.
    func setScores(_ scores: [PlayerID: Int])
    func play(_ sound: GameSound)
    /// The game reached its results screen.
    func gameDidFinish()
}

extension GameContext {
    /// Contexts without pattern support play the pattern's fallback style.
    public func playHapticPattern(_ pattern: HapticPattern, for player: PlayerID) {
        playHaptic(pattern.fallbackStyle, for: player)
    }
}

/// A game module on the TV. The TV calls `tick` several times a second with the host's
/// monotonic time, so games keep no timers of their own and tests can drive time directly.
@MainActor
public protocol PartyGame: AnyObject {
    static var info: GameInfo { get }
    func start(now: TimeInterval)
    func handle(_ envelope: Envelope, from player: PlayerID, now: TimeInterval)
    func tick(now: TimeInterval)
    /// What a phone should show right now (also used when a player joins or rejoins mid-game).
    func layout(for player: Player) -> ControllerLayout
    /// Remote's Play/Pause.
    func setPaused(_ paused: Bool, now: TimeInterval)
    var isFinished: Bool { get }
}

/// One row of a leaderboard. Tied scores share a place.
public struct Standing: Sendable, Equatable, Identifiable {
    public var player: Player
    public var score: Int
    public var place: Int
    public var id: PlayerID { player.id }

    public static func rank(_ players: [Player], scores: [PlayerID: Int]) -> [Standing] {
        let sorted = players.enumerated().sorted { a, b in
            let sa = scores[a.element.id] ?? 0, sb = scores[b.element.id] ?? 0
            return sa != sb ? sa > sb : a.offset < b.offset
        }.map(\.element)
        var result: [Standing] = []
        for (index, player) in sorted.enumerated() {
            let score = scores[player.id] ?? 0
            let place = result.last.map { $0.score == score ? $0.place : index + 1 } ?? 1
            result.append(Standing(player: player, score: score, place: place))
        }
        return result
    }

    /// "1st", "2nd", "3rd", "4th"…
    public static func ordinal(_ n: Int) -> String {
        let suffix: String
        switch (n % 10, n % 100) {
        case (_, 11...13): suffix = "th"
        case (1, _): suffix = "st"
        case (2, _): suffix = "nd"
        case (3, _): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }
}
