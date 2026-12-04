import Foundation
import Observation

/// Hot Potato, decided on the TV: one player holds the potato and taps PASS on their phone to
/// throw it to someone else (picked at random, so no reading needed). It pops at a hidden
/// moment; whoever holds it then loses a point for the round and everyone else scores.
/// Several rounds. Kid mode (`Player.isKid`): kids score a little more for surviving.
@MainActor
@Observable
public final class HotPotatoGame: PausableGame {
    public struct Settings: Sendable, Equatable {
        public var rounds: Int
        public var introTime: TimeInterval
        public var readyTime: TimeInterval
        /// The pop comes at a random moment in this range after the round starts.
        public var shortestFuse: TimeInterval
        public var longestFuse: TimeInterval
        public var revealTime: TimeInterval
        /// You must hold it at least this long before passing (no instant ping-pong).
        public var minHold: TimeInterval
        public var survivePoints: Int
        public var kidSurvivePoints: Int

        public init(
            rounds: Int = 5,
            introTime: TimeInterval = 5,
            readyTime: TimeInterval = 3,
            shortestFuse: TimeInterval = 8,
            longestFuse: TimeInterval = 22,
            revealTime: TimeInterval = 5,
            minHold: TimeInterval = 0.4,
            survivePoints: Int = 100,
            kidSurvivePoints: Int = 150
        ) {
            self.rounds = rounds
            self.introTime = introTime
            self.readyTime = readyTime
            self.shortestFuse = shortestFuse
            self.longestFuse = longestFuse
            self.revealTime = revealTime
            self.minHold = minHold
            self.survivePoints = survivePoints
            self.kidSurvivePoints = kidSurvivePoints
        }
    }

    public enum Phase: Equatable, Sendable {
        case notStarted, intro, ready, passing, popped, finished
    }

    public static let info = GameInfo(
        id: "hotPotato",
        name: "Hot Potato",
        tagline: "Got the potato? Tap PASS, fast! Don't be holding it when it pops.",
        category: .minigames,
        minPlayers: 2,
        maxPlayers: 12,
        isKidFriendly: true
    )

    public let settings: Settings
    public private(set) var phase: Phase = .notStarted
    public private(set) var round = 0
    public private(set) var holder: PlayerID?
    /// Who held it when it popped, per round (latest last).
    public private(set) var popped: [PlayerID] = []
    public private(set) var passes = 0
    public private(set) var scores: [PlayerID: Int] = [:]
    public private(set) var gameTime: TimeInterval = 0
    public private(set) var phaseEndsAt: TimeInterval = 0
    public private(set) var isManuallyPaused = false
    public var waitingFor: Set<PlayerID> { [] }

    @ObservationIgnored private weak var context: (any GameContext)?
    @ObservationIgnored private var clock = GameClock(startingAt: 0)
    @ObservationIgnored private var rng: SeededGenerator
    @ObservationIgnored private var heldSince: TimeInterval = 0
    @ObservationIgnored private var passingStartedAt: TimeInterval = 0
    /// How many passes the potato has made; part of the holder's layout id.
    @ObservationIgnored private var passID = 0
    /// When the fuse last ticked (game time).
    @ObservationIgnored private var lastFuseTick: TimeInterval = 0

    public init(settings: Settings = Settings(), context: any GameContext, rng: SeededGenerator = SeededGenerator()) {
        self.settings = settings
        self.context = context
        self.rng = rng
    }

    // MARK: State for the TV

    public var isPaused: Bool { isManuallyPaused }
    public var isFinished: Bool { phase == .finished }
    /// No visible countdown: the pop is a surprise.
    public var countdownTimeLeft: TimeInterval? { nil }
    public var skipLabel: String? { nil }
    public var standings: [Standing] { Standing.rank(context?.players ?? [], scores: scores) }
    public var timeLeft: TimeInterval { max(0, phaseEndsAt - gameTime) }
    /// 0 at the start of a round, rising toward 1 (used by the TV to make the potato jitter
    /// more; it never reaches 1 before the pop, so it doesn't give the moment away).
    public var heat: Double {
        guard phase == .passing else { return 0 }
        return min(0.95, (gameTime - passingStartedAt) / settings.longestFuse)
    }
    public var players: [Player] { (context?.players ?? []).filter(\.isConnected) }
    public var lastPopped: PlayerID? { popped.last }

    /// Seconds between fuse ticks: lazy at first, frantic as the heat rises. The holder's phone
    /// throbs on every tick, so the potato feels like it's about to go.
    public static func fuseInterval(heat: Double) -> TimeInterval {
        0.6 - 0.45 * min(1, max(0, heat))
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
        guard !isPaused else { return }
        let t = gameTime
        // A holder who dropped can't pass: hand it on for them.
        if phase == .passing, let holder, context?.players.first(where: { $0.id == holder })?.isConnected != true {
            pass(from: holder, at: t)
        }
        if phase == .passing, t < phaseEndsAt, t - lastFuseTick >= Self.fuseInterval(heat: heat) {
            lastFuseTick = t
            context?.play(.fuseTick(heat: heat))
            if let holder { context?.playHaptic(heat < 0.5 ? .light : .medium, for: holder) }
        }
        guard t >= phaseEndsAt else { return }
        switch phase {
        case .intro:
            beginRound(at: t)
        case .ready:
            phase = .passing
            passingStartedAt = t
            heldSince = t
            lastFuseTick = t
            let fuse = Double.random(in: settings.shortestFuse...max(settings.shortestFuse, settings.longestFuse), using: &rng)
            phaseEndsAt = t + fuse
            if let holder { context?.playHaptic(.heavy, for: holder) }
            broadcastLayouts()
        case .passing:
            pop(at: t)
        case .popped:
            if round >= settings.rounds { finish() } else { beginRound(at: t) }
        case .notStarted, .finished:
            break
        }
    }

    public func handle(_ envelope: Envelope, from player: PlayerID, now: TimeInterval) {
        guard case .input(let input) = envelope.message, case .tap = input.value else { return }
        guard phase == .passing, !isPaused, player == holder, input.layoutID == holderLayoutID else { return }
        let t = clock.time(at: now)
        guard t - heldSince >= settings.minHold, t < phaseEndsAt else { return }
        pass(from: player, at: t)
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
        passes = 0
        let everyone = players.map(\.id)
        // The last round's loser starts with it (a little revenge); otherwise someone random.
        if let last = lastPopped, everyone.contains(last) {
            holder = last
        } else {
            holder = everyone.randomElement(using: &rng)
        }
        passID += 1
        phase = .ready
        phaseEndsAt = t + settings.readyTime
        broadcastLayouts()
    }

    private func pass(from player: PlayerID, at t: TimeInterval) {
        let others = players.map(\.id).filter { $0 != player }
        guard let next = others.randomElement(using: &rng) else { return }
        let previous = holder
        holder = next
        heldSince = t
        passes += 1
        passID += 1
        context?.play(.buzz(players.first { $0.id == next }?.color ?? .orange))
        context?.playHapticPattern(.incoming, for: next)
        if let previous, let info = players.first(where: { $0.id == previous }) {
            context?.showLayout(layout(for: info), to: previous)
        }
        if let info = players.first(where: { $0.id == next }) {
            context?.showLayout(layout(for: info), to: next)
        }
    }

    private func pop(at t: TimeInterval) {
        guard let context else { return }
        if let holder {
            popped.append(holder)
            // The big one: a long, violent shake in the loser's hand.
            context.playHapticPattern(.explosion, for: holder)
        }
        for player in context.players where player.isConnected && player.id != holder {
            scores[player.id, default: 0] += player.kid ? settings.kidSurvivePoints : settings.survivePoints
            // Phew! Survivors get a happy buzz (and confetti on their phone).
            context.playHaptic(.success, for: player.id)
        }
        context.setScores(scores)
        context.play(.explosion)
        phase = .popped
        phaseEndsAt = t + settings.revealTime
        broadcastLayouts()
    }

    private func finish() {
        phase = .finished
        holder = nil
        context?.setScores(scores)
        context?.play(.gameOver)
        broadcastLayouts()
        context?.gameDidFinish()
    }

    // MARK: Layouts

    private var holderLayoutID: String { "potato-r\(round)-p\(passID)" }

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
            return waiting("potato-paused", "Paused. Look at the TV.")
        }
        let score = scores[player.id] ?? 0
        let holderName = holder.flatMap { id in context?.players.first { $0.id == id }?.name } ?? "Someone"
        switch phase {
        case .notStarted, .intro:
            return waiting("potato-intro", "When you get the potato, tap PASS as fast as you can!\nDon't hold it when it pops!")
        case .ready:
            if player.id == holder {
                return waiting("potato-r\(round)-ready-holder", "You start with the potato!\nGet ready to pass…")
            }
            return waiting("potato-r\(round)-ready", "Round \(round) of \(settings.rounds)\n\(holderName) has the potato!")
        case .passing:
            if player.id == holder {
                return ControllerLayout(
                    id: holderLayoutID,
                    // The holder's own color: on the TV their avatar glows in it under the potato.
                    content: .bigButton(.init(label: "🥔 PASS!", color: player.color)),
                    hapticOnShow: .heavy
                )
            }
            return waiting("potato-r\(round)-wait", "Phew! \(holderName) has it.\nWatch out, it might come to you!")
        case .popped:
            if player.id == holder {
                return waiting("potato-r\(round)-popped-you", "💥 KABOOM! 💥\nIt blew up in your hands!\nYou have \(score) points.")
            }
            return waiting("potato-r\(round)-popped", "💥 KABOOM! \(holderName) got blown up!\nPhew, you survived. You have \(score) points.")
        case .finished:
            let place = standings.first { $0.player.id == player.id }?.place ?? 0
            let message = place == 1
                ? "You won with \(score) points!"
                : "You finished \(Standing.ordinal(max(place, 1))) with \(score) points."
            return waiting("potato-final", message)
        }
    }
}
