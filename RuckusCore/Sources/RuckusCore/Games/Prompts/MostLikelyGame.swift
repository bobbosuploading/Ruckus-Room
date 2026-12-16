import Foundation
import Observation

/// Who's Most Likely, decided on the TV: a prompt ("Who's most likely to survive a zombie
/// apocalypse?"), everyone secretly votes for a player on their phone (yourself included),
/// and the TV reveals the tally. Nobody scores for being picked: you score for voting with
/// the room, so it pays to know your friends.
@MainActor
@Observable
public final class MostLikelyGame: PausableGame {
    public struct Settings: Sendable, Equatable {
        public var promptCount: Int
        public var introTime: TimeInterval
        public var voteTime: TimeInterval
        public var revealTime: TimeInterval
        /// For voting for the player (or one of the tied players) with the most votes.
        public var pointsForMajority: Int
        public var subtitle: String?

        public init(
            promptCount: Int = 10,
            introTime: TimeInterval = 7,
            voteTime: TimeInterval = 20,
            revealTime: TimeInterval = 7,
            pointsForMajority: Int = 100,
            subtitle: String? = nil
        ) {
            self.promptCount = promptCount
            self.introTime = introTime
            self.voteTime = voteTime
            self.revealTime = revealTime
            self.pointsForMajority = pointsForMajority
            self.subtitle = subtitle
        }
    }

    public enum Phase: Equatable, Sendable {
        case notStarted, intro, voting, reveal, finished
    }

    public static let info = GameInfo(
        id: "mostLikely",
        name: "Who's Most Likely",
        tagline: "Vote for who fits the prompt. Score by agreeing with the room!",
        category: .party,
        minPlayers: 3,
        maxPlayers: 12
    )

    public let settings: Settings
    public let prompts: [PreparedPrompt]
    public private(set) var phase: Phase = .notStarted
    public private(set) var promptIndex = 0
    /// Voter → who they picked, for the current prompt.
    public private(set) var votes: [PlayerID: PlayerID] = [:]
    /// Who can be picked this prompt (everyone connected when it started), in join order.
    public private(set) var candidates: [PlayerID] = []
    /// The most-voted player(s) for the current prompt (set at the reveal).
    public private(set) var picked: [PlayerID] = []
    public private(set) var roundPoints: [PlayerID: Int] = [:]
    /// How many prompts each player topped, for the results screen.
    public private(set) var timesPicked: [PlayerID: Int] = [:]
    public private(set) var scores: [PlayerID: Int] = [:]
    public private(set) var gameTime: TimeInterval = 0
    public private(set) var phaseEndsAt: TimeInterval = 0
    public private(set) var isManuallyPaused = false
    public var waitingFor: Set<PlayerID> { [] }

    @ObservationIgnored private weak var context: (any GameContext)?
    @ObservationIgnored private var clock = GameClock(startingAt: 0)

    public init(settings: Settings = Settings(), prompts: [PreparedPrompt], context: any GameContext) {
        self.settings = settings
        self.prompts = Array(prompts.prefix(settings.promptCount))
        self.context = context
    }

    // MARK: State for the TV

    public var isPaused: Bool { isManuallyPaused }
    public var isFinished: Bool { phase == .finished }
    public var timeLeft: TimeInterval { max(0, phaseEndsAt - gameTime) }
    public var countdownTimeLeft: TimeInterval? { phase == .voting ? timeLeft : nil }
    public var skipLabel: String? { phase == .voting ? "End the vote" : nil }
    public var currentPrompt: PreparedPrompt? { prompts.indices.contains(promptIndex) ? prompts[promptIndex] : nil }
    public var standings: [Standing] { Standing.rank(context?.players ?? [], scores: scores) }

    /// Players to show on the TV (connected, or with points).
    public var players: [Player] {
        (context?.players ?? []).filter { $0.isConnected || scores[$0.id, default: 0] > 0 }
    }

    /// Votes for `player` on the current prompt.
    public func voteCount(for player: PlayerID) -> Int {
        votes.values.filter { $0 == player }.count
    }

    /// The player picked most often over the whole game, if one stands out (shown at the end).
    public var mostPicked: (player: PlayerID, count: Int)? {
        guard let best = timesPicked.values.max(), best > 0 else { return nil }
        let top = timesPicked.filter { $0.value == best }
        guard top.count == 1, let first = top.first else { return nil }
        return (first.key, best)
    }

    // MARK: PartyGame

    public func start(now: TimeInterval) {
        guard phase == .notStarted, let context else { return }
        clock = GameClock(startingAt: now)
        gameTime = 0
        scores = Dictionary(uniqueKeysWithValues: context.players.map { ($0.id, 0) })
        context.setScores(scores)
        guard !prompts.isEmpty else {
            finish()
            return
        }
        phase = .intro
        phaseEndsAt = settings.introTime
        broadcastLayouts()
    }

    public func tick(now: TimeInterval) {
        guard phase != .notStarted, phase != .finished else { return }
        gameTime = clock.time(at: now)
        guard !isPaused, gameTime >= phaseEndsAt else { return }
        advance(at: gameTime)
    }

    private func advance(at t: TimeInterval) {
        switch phase {
        case .intro: beginPrompt(at: t)
        case .voting: reveal(at: t)
        case .reveal:
            if promptIndex + 1 < prompts.count {
                promptIndex += 1
                beginPrompt(at: t)
            } else {
                finish()
            }
        case .notStarted, .finished: break
        }
    }

    public func handle(_ envelope: Envelope, from player: PlayerID, now: TimeInterval) {
        guard case .input(let input) = envelope.message, case .button(let id) = input.value,
              phase == .voting, !isPaused, input.layoutID == voteLayoutID,
              votes[player] == nil, let context else { return }
        guard let choice = candidates.first(where: { Self.optionID(for: $0) == id }) else { return }
        votes[player] = choice
        context.play(.lockIn)
        if let info = context.players.first(where: { $0.id == player }) {
            context.showLayout(layout(for: info), to: player)
        }
        if context.players.filter(\.isConnected).allSatisfy({ votes[$0.id] != nil }) {
            reveal(at: clock.time(at: now))
        }
    }

    public func setPaused(_ paused: Bool, now: TimeInterval) {
        guard phase != .finished, paused != isManuallyPaused else { return }
        isManuallyPaused = paused
        if paused { clock.pause(at: now) } else { clock.resume(at: now) }
        gameTime = clock.time(at: now)
        broadcastLayouts()
    }

    public func skipWaiting(now: TimeInterval) {}

    public func skip(now: TimeInterval) {
        guard phase == .voting else { return }
        reveal(at: clock.time(at: now))
    }

    // MARK: Prompts

    private func beginPrompt(at t: TimeInterval) {
        votes = [:]
        picked = []
        roundPoints = [:]
        candidates = (context?.players ?? []).filter(\.isConnected).map(\.id)
        phase = .voting
        phaseEndsAt = t + settings.voteTime
        context?.play(.go)
        broadcastLayouts()
    }

    private func reveal(at t: TimeInterval) {
        guard phase == .voting, let context else { return }
        let best = candidates.map(voteCount(for:)).max() ?? 0
        picked = best > 0 ? candidates.filter { voteCount(for: $0) == best } : []
        for player in picked { timesPicked[player, default: 0] += 1 }
        for (voter, choice) in votes where picked.contains(choice) {
            roundPoints[voter] = settings.pointsForMajority
            scores[voter, default: 0] += settings.pointsForMajority
            context.playHaptic(.success, for: voter)
        }
        // The chosen one feels it.
        for player in picked { context.playHaptic(.heavy, for: player) }
        context.setScores(scores)
        context.play(picked.isEmpty ? .wrong : .correct)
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

    private var voteLayoutID: String { "likely-q\(promptIndex)" }

    /// "answer-<player>" (the "answer-" prefix lets bots vote).
    static func optionID(for player: PlayerID) -> String { "answer-\(player.rawValue)" }

    private func broadcastLayouts() {
        guard let context else { return }
        for player in context.players where player.isConnected {
            context.showLayout(layout(for: player), to: player.id)
        }
    }

    private func waiting(_ id: String, _ message: String) -> ControllerLayout {
        ControllerLayout(id: id, content: .waiting(.init(message: message)))
    }

    /// "Ada", "Ada and Bo", "Ada, Bo and Cy".
    public static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    private func name(of id: PlayerID) -> String {
        context?.players.first { $0.id == id }?.name ?? "?"
    }

    public func layout(for player: Player) -> ControllerLayout {
        if isPaused, phase != .finished {
            return waiting("likely-paused", "Paused. Look at the TV.")
        }
        let score = scores[player.id] ?? 0
        switch phase {
        case .notStarted, .intro:
            return waiting("likely-intro", "Who's Most Likely?\nVote for who fits each prompt. Score when the room agrees with you.")
        case .voting:
            if let choice = votes[player.id] {
                return waiting("\(voteLayoutID)-voted", "You picked \(choice == player.id ? "yourself" : name(of: choice)).\nShh, it's a secret.")
            }
            let everyone = context?.players ?? []
            let options = candidates.compactMap { id in everyone.first { $0.id == id } }.map {
                ControllerLayout.Option(id: Self.optionID(for: $0.id), label: $0.name, color: $0.color)
            }
            return ControllerLayout(
                id: voteLayoutID,
                content: .buttons(.init(prompt: currentPrompt?.text, options: options, columns: options.count > 4 ? 2 : nil)),
                hapticOnShow: .light
            )
        case .reveal:
            let names = Self.list(picked.map(name(of:)))
            let line: String
            if picked.contains(player.id) {
                line = picked.count == 1 ? "The room picked YOU!" : "It's a tie, and you're in it!"
            } else if picked.isEmpty {
                line = "Nobody voted."
            } else {
                line = "The room picked \(names)."
            }
            let bonus = roundPoints[player.id].map { "\nYou agreed with the room! +\($0)" } ?? ""
            return waiting("likely-q\(promptIndex)-reveal", "\(line)\(bonus)\nYou have \(score) points.")
        case .finished:
            let place = standings.first { $0.player.id == player.id }?.place ?? 0
            let message = place == 1
                ? "You know this room best! \(score) points."
                : "You finished \(Standing.ordinal(max(place, 1))) with \(score) points."
            return waiting("likely-final", message)
        }
    }
}
