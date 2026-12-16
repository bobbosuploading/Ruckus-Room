import Foundation
import Observation

/// Face Off, decided on the TV: players are paired up and each pair gets the same funny
/// prompt. Both type an answer on their phone; then the TV shows each pair's two answers
/// side by side, without names, and everyone else votes for the one they like best. Points
/// for every vote, a bonus for a clean sweep, and the last round counts double.
///
/// With an odd number of players one player answers two prompts a round (a different one
/// each round, when there's room to spread it around). Dropped players don't hold anyone up:
/// a missing answer just can't get votes, and the other answer wins the pair.
@MainActor
@Observable
public final class FaceOffGame: PausableGame {
    public struct Settings: Sendable, Equatable {
        public var rounds: Int
        public var introTime: TimeInterval
        /// The "Round 2: double points!" card before later rounds.
        public var roundIntroTime: TimeInterval
        public var answerTime: TimeInterval
        public var voteTime: TimeInterval
        public var revealTime: TimeInterval
        public var pointsPerVote: Int
        /// Extra for taking every vote (with at least two voters).
        public var sweepBonus: Int
        /// The last round's points count double (when there's more than one round).
        public var doubleLastRound: Bool
        /// Longest answer a phone can send.
        public var maxAnswerLength: Int
        /// Shown under the title, e.g. "After Dark".
        public var subtitle: String?

        public init(
            rounds: Int = 2,
            introTime: TimeInterval = 7,
            roundIntroTime: TimeInterval = 4,
            answerTime: TimeInterval = 75,
            voteTime: TimeInterval = 20,
            revealTime: TimeInterval = 7,
            pointsPerVote: Int = 100,
            sweepBonus: Int = 250,
            doubleLastRound: Bool = true,
            maxAnswerLength: Int = 60,
            subtitle: String? = nil
        ) {
            self.rounds = rounds
            self.introTime = introTime
            self.roundIntroTime = roundIntroTime
            self.answerTime = answerTime
            self.voteTime = voteTime
            self.revealTime = revealTime
            self.pointsPerVote = pointsPerVote
            self.sweepBonus = sweepBonus
            self.doubleLastRound = doubleLastRound
            self.maxAnswerLength = maxAnswerLength
            self.subtitle = subtitle
        }
    }

    public enum Phase: Equatable, Sendable {
        case notStarted, intro, answering, voting, reveal, finished
    }

    /// One prompt and the (usually two) players answering it.
    public struct Matchup: Sendable, Equatable, Identifiable {
        public var id: Int
        public var prompt: PreparedPrompt
        /// Who answers, in the order their answers are shown (A, then B).
        public var players: [PlayerID]
        public var answers: [PlayerID: String] = [:]
        /// Voter → the author they voted for.
        public var votes: [PlayerID: PlayerID] = [:]
        /// Points each author won (set at the reveal).
        public var points: [PlayerID: Int] = [:]
        /// Took every vote, with two or more voters.
        public var isSweep = false

        public func voteCount(for author: PlayerID) -> Int {
            votes.values.filter { $0 == author }.count
        }

        /// The author(s) with the most votes; a lone answer wins on its own.
        public var winners: [PlayerID] {
            let answered = players.filter { answers[$0] != nil }
            if answered.count == 1 { return answered }
            let best = answered.map(voteCount(for:)).max() ?? 0
            guard best > 0 else { return [] }
            return answered.filter { voteCount(for: $0) == best }
        }
    }

    public static let info = GameInfo(
        id: "faceOff",
        name: "Face Off",
        tagline: "Two players, one prompt. The room votes for the funnier answer.",
        category: .party,
        minPlayers: 3,
        maxPlayers: 12
    )

    /// Prompts a game needs: one per pair, each round.
    public static func promptsNeeded(players: Int, rounds: Int) -> Int {
        max(1, (players + 1) / 2) * rounds
    }

    /// The colors of the A and B answers, on the TV and the phones.
    public static let answerColors: [PlayerColor] = [.orange, .teal]

    public let settings: Settings
    public private(set) var phase: Phase = .notStarted
    /// 1-based once the game starts.
    public private(set) var round = 0
    public private(set) var matchups: [Matchup] = []
    /// The matchup being voted on or revealed.
    public private(set) var currentIndex = 0
    public private(set) var scores: [PlayerID: Int] = [:]
    public private(set) var gameTime: TimeInterval = 0
    public private(set) var phaseEndsAt: TimeInterval = 0
    public private(set) var isManuallyPaused = false
    public var waitingFor: Set<PlayerID> { [] }

    @ObservationIgnored private weak var context: (any GameContext)?
    @ObservationIgnored private var clock = GameClock(startingAt: 0)
    @ObservationIgnored private var prompts: [PreparedPrompt]
    @ObservationIgnored private var rng: SeededGenerator
    /// Who answered twice in earlier rounds, so the extra prompt moves around.
    @ObservationIgnored private var doubledUp: [PlayerID: Int] = [:]

    public init(settings: Settings = Settings(), prompts: [PreparedPrompt], context: any GameContext, rng: SeededGenerator = SeededGenerator()) {
        self.settings = settings
        self.prompts = prompts
        self.context = context
        self.rng = rng
    }

    // MARK: State for the TV

    public var isPaused: Bool { isManuallyPaused }
    public var isFinished: Bool { phase == .finished }
    public var timeLeft: TimeInterval { max(0, phaseEndsAt - gameTime) }
    public var phaseDuration: TimeInterval {
        switch phase {
        case .intro: round <= 1 ? settings.introTime : settings.roundIntroTime
        case .answering: settings.answerTime
        case .voting: settings.voteTime
        case .reveal: settings.revealTime
        case .notStarted, .finished: 1
        }
    }
    public var countdownTimeLeft: TimeInterval? { phase == .answering || phase == .voting ? timeLeft : nil }
    public var skipLabel: String? {
        switch phase {
        case .answering: "Stop answering"
        case .voting: "End the vote"
        default: nil
        }
    }

    public var standings: [Standing] { Standing.rank(context?.players ?? [], scores: scores) }

    /// Players to show on the TV (connected, or with points).
    public var players: [Player] {
        (context?.players ?? []).filter { $0.isConnected || scores[$0.id, default: 0] > 0 }
    }

    public var current: Matchup? { matchups.indices.contains(currentIndex) ? matchups[currentIndex] : nil }
    public var isLastRound: Bool { round >= settings.rounds }
    /// 2 in the last round (when it doubles), else 1.
    public var multiplier: Int { settings.doubleLastRound && settings.rounds > 1 && isLastRound ? 2 : 1 }

    /// Answers still owed this round, per player.
    public func answersLeft(for player: PlayerID) -> Int {
        matchups.filter { $0.players.contains(player) && $0.answers[player] == nil }.count
    }

    /// Players who have sent every answer this round.
    public var doneAnswering: Set<PlayerID> {
        Set(matchups.flatMap(\.players).filter { answersLeft(for: $0) == 0 })
    }

    /// Who may vote on the current matchup: connected players who didn't write it.
    public var voters: [Player] {
        guard let current else { return [] }
        return (context?.players ?? []).filter { $0.isConnected && !current.players.contains($0.id) }
    }

    // MARK: PartyGame

    public func start(now: TimeInterval) {
        guard phase == .notStarted, let context else { return }
        clock = GameClock(startingAt: now)
        gameTime = 0
        scores = Dictionary(uniqueKeysWithValues: context.players.map { ($0.id, 0) })
        context.setScores(scores)
        round = 1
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
        case .intro: beginAnswering(at: t)
        case .answering: endAnswering(at: t)
        case .voting: reveal(at: t)
        case .reveal:
            if currentIndex + 1 < matchups.count {
                beginVote(matchupAt: currentIndex + 1, at: t)
            } else if round < settings.rounds, !prompts.isEmpty {
                round += 1
                matchups = []
                phase = .intro
                phaseEndsAt = t + settings.roundIntroTime
                broadcastLayouts()
            } else {
                finish()
            }
        case .notStarted, .finished: break
        }
    }

    public func handle(_ envelope: Envelope, from player: PlayerID, now: TimeInterval) {
        guard case .input(let input) = envelope.message, !isPaused, let context else { return }
        switch input.value {
        case .text(let text) where phase == .answering:
            let answer = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(settings.maxAnswerLength))
            guard !answer.isEmpty,
                  let index = matchups.firstIndex(where: { answerLayoutID(for: $0) == input.layoutID }),
                  matchups[index].players.contains(player), matchups[index].answers[player] == nil else { return }
            matchups[index].answers[player] = answer
            context.play(.lockIn)
            context.playHaptic(.success, for: player)
            if let info = context.players.first(where: { $0.id == player }) {
                context.showLayout(layout(for: info), to: player)
            }
            let everyone = context.players.filter(\.isConnected).map(\.id).filter { id in matchups.contains { $0.players.contains(id) } }
            if everyone.allSatisfy({ answersLeft(for: $0) == 0 }) {
                endAnswering(at: clock.time(at: now))
            }
        case .button(let id) where phase == .voting && input.layoutID == voteLayoutID:
            guard let current, voters.contains(where: { $0.id == player }), current.votes[player] == nil,
                  let author = authorForOption(id, in: current) else { return }
            matchups[currentIndex].votes[player] = author
            context.play(.lockIn)
            if let info = context.players.first(where: { $0.id == player }) {
                context.showLayout(layout(for: info), to: player)
            }
            if voters.allSatisfy({ matchups[currentIndex].votes[$0.id] != nil }) {
                reveal(at: clock.time(at: now))
            }
        default:
            break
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
        guard phase == .answering || phase == .voting else { return }
        advance(at: clock.time(at: now))
    }

    // MARK: Rounds

    /// Pairs everyone up in a circle: (1, 2), (3, 4)… With an odd count the last player is paired
    /// with the first, who then answers twice; who that is rotates between rounds.
    static func pairs(_ ids: [PlayerID]) -> [[PlayerID]] {
        guard ids.count > 2 else { return ids.isEmpty ? [] : [ids] }
        var result: [[PlayerID]] = []
        var index = 0
        while index < ids.count {
            result.append(index + 1 < ids.count ? [ids[index], ids[index + 1]] : [ids[index], ids[0]])
            index += 2
        }
        return result
    }

    private func beginAnswering(at t: TimeInterval) {
        guard let context else { return }
        var ids = context.players.filter(\.isConnected).map(\.id).shuffled(using: &rng)
        if ids.count % 2 == 1, ids.count > 2 {
            // The first player answers twice: pick whoever has done it least.
            let least = ids.map { doubledUp[$0, default: 0] }.min() ?? 0
            if let pick = ids.firstIndex(where: { doubledUp[$0, default: 0] == least }) {
                ids.swapAt(0, pick)
            }
            doubledUp[ids[0], default: 0] += 1
        }
        let groups = Self.pairs(ids)
        matchups = []
        for (index, group) in groups.enumerated() {
            guard !prompts.isEmpty else { break }
            matchups.append(Matchup(id: index, prompt: prompts.removeFirst(), players: group))
        }
        guard !matchups.isEmpty else {
            finish()
            return
        }
        currentIndex = 0
        phase = .answering
        phaseEndsAt = t + settings.answerTime
        context.play(.go)
        broadcastLayouts()
    }

    private func endAnswering(at t: TimeInterval) {
        guard phase == .answering else { return }
        context?.play(.timeUp)
        beginVote(matchupAt: 0, at: t)
    }

    private func beginVote(matchupAt index: Int, at t: TimeInterval) {
        currentIndex = index
        guard let current else {
            finish()
            return
        }
        let answered = current.players.filter { current.answers[$0] != nil }
        // Nothing to vote on: nobody answered (skip it), or only one did or nobody can vote
        // (straight to the reveal).
        if answered.isEmpty {
            if index + 1 < matchups.count {
                beginVote(matchupAt: index + 1, at: t)
            } else {
                phase = .reveal
                advance(at: t)
            }
            return
        }
        if answered.count < 2 || voters.isEmpty {
            reveal(at: t)
            return
        }
        phase = .voting
        phaseEndsAt = t + settings.voteTime
        broadcastLayouts()
    }

    private func reveal(at t: TimeInterval) {
        guard let context, matchups.indices.contains(currentIndex) else { return }
        var matchup = matchups[currentIndex]
        let voterCount = matchup.votes.count
        var points: [PlayerID: Int] = [:]
        let answered = matchup.players.filter { matchup.answers[$0] != nil }
        for author in answered {
            var earned = matchup.voteCount(for: author) * settings.pointsPerVote
            if answered.count == 1 { earned = max(earned, settings.pointsPerVote) }
            points[author] = earned
        }
        let winners = matchup.winners
        if winners.count == 1, answered.count == 2, voterCount >= 2, matchup.voteCount(for: winners[0]) == voterCount {
            matchup.isSweep = true
            points[winners[0], default: 0] += settings.sweepBonus
        }
        for (author, earned) in points {
            points[author] = earned * multiplier
            scores[author, default: 0] += earned * multiplier
        }
        matchup.points = points
        matchups[currentIndex] = matchup
        context.setScores(scores)
        context.play(matchup.isSweep ? .surprise : .correct)
        for winner in winners { context.playHaptic(.success, for: winner) }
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

    private func answerLayoutID(for matchup: Matchup) -> String { "faceoff-r\(round)-m\(matchup.id)" }
    private var voteLayoutID: String { "faceoff-r\(round)-vote\(currentIndex)" }

    /// "answer-a" / "answer-b" (the "answer-" prefix lets bots vote).
    static func optionID(_ index: Int) -> String { index == 0 ? "answer-a" : "answer-b" }

    private func authorForOption(_ id: String, in matchup: Matchup) -> PlayerID? {
        let answered = matchup.players.filter { matchup.answers[$0] != nil }
        guard let index = [Self.optionID(0), Self.optionID(1)].firstIndex(of: id), answered.count == 2 else { return nil }
        return answered[index]
    }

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
            return waiting("faceoff-paused", "Paused. Look at the TV.")
        }
        let score = scores[player.id] ?? 0
        switch phase {
        case .notStarted, .intro:
            if round <= 1 {
                return waiting("faceoff-intro", "Face Off!\nYou'll get a prompt. Write the funniest answer you can.")
            }
            return waiting("faceoff-r\(round)-intro", multiplier > 1 ? "Round \(round): double points!" : "Round \(round)")
        case .answering:
            guard let next = matchups.first(where: { $0.players.contains(player.id) && $0.answers[player.id] == nil }) else {
                let mine = matchups.contains { $0.players.contains(player.id) }
                return waiting("faceoff-r\(round)-done", mine
                    ? "Locked in! Waiting for everyone else…"
                    : "You'll vote on this round's answers. Hang tight…")
            }
            let owed = answersLeft(for: player.id)
            return ControllerLayout(
                id: answerLayoutID(for: next),
                content: .textInput(.init(
                    prompt: next.prompt.text,
                    placeholder: "Be funny…",
                    maxLength: settings.maxAnswerLength,
                    feedback: owed > 1 ? "You have \(owed) prompts this round." : nil
                )),
                hapticOnShow: .light
            )
        case .voting:
            guard let current else { return waiting("faceoff-wait", "Look at the TV.") }
            if current.players.contains(player.id) {
                return waiting("\(voteLayoutID)-mine", "That's your answer up there!\nNo voting on your own.")
            }
            if let picked = current.votes[player.id] {
                let answered = current.players.filter { current.answers[$0] != nil }
                let letter = answered.firstIndex(of: picked) == 0 ? "A" : "B"
                return waiting("\(voteLayoutID)-voted-\(letter)", "You voted for \(letter).")
            }
            let answered = current.players.filter { current.answers[$0] != nil }
            let options = answered.enumerated().map { index, author in
                ControllerLayout.Option(
                    id: Self.optionID(index),
                    label: current.answers[author] ?? "",
                    color: Self.answerColors[index % Self.answerColors.count],
                    badge: index == 0 ? "A" : "B"
                )
            }
            return ControllerLayout(
                id: voteLayoutID,
                content: .buttons(.init(prompt: "\(current.prompt.text)\nWhich is better?", options: options, columns: 2)),
                hapticOnShow: .light
            )
        case .reveal:
            guard let current else { return waiting("faceoff-wait", "Look at the TV.") }
            if let earned = current.points[player.id] {
                let line = current.isSweep && current.winners == [player.id]
                    ? "Clean sweep! +\(earned)"
                    : "+\(earned) points"
                return waiting("faceoff-r\(round)-reveal\(currentIndex)", "\(line)\nYou have \(score) points.")
            }
            return waiting("faceoff-r\(round)-reveal\(currentIndex)", "Look at the TV!\nYou have \(score) points.")
        case .finished:
            let place = standings.first { $0.player.id == player.id }?.place ?? 0
            let message = place == 1
                ? "You won with \(score) points!"
                : "You finished \(Standing.ordinal(max(place, 1))) with \(score) points."
            return waiting("faceoff-final", message)
        }
    }
}
