import Foundation
import Observation

/// Same Brain, decided on the TV: everyone gets the same prompt ("Name a breakfast food") and
/// types an answer on their phone. The TV groups matching answers (ignoring case, spacing,
/// "a"/"the", plurals and a typo) and you score for everyone else who said the same thing,
/// so the trick is to think like the room, not to be clever.
@MainActor
@Observable
public final class SameBrainGame: PausableGame {
    public struct Settings: Sendable, Equatable {
        public var promptCount: Int
        public var introTime: TimeInterval
        public var answerTime: TimeInterval
        public var revealTime: TimeInterval
        /// Points for each other player who matched you.
        public var pointsPerMatch: Int
        /// Extra for being in the biggest group (when it has 2+ people and is the only biggest).
        public var biggestGroupBonus: Int
        public var maxAnswerLength: Int
        public var subtitle: String?

        public init(
            promptCount: Int = 8,
            introTime: TimeInterval = 7,
            answerTime: TimeInterval = 30,
            revealTime: TimeInterval = 9,
            pointsPerMatch: Int = 100,
            biggestGroupBonus: Int = 100,
            maxAnswerLength: Int = 30,
            subtitle: String? = nil
        ) {
            self.promptCount = promptCount
            self.introTime = introTime
            self.answerTime = answerTime
            self.revealTime = revealTime
            self.pointsPerMatch = pointsPerMatch
            self.biggestGroupBonus = biggestGroupBonus
            self.maxAnswerLength = maxAnswerLength
            self.subtitle = subtitle
        }
    }

    public enum Phase: Equatable, Sendable {
        case notStarted, intro, answering, reveal, finished
    }

    /// Players who gave the same answer.
    public struct AnswerGroup: Sendable, Equatable, Identifiable {
        public var label: String
        public var members: [PlayerID]
        public var id: String { label }
    }

    public static let info = GameInfo(
        id: "sameBrain",
        name: "Same Brain",
        tagline: "Everyone answers the same prompt. Score by matching the crowd!",
        category: .party,
        minPlayers: 3,
        maxPlayers: 12
    )

    public let settings: Settings
    public let prompts: [PreparedPrompt]
    public private(set) var phase: Phase = .notStarted
    public private(set) var promptIndex = 0
    public private(set) var answers: [PlayerID: String] = [:]
    /// The current prompt's groups, biggest first (set at the reveal).
    public private(set) var groups: [AnswerGroup] = []
    public private(set) var roundPoints: [PlayerID: Int] = [:]
    public private(set) var scores: [PlayerID: Int] = [:]
    public private(set) var gameTime: TimeInterval = 0
    public private(set) var phaseEndsAt: TimeInterval = 0
    public private(set) var isManuallyPaused = false
    public var waitingFor: Set<PlayerID> { [] }

    @ObservationIgnored private weak var context: (any GameContext)?
    @ObservationIgnored private var clock = GameClock(startingAt: 0)
    /// Order answers arrived, so groups and labels are stable.
    @ObservationIgnored private var answerOrder: [PlayerID] = []

    public init(settings: Settings = Settings(), prompts: [PreparedPrompt], context: any GameContext) {
        self.settings = settings
        self.prompts = Array(prompts.prefix(settings.promptCount))
        self.context = context
    }

    // MARK: State for the TV

    public var isPaused: Bool { isManuallyPaused }
    public var isFinished: Bool { phase == .finished }
    public var timeLeft: TimeInterval { max(0, phaseEndsAt - gameTime) }
    public var countdownTimeLeft: TimeInterval? { phase == .answering ? timeLeft : nil }
    public var skipLabel: String? { phase == .answering ? "Stop answering" : nil }
    public var currentPrompt: PreparedPrompt? { prompts.indices.contains(promptIndex) ? prompts[promptIndex] : nil }
    public var standings: [Standing] { Standing.rank(context?.players ?? [], scores: scores) }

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
        case .answering: reveal(at: t)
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
        guard case .input(let input) = envelope.message, case .text(let text) = input.value,
              phase == .answering, !isPaused, input.layoutID == answerLayoutID,
              answers[player] == nil, let context else { return }
        let answer = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(settings.maxAnswerLength))
        guard !AnswerGrouper.key(answer).isEmpty else { return }
        answers[player] = answer
        answerOrder.append(player)
        context.play(.lockIn)
        context.playHaptic(.success, for: player)
        if let info = context.players.first(where: { $0.id == player }) {
            context.showLayout(layout(for: info), to: player)
        }
        if context.players.filter(\.isConnected).allSatisfy({ answers[$0.id] != nil }) {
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
        guard phase == .answering else { return }
        reveal(at: clock.time(at: now))
    }

    // MARK: Prompts

    private func beginPrompt(at t: TimeInterval) {
        answers = [:]
        answerOrder = []
        groups = []
        roundPoints = [:]
        phase = .answering
        phaseEndsAt = t + settings.answerTime
        context?.play(.go)
        broadcastLayouts()
    }

    /// Points per player for `groups`: matches × `pointsPerMatch`, plus the bonus for the one
    /// biggest group.
    static func points(for groups: [AnswerGroup], settings: Settings) -> [PlayerID: Int] {
        var points: [PlayerID: Int] = [:]
        let sizes = groups.map(\.members.count)
        let biggest = sizes.max() ?? 0
        let soleBiggest = biggest >= 2 && sizes.filter { $0 == biggest }.count == 1
        for group in groups {
            let matched = (group.members.count - 1) * settings.pointsPerMatch
            let bonus = soleBiggest && group.members.count == biggest ? settings.biggestGroupBonus : 0
            for member in group.members { points[member] = matched + bonus }
        }
        return points
    }

    private func reveal(at t: TimeInterval) {
        guard phase == .answering, let context else { return }
        groups = AnswerGrouper.group(answerOrder.compactMap { id in answers[id].map { (id, $0) } })
            .map { AnswerGroup(label: $0.label, members: $0.members) }
        roundPoints = Self.points(for: groups, settings: settings)
        for (player, earned) in roundPoints { scores[player, default: 0] += earned }
        context.setScores(scores)
        context.play(groups.contains { $0.members.count >= 2 } ? .correct : .wrong)
        for (player, earned) in roundPoints where earned > 0 { context.playHaptic(.success, for: player) }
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

    private var answerLayoutID: String { "brain-q\(promptIndex)" }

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
            return waiting("brain-paused", "Paused. Look at the TV.")
        }
        let score = scores[player.id] ?? 0
        switch phase {
        case .notStarted, .intro:
            return waiting("brain-intro", "Same Brain!\nType what you think most people will say.")
        case .answering:
            if let mine = answers[player.id] {
                return waiting("\(answerLayoutID)-done", "Locked in: \(mine)\nWaiting for everyone else…")
            }
            return ControllerLayout(
                id: answerLayoutID,
                content: .textInput(.init(
                    prompt: currentPrompt?.text ?? "",
                    placeholder: "What will most people say?",
                    maxLength: settings.maxAnswerLength
                )),
                hapticOnShow: .light
            )
        case .reveal:
            let earned = roundPoints[player.id] ?? 0
            let matches = groups.first { $0.members.contains(player.id) }.map { $0.members.count - 1 } ?? 0
            let line: String
            if answers[player.id] == nil {
                line = "No answer this time."
            } else if matches == 0 {
                line = "Nobody matched you!"
            } else {
                line = "\(matches) matched you! +\(earned)"
            }
            return waiting("brain-q\(promptIndex)-reveal", "\(line)\nYou have \(score) points.")
        case .finished:
            let place = standings.first { $0.player.id == player.id }?.place ?? 0
            let message = place == 1
                ? "You won with \(score) points!"
                : "You finished \(Standing.ordinal(max(place, 1))) with \(score) points."
            return waiting("brain-final", message)
        }
    }
}
