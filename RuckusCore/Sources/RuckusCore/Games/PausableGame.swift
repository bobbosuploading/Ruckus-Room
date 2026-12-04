import Foundation

/// What the TV's pause menu, results screen and leader controls need from any game, so
/// `RoomDirector` can run every game the same way.
@MainActor
public protocol PausableGame: PartyGame {
    /// Paused from the remote or waiting for a dropped player.
    var isPaused: Bool { get }
    /// Paused from the remote or a player's phone (`RoomDirector` keeps who).
    var isManuallyPaused: Bool { get }
    /// Dropped players the game is waiting for.
    var waitingFor: Set<PlayerID> { get }
    var scores: [PlayerID: Int] { get }
    /// Everyone still in the room, best score first.
    var standings: [Standing] { get }
    /// Label for the pause menu's skip button ("Skip question", "Skip turn"); nil when
    /// there's nothing to skip right now.
    var skipLabel: String? { get }
    /// Seconds left on the clock players are racing right now (answering, buzzing in,
    /// drawing), or nil between rounds. The TV ticks over the last few seconds.
    var countdownTimeLeft: TimeInterval? { get }
    /// Headline for the results screen when the default ("Ada wins!" / "It's a tie!") is
    /// wrong, e.g. a team win. Nil uses the default.
    var resultsTitle: String? { get }
    /// "Skip" while waiting for dropped players: they sit out until they reconnect.
    func skipWaiting(now: TimeInterval)
    /// The pause menu's skip button.
    func skip(now: TimeInterval)
}

extension PausableGame {
    public var resultsTitle: String? { nil }
}

extension TriviaGame: PausableGame {
    public var skipLabel: String? { phase == .question ? "Skip question" : nil }

    /// The question clock, or the buzzer's own clock while someone is answering.
    public var countdownTimeLeft: TimeInterval? {
        guard phase == .question, !isReading else { return nil }
        return buzzerTimeLeft ?? questionTimeLeft
    }

    public func skip(now: TimeInterval) {
        skipQuestion(now: now)
    }
}
