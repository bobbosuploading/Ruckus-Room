import Foundation
import Observation

/// Bluff Stuff, decided on the TV: an obscure but true question with a blank ("A gongoozler is
/// someone who loves watching ____."). Everyone writes a believable fake answer on their phone,
/// then the TV mixes the fakes with the truth and everyone picks the one they think is real.
/// Points for finding the truth, and for every player your fake fools.
///
/// Typing the real answer is caught ("That's the real answer! Write a fake.") so nobody can
/// give it away. Two players who write the same fake share one option and both score from it.
@MainActor
@Observable
public final class BluffGame: PausableGame {
    public struct Settings: Sendable, Equatable {
        public var questionCount: Int
        public var introTime: TimeInterval
        public var writeTime: TimeInterval
        public var pickTime: TimeInterval
        public var revealTime: TimeInterval
        /// For picking the truth.
        public var truthPoints: Int
        /// For each player who picks your fake.
        public var foolPoints: Int
        public var subtitle: String?

        public init(
            questionCount: Int = 7,
            introTime: TimeInterval = 8,
            writeTime: TimeInterval = 45,
            pickTime: TimeInterval = 25,
            revealTime: TimeInterval = 10,
            truthPoints: Int = 200,
            foolPoints: Int = 100,
            subtitle: String? = nil
        ) {
            self.questionCount = questionCount
            self.introTime = introTime
            self.writeTime = writeTime
            self.pickTime = pickTime
            self.revealTime = revealTime
            self.truthPoints = truthPoints
            self.foolPoints = foolPoints
            self.subtitle = subtitle
        }
    }

    public enum Phase: Equatable, Sendable {
        case notStarted, intro, writing, picking, reveal, finished
    }

    /// One answer on the ballot: the truth or a fake (maybe written by more than one player).
    public struct Choice: Sendable, Equatable, Identifiable {
        public var id: Int
        public var text: String
        public var isTruth: Bool
        public var authors: [PlayerID]
    }

    public static let info = GameInfo(
        id: "bluffStuff",
        name: "Bluff Stuff",
        tagline: "Write a fake answer to a weird true question. Fool your friends, find the truth.",
        category: .trivia,
        minPlayers: 3,
        maxPlayers: 12
    )

    /// Longest answer a phone can send (and longest true answer in a pack).
    public nonisolated static let maxAnswerLength = 40

    public let settings: Settings
    public let questions: [PreparedBluff]
    public private(set) var phase: Phase = .notStarted
    public private(set) var questionIndex = 0
    /// Each player's fake for the current question.
    public private(set) var fakes: [PlayerID: String] = [:]
    /// The ballot, in the order shown (set when picking starts).
    public private(set) var choices: [Choice] = []
    /// Player → the choice they picked.
    public private(set) var picks: [PlayerID: Int] = [:]
    public private(set) var roundPoints: [PlayerID: Int] = [:]
    public private(set) var scores: [PlayerID: Int] = [:]
    public private(set) var gameTime: TimeInterval = 0
    public private(set) var phaseEndsAt: TimeInterval = 0
    public private(set) var isManuallyPaused = false
    public var waitingFor: Set<PlayerID> { [] }

    @ObservationIgnored private weak var context: (any GameContext)?
    @ObservationIgnored private var clock = GameClock(startingAt: 0)
    @ObservationIgnored private var rng: SeededGenerator
    @ObservationIgnored private var fakeOrder: [PlayerID] = []
    /// Players who typed the real answer this question (their next field says so).
    @ObservationIgnored private var typedTruth: [PlayerID: Int] = [:]

    public init(settings: Settings = Settings(), questions: [PreparedBluff], context: any GameContext, rng: SeededGenerator = SeededGenerator()) {
        self.settings = settings
        self.questions = Array(questions.prefix(settings.questionCount))
        self.context = context
        self.rng = rng
    }

    // MARK: State for the TV

    public var isPaused: Bool { isManuallyPaused }
    public var isFinished: Bool { phase == .finished }
    public var timeLeft: TimeInterval { max(0, phaseEndsAt - gameTime) }
    public var countdownTimeLeft: TimeInterval? { phase == .writing || phase == .picking ? timeLeft : nil }
    public var skipLabel: String? {
        switch phase {
        case .writing: "Stop writing"
        case .picking: "End the picking"
        default: nil
        }
    }
    public var current: BluffQuestion? { questions.indices.contains(questionIndex) ? questions[questionIndex].question : nil }
    public var standings: [Standing] { Standing.rank(context?.players ?? [], scores: scores) }

    /// Players to show on the TV (connected, or with points).
    public var players: [Player] {
        (context?.players ?? []).filter { $0.isConnected || scores[$0.id, default: 0] > 0 }
    }

    public func pickers(of choice: Choice) -> [PlayerID] {
        picks.filter { $0.value == choice.id }.map(\.key).sorted { a, b in
            let order = context?.players.map(\.id) ?? []
            return (order.firstIndex(of: a) ?? 0) < (order.firstIndex(of: b) ?? 0)
        }
    }

    /// The choices `player` may pick: everything but their own fake.
    public func ballot(for player: PlayerID) -> [Choice] {
        choices.filter { !$0.authors.contains(player) }
    }

    // MARK: PartyGame

    public func start(now: TimeInterval) {
        guard phase == .notStarted, let context else { return }
        clock = GameClock(startingAt: now)
        gameTime = 0
        scores = Dictionary(uniqueKeysWithValues: context.players.map { ($0.id, 0) })
        context.setScores(scores)
        guard !questions.isEmpty else {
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
        case .intro: beginWriting(at: t)
        case .writing: beginPicking(at: t)
        case .picking: reveal(at: t)
        case .reveal:
            if questionIndex + 1 < questions.count {
                questionIndex += 1
                beginWriting(at: t)
            } else {
                finish()
            }
        case .notStarted, .finished: break
        }
    }

    public func handle(_ envelope: Envelope, from player: PlayerID, now: TimeInterval) {
        guard case .input(let input) = envelope.message, !isPaused, let context, let current else { return }
        let info = context.players.first { $0.id == player }
        switch input.value {
        case .text(let text) where phase == .writing && input.layoutID == writeLayoutID(for: player) && fakes[player] == nil:
            let fake = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxAnswerLength))
            guard !AnswerGrouper.key(fake).isEmpty else { return }
            if current.isTrue(fake) {
                typedTruth[player, default: 0] += 1
                context.playHaptic(.fail, for: player)
                if let info { context.showLayout(layout(for: info), to: player) }
                return
            }
            fakes[player] = fake
            fakeOrder.append(player)
            context.play(.lockIn)
            context.playHaptic(.success, for: player)
            if let info { context.showLayout(layout(for: info), to: player) }
            if context.players.filter(\.isConnected).allSatisfy({ fakes[$0.id] != nil }) {
                beginPicking(at: clock.time(at: now))
            }
        case .button(let id) where phase == .picking && input.layoutID == pickLayoutID && picks[player] == nil:
            guard let choice = ballot(for: player).first(where: { Self.optionID($0.id) == id }) else { return }
            picks[player] = choice.id
            context.play(.lockIn)
            if let info { context.showLayout(layout(for: info), to: player) }
            if context.players.filter(\.isConnected).allSatisfy({ picks[$0.id] != nil || ballot(for: $0.id).isEmpty }) {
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
        guard phase == .writing || phase == .picking else { return }
        advance(at: clock.time(at: now))
    }

    // MARK: Questions

    private func beginWriting(at t: TimeInterval) {
        fakes = [:]
        fakeOrder = []
        typedTruth = [:]
        choices = []
        picks = [:]
        roundPoints = [:]
        phase = .writing
        phaseEndsAt = t + settings.writeTime
        context?.play(.go)
        broadcastLayouts()
    }

    /// The truth plus every distinct fake, shuffled. Matching fakes share one choice.
    static func ballot(truth: String, fakes: [(PlayerID, String)], using rng: inout SeededGenerator) -> [Choice] {
        let groups = AnswerGrouper.group(fakes)
        var all = [(text: truth, isTruth: true, authors: [PlayerID]())]
            + groups.map { (text: $0.label, isTruth: false, authors: $0.members) }
        all.shuffle(using: &rng)
        return all.enumerated().map { Choice(id: $0.offset, text: $0.element.text, isTruth: $0.element.isTruth, authors: $0.element.authors) }
    }

    private func beginPicking(at t: TimeInterval) {
        guard phase == .writing, let current else { return }
        choices = Self.ballot(truth: current.answer, fakes: fakeOrder.compactMap { id in fakes[id].map { (id, $0) } }, using: &rng)
        phase = .picking
        phaseEndsAt = t + settings.pickTime
        context?.play(.timeUp)
        broadcastLayouts()
    }

    private func reveal(at t: TimeInterval) {
        guard phase == .picking, let context else { return }
        var points: [PlayerID: Int] = [:]
        for (picker, choiceID) in picks {
            guard let choice = choices.first(where: { $0.id == choiceID }) else { continue }
            if choice.isTruth {
                points[picker, default: 0] += settings.truthPoints
            } else {
                for author in choice.authors where author != picker {
                    points[author, default: 0] += settings.foolPoints
                }
            }
        }
        roundPoints = points
        for (player, earned) in points {
            scores[player, default: 0] += earned
            if earned > 0 { context.playHaptic(.success, for: player) }
        }
        context.setScores(scores)
        context.play(.correct)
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

    /// A new id after each try at the real answer, so the field clears.
    private func writeLayoutID(for player: PlayerID) -> String { "bluff-q\(questionIndex)-w\(typedTruth[player] ?? 0)" }
    private var pickLayoutID: String { "bluff-q\(questionIndex)-pick" }
    /// "answer-3" (the "answer-" prefix lets bots pick).
    static func optionID(_ choice: Int) -> String { "answer-\(choice)" }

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
            return waiting("bluff-paused", "Paused. Look at the TV.")
        }
        let score = scores[player.id] ?? 0
        let prompt = current?.prompt ?? ""
        switch phase {
        case .notStarted, .intro:
            return waiting("bluff-intro", "Bluff Stuff!\nWrite fake answers that sound real, then find the truth.")
        case .writing:
            if let mine = fakes[player.id] {
                return waiting("bluff-q\(questionIndex)-done", "Your fake: \(mine)\nWaiting for everyone else…")
            }
            return ControllerLayout(
                id: writeLayoutID(for: player.id),
                content: .textInput(.init(
                    prompt: prompt,
                    placeholder: "A fake that sounds true",
                    maxLength: Self.maxAnswerLength,
                    feedback: typedTruth[player.id] != nil ? "That's the real answer! Write a fake one." : nil
                )),
                hapticOnShow: .light
            )
        case .picking:
            if let picked = picks[player.id], let choice = choices.first(where: { $0.id == picked }) {
                return waiting("\(pickLayoutID)-done", "You picked: \(choice.text)\nFingers crossed…")
            }
            let options = ballot(for: player.id).map {
                ControllerLayout.Option(id: Self.optionID($0.id), label: $0.text, color: Self.choiceColor($0.id))
            }
            return ControllerLayout(
                id: pickLayoutID,
                content: .buttons(.init(prompt: "\(prompt)\nWhich one is TRUE?", options: options, columns: options.count > 4 ? 2 : nil)),
                hapticOnShow: .light
            )
        case .reveal:
            var lines: [String] = []
            if let picked = picks[player.id], let choice = choices.first(where: { $0.id == picked }) {
                lines.append(choice.isTruth ? "You found the truth! +\(settings.truthPoints)" : "Fooled! That was a fake.")
            }
            let fooled = choices.first { $0.authors.contains(player.id) }.map { pickers(of: $0).filter { $0 != player.id }.count } ?? 0
            if fooled > 0 { lines.append("Your fake fooled \(fooled)! +\(fooled * settings.foolPoints)") }
            lines.append("You have \(score) points.")
            return waiting("bluff-q\(questionIndex)-reveal", lines.joined(separator: "\n"))
        case .finished:
            let place = standings.first { $0.player.id == player.id }?.place ?? 0
            let message = place == 1
                ? "Master bluffer! You won with \(score) points."
                : "You finished \(Standing.ordinal(max(place, 1))) with \(score) points."
            return waiting("bluff-final", message)
        }
    }

    /// Ballot colors, the same on the TV and the phones.
    public static func choiceColor(_ id: Int) -> PlayerColor {
        let colors: [PlayerColor] = [.blue, .orange, .purple, .green, .pink, .teal, .red, .yellow, .lime, .navy, .maroon, .brown, .blue]
        return colors[id % colors.count]
    }
}
