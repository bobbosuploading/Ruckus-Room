import Foundation
import Observation

/// Tap Frenzy, decided on the TV: everyone mashes a big button on their phone for a few
/// seconds; every tap counts. Several rounds, and the total wins. No reading needed, so it
/// suits young kids. Kids' taps count a bit more, the younger the more (`Player.band`).
///
/// Taps are timed by when the finger hit the phone (offset-corrected), so a tap made just
/// before the buzzer still counts even if it arrives a moment late.
@MainActor
@Observable
public final class TapFrenzyGame: PausableGame {
    public struct Settings: Sendable, Equatable {
        public var rounds: Int
        public var introTime: TimeInterval
        /// "3, 2, 1" before each round.
        public var readyTime: TimeInterval
        public var tapTime: TimeInterval
        public var revealTime: TimeInterval
        /// Kids' taps are worth this much (grown-ups' are worth 1).
        public var kidMultiplier: Double
        /// Taps closer together than this are ignored (no auto-clickers).
        public var minTapInterval: TimeInterval

        public init(
            rounds: Int = 3,
            introTime: TimeInterval = 5,
            readyTime: TimeInterval = 3,
            tapTime: TimeInterval = 10,
            revealTime: TimeInterval = 5,
            kidMultiplier: Double = 1.5,
            minTapInterval: TimeInterval = 0.04
        ) {
            self.rounds = rounds
            self.introTime = introTime
            self.readyTime = readyTime
            self.tapTime = tapTime
            self.revealTime = revealTime
            self.kidMultiplier = kidMultiplier
            self.minTapInterval = minTapInterval
        }
    }

    public enum Phase: Equatable, Sendable {
        case notStarted, intro, ready, tapping, reveal, finished
    }

    public static let info = GameInfo(
        id: "tapFrenzy",
        name: "Tap Frenzy",
        tagline: "Mash the big button as fast as you can. Most taps wins!",
        category: .minigames,
        minPlayers: 1,
        maxPlayers: 12,
        isKidFriendly: true
    )

    public let settings: Settings
    public private(set) var phase: Phase = .notStarted
    public private(set) var round = 0
    /// Total points so far (taps, with the kid bonus).
    public private(set) var scores: [PlayerID: Int] = [:]
    /// Taps this round (raw, for the TV's live bars).
    public private(set) var roundTaps: [PlayerID: Int] = [:]
    /// Points each player won this round.
    public private(set) var roundPoints: [PlayerID: Int] = [:]
    public private(set) var gameTime: TimeInterval = 0
    public private(set) var phaseEndsAt: TimeInterval = 0
    public private(set) var isManuallyPaused = false
    public var waitingFor: Set<PlayerID> { [] }

    @ObservationIgnored private weak var context: (any GameContext)?
    @ObservationIgnored private var clock = GameClock(startingAt: 0)
    @ObservationIgnored private var tapStartedAt: TimeInterval = 0
    @ObservationIgnored private var lastTap: [PlayerID: TimeInterval] = [:]

    public init(settings: Settings = Settings(), context: any GameContext) {
        self.settings = settings
        self.context = context
    }

    // MARK: State for the TV

    public var isPaused: Bool { isManuallyPaused }
    public var isFinished: Bool { phase == .finished }
    public var timeLeft: TimeInterval { max(0, phaseEndsAt - gameTime) }
    public var countdownTimeLeft: TimeInterval? { phase == .tapping ? timeLeft : nil }
    public var skipLabel: String? { nil }

    public var standings: [Standing] {
        Standing.rank(context?.players ?? [], scores: scores)
    }

    /// Players to show on the TV (connected, or with points).
    public var players: [Player] {
        (context?.players ?? []).filter { $0.isConnected || scores[$0.id, default: 0] > 0 }
    }

    // MARK: PartyGame

    public func start(now: TimeInterval) {
        guard phase == .notStarted, let context else { return }
        clock = GameClock(startingAt: now)
        gameTime = 0
        scores = Dictionary(uniqueKeysWithValues: context.players.map { ($0.id, 0) })
        context.setScores(scores)
        phase = .intro
        phaseEndsAt = settings.introTime
        broadcastLayouts()
    }

    public func tick(now: TimeInterval) {
        guard phase != .notStarted, phase != .finished else { return }
        gameTime = clock.time(at: now)
        guard !isPaused, gameTime >= phaseEndsAt else { return }
        let t = gameTime
        switch phase {
        case .intro:
            beginRound(at: t)
        case .ready:
            phase = .tapping
            tapStartedAt = t
            phaseEndsAt = t + settings.tapTime
            context?.play(.lockIn)
            broadcastLayouts()
        case .tapping:
            endRound(at: t)
        case .reveal:
            if round >= settings.rounds { finish() } else { beginRound(at: t) }
        case .notStarted, .finished:
            break
        }
    }

    public func handle(_ envelope: Envelope, from player: PlayerID, now: TimeInterval) {
        guard case .input(let input) = envelope.message, case .tap = input.value, let context else { return }
        guard input.layoutID == tapLayoutID, phase == .tapping || phase == .reveal, !isPaused else { return }
        // Judge by when the finger hit the screen, not when the tap arrived.
        let hostPress = context.hostTime(of: envelope, from: player) ?? now
        let pressed = min(clock.time(at: now), clock.time(at: hostPress))
        let roundEnd = tapStartedAt + settings.tapTime
        guard pressed >= tapStartedAt - 0.05, pressed <= roundEnd else { return }
        if let last = lastTap[player], pressed - last < settings.minTapInterval { return }
        lastTap[player] = pressed
        roundTaps[player, default: 0] += 1
        // Arrived after the buzzer but pressed before it: still counts.
        if phase == .reveal, let info = context.players.first(where: { $0.id == player }) {
            let updated = points(for: info)
            scores[player, default: 0] += updated - (roundPoints[player] ?? 0)
            roundPoints[player] = updated
            context.setScores(scores)
        }
    }

    private func points(for player: Player) -> Int {
        let taps = roundTaps[player.id, default: 0]
        // 7–9 get `kidMultiplier`; 4–6 a bit more, 10–12 a bit less.
        let multiplier: Double = switch player.band {
        case .grownUp: 1
        case .tenToTwelve: 1 + (settings.kidMultiplier - 1) / 2
        case .sevenToNine: settings.kidMultiplier
        case .fourToSix: settings.kidMultiplier + 0.5
        }
        return multiplier == 1 ? taps : Int((Double(taps) * multiplier).rounded())
    }

    public func setPaused(_ paused: Bool, now: TimeInterval) {
        guard phase != .finished, paused != isManuallyPaused else { return }
        isManuallyPaused = paused
        if paused { clock.pause(at: now) } else { clock.resume(at: now) }
        gameTime = clock.time(at: now)
        broadcastLayouts()
    }

    public func skipWaiting(now: TimeInterval) {}
    public func skip(now: TimeInterval) {}

    // MARK: Rounds

    private func beginRound(at t: TimeInterval) {
        round += 1
        roundTaps = [:]
        roundPoints = [:]
        lastTap = [:]
        phase = .ready
        phaseEndsAt = t + settings.readyTime
        broadcastLayouts()
    }

    private func endRound(at t: TimeInterval) {
        guard let context else { return }
        for player in context.players {
            let earned = points(for: player)
            roundPoints[player.id] = earned
            scores[player.id, default: 0] += earned
        }
        context.setScores(scores)
        context.play(.timeUp)
        if let best = roundPoints.values.max(), best > 0 {
            for (player, points) in roundPoints where points == best {
                context.playHaptic(.success, for: player)
            }
        }
        phase = .reveal
        phaseEndsAt = t + settings.revealTime
        broadcastLayouts()
    }

    private func finish() {
        phase = .finished
        context?.setScores(scores)
        context?.play(.gameOver)
        broadcastLayouts()
        context?.gameDidFinish()
    }

    // MARK: Layouts

    private var tapLayoutID: String { "tap-r\(round)" }

    private func broadcastLayouts() {
        guard let context else { return }
        for player in context.players where player.isConnected {
            context.showLayout(layout(for: player), to: player.id)
        }
    }

    private func waiting(_ id: String, _ message: String) -> ControllerLayout {
        ControllerLayout(id: id, content: .waiting(.init(message: message)))
    }

    public func layout(for player: Player) -> ControllerLayout {
        if isPaused, phase != .finished {
            return waiting("tap-paused", "Paused. Look at the TV.")
        }
        let score = scores[player.id] ?? 0
        switch phase {
        case .notStarted, .intro:
            return waiting("tap-intro", "Get ready to tap!\nWhen the button shows up, tap it as fast as you can.")
        case .ready:
            return waiting("tap-r\(round)-ready", "Round \(round) of \(settings.rounds)\nGet your finger ready…")
        case .tapping:
            return ControllerLayout(
                id: tapLayoutID,
                content: .bigButton(.init(label: "TAP!", color: player.color)),
                hapticOnShow: .heavy
            )
        case .reveal:
            let taps = roundTaps[player.id] ?? 0
            return waiting("tap-r\(round)-reveal", "\(taps) taps!\nYou have \(score) points.")
        case .finished:
            let place = standings.first { $0.player.id == player.id }?.place ?? 0
            let message = place == 1
                ? "You won with \(score) points!"
                : "You finished \(Standing.ordinal(max(place, 1))) with \(score) points."
            return waiting("tap-final", message)
        }
    }
}
