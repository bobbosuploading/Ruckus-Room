import Foundation
import Observation

/// Trivia, decided entirely on the TV. Two modes:
/// - **Everyone answers:** each phone shows the answers; a correct answer scores 500–1000,
///   more the faster it was pressed (timed from the press on the phone, offset-corrected,
///   so a slower connection costs nothing).
/// - **Buzz in:** phones show a Buzz! button. The earliest press wins (judged by press time,
///   not arrival or sound), then that player picks the answer. Wrong answers cost points and
///   lock the player out of that question; the others can buzz again.
///
/// Kid mode (`Player.band`): kids see two or three answers instead of four, and a wrong buzz-in
/// answer costs them nothing.
///
/// Read aloud (`Settings.readAloud`): each question starts with a listening moment. The TV
/// shows the question and speaks it with its answers; phones say "Listen…" and take no answers
/// yet. The answer clock starts when the TV calls `finishReading(now:)` (or a generous
/// estimate runs out), so slow readers and fast readers start even.
///
/// Driven by `tick(now:)` with the host's monotonic time; all deadlines are in game time
/// (`GameClock`), so pausing freezes them.
@MainActor
@Observable
public final class TriviaGame: PartyGame {
    public enum Mode: String, Sendable, CaseIterable {
        case everyone, buzzIn
    }

    public struct Settings: Sendable, Equatable {
        public var mode: Mode
        public var questionCount: Int
        /// Time to answer a question (everyone mode), or to buzz in (buzz mode).
        public var answerTime: TimeInterval
        /// Time the player who buzzed has to pick an answer.
        public var buzzAnswerTime: TimeInterval
        public var introTime: TimeInterval
        public var revealTime: TimeInterval
        /// After the first buzz arrives, wait this long for presses that happened earlier on a
        /// slower link, then award the buzz to the earliest press.
        public var buzzWindow: TimeInterval
        public var buzzCorrectPoints: Int
        public var wrongBuzzPenalty: Int
        /// Shown on the intro screen, e.g. "History · Hard".
        public var subtitle: String?
        /// The TV reads each question and its answers aloud before the answer clock starts.
        public var readAloud: Bool
        /// Longest a question waits for the narrator, if it never says it finished.
        public var maxReadingTime: TimeInterval

        public init(
            mode: Mode = .everyone,
            questionCount: Int = 10,
            answerTime: TimeInterval = 20,
            buzzAnswerTime: TimeInterval = 8,
            introTime: TimeInterval = 5,
            revealTime: TimeInterval = 7,
            buzzWindow: TimeInterval = 0.15,
            buzzCorrectPoints: Int = 1000,
            wrongBuzzPenalty: Int = 250,
            subtitle: String? = nil,
            readAloud: Bool = false,
            maxReadingTime: TimeInterval = 30
        ) {
            self.mode = mode
            self.questionCount = questionCount
            self.answerTime = answerTime
            self.buzzAnswerTime = buzzAnswerTime
            self.introTime = introTime
            self.revealTime = revealTime
            self.buzzWindow = buzzWindow
            self.buzzCorrectPoints = buzzCorrectPoints
            self.wrongBuzzPenalty = wrongBuzzPenalty
            self.subtitle = subtitle
            self.readAloud = readAloud
            self.maxReadingTime = maxReadingTime
        }
    }

    public enum Phase: Equatable, Sendable {
        case notStarted, intro, question, reveal, finished
    }

    /// How a player did on the current question.
    public struct Result: Equatable, Sendable {
        public var choice: Int?
        public var points: Int
        public var isCorrect: Bool
    }

    public static let info = GameInfo(
        id: "trivia",
        name: "Trivia",
        tagline: "Everyone answers on their phone. Faster right answers score more.",
        category: .trivia,
        isKidFriendly: true
    )
    public static let buzzInfo = GameInfo(
        id: "trivia-buzz",
        name: "Buzzer Trivia",
        tagline: "First to buzz gets to answer. Wrong answers cost points.",
        category: .trivia,
        minPlayers: 2,
        isFastReaction: true
    )

    /// Answer colors, shared by the phone buttons and the TV tiles.
    public static let answerColors: [PlayerColor] = [.pink, .blue, .purple, .orange, .green, .teal]

    public let settings: Settings
    public let questions: [PreparedQuestion]

    public private(set) var phase: Phase = .notStarted
    public private(set) var questionIndex = 0
    public private(set) var scores: [PlayerID: Int] = [:]
    /// Current game time, refreshed every tick (drives the TV's timer bar).
    public private(set) var gameTime: TimeInterval = 0
    /// When the current phase ends, in game time. In buzz mode this is the buzz-in deadline.
    public private(set) var phaseEndsAt: TimeInterval = 0
    /// Who has locked in an answer this question (everyone mode). Choices stay secret until reveal.
    public private(set) var lockedIn: Set<PlayerID> = []
    /// Filled in at the reveal (everyone mode) or as each buzz is judged (buzz mode).
    public private(set) var results: [PlayerID: Result] = [:]
    /// Buzz mode: the player answering right now.
    public private(set) var buzzer: PlayerID?
    /// Buzz mode: when the current buzzer's time to answer runs out, in game time.
    public private(set) var buzzerDeadline: TimeInterval?
    /// Buzz mode: players who answered wrong this question.
    public private(set) var lockedOut: Set<PlayerID> = []
    /// Players who dropped mid-question; the game pauses until they're back or skipped.
    public private(set) var waitingFor: Set<PlayerID> = []
    /// Paused from the remote.
    public private(set) var isManuallyPaused = false
    /// Read aloud: the question is on screen and being spoken; answers open when it's done.
    public private(set) var isReading = false

    @ObservationIgnored private weak var context: (any GameContext)?
    @ObservationIgnored private var clock = GameClock(startingAt: 0)
    @ObservationIgnored private var choices: [PlayerID: Int] = [:]
    @ObservationIgnored private var answerElapsed: [PlayerID: TimeInterval] = [:]
    /// Players this question is waiting on (connected when it started, plus anyone who answered).
    @ObservationIgnored private var expected: Set<PlayerID> = []
    /// Dropped players the host chose to skip. They rejoin play when they reconnect.
    @ObservationIgnored private var sittingOut: Set<PlayerID> = []
    @ObservationIgnored private var questionStartedAt: TimeInterval = 0
    /// Read aloud: when the answers open even if the narrator hasn't said it's done, in game time.
    @ObservationIgnored private var readingEndsAt: TimeInterval = 0
    @ObservationIgnored private var pendingBuzzes: [PlayerID: TimeInterval] = [:]
    @ObservationIgnored private var buzzWindowEndsAt: TimeInterval?
    @ObservationIgnored private var questionTimeLeftAtBuzz: TimeInterval = 0
    /// Bumped after each wrong buzz so taps on an older screen are ignored.
    @ObservationIgnored private var attempt = 0

    public init(settings: Settings, questions: [PreparedQuestion], context: any GameContext) {
        self.settings = settings
        self.questions = Array(questions.prefix(max(1, settings.questionCount)))
        self.context = context
    }

    // MARK: State for the TV

    public var isPaused: Bool { isManuallyPaused || !waitingFor.isEmpty }
    public var isFinished: Bool { phase == .finished }

    public var currentQuestion: PreparedQuestion? {
        questions.indices.contains(questionIndex) ? questions[questionIndex] : nil
    }

    /// Seconds left on the question clock (frozen while a buzzer is answering).
    public var questionTimeLeft: TimeInterval {
        guard phase == .question else { return 0 }
        if isReading { return settings.answerTime }
        if buzzer != nil { return questionTimeLeftAtBuzz }
        return max(0, phaseEndsAt - gameTime)
    }

    public var questionTime: TimeInterval { settings.answerTime }

    public var buzzerTimeLeft: TimeInterval? {
        buzzerDeadline.map { max(0, $0 - gameTime) }
    }

    /// Seconds left in the intro or reveal.
    public var phaseTimeLeft: TimeInterval { max(0, phaseEndsAt - gameTime) }

    /// How many players picked each answer (shown at the reveal, everyone mode).
    public var answerCounts: [Int] {
        guard let question = currentQuestion else { return [] }
        var counts = Array(repeating: 0, count: question.answers.count)
        for choice in choices.values where counts.indices.contains(choice) {
            counts[choice] += 1
        }
        return counts
    }

    /// Everyone still in the room, best score first.
    public var standings: [Standing] {
        Standing.rank(context?.players ?? [], scores: scores)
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
        updateWaiting()
        applyPause(now: now)
        gameTime = clock.time(at: now)
        guard !isPaused else { return }
        let t = gameTime

        switch phase {
        case .intro:
            if t >= phaseEndsAt { beginQuestion(0, at: t) }
        case .question:
            if isReading {
                if t >= readingEndsAt { openAnswers(at: t) }
                return
            }
            switch settings.mode {
            case .everyone:
                if everyoneAnswered {
                    reveal(at: t)
                } else if t >= phaseEndsAt {
                    reveal(at: t, sound: .timeUp)
                }
            case .buzzIn:
                if let windowEnd = buzzWindowEndsAt {
                    if t >= windowEnd { awardBuzz(at: t) }
                } else if buzzer != nil, let deadline = buzzerDeadline {
                    if t >= deadline { judgeBuzz(choice: nil, at: t) }
                } else if t >= phaseEndsAt {
                    reveal(at: t, sound: .timeUp)
                } else if nobodyLeftToBuzz {
                    reveal(at: t)
                }
            }
        case .reveal:
            if t >= phaseEndsAt {
                if questionIndex + 1 < questions.count {
                    beginQuestion(questionIndex + 1, at: t)
                } else {
                    finish()
                }
            }
        case .notStarted, .finished:
            break
        }
    }

    public func handle(_ envelope: Envelope, from player: PlayerID, now: TimeInterval) {
        // No answers or buzzes while the question is being read out.
        guard phase == .question, !isReading, case .input(let input) = envelope.message, let context else { return }
        let hostPress = context.hostTime(of: envelope, from: player) ?? now
        // Presses made while the game was already paused don't count (phones show "Paused").
        if let pausedAt = clock.pausedAt, hostPress > pausedAt { return }
        let current = clock.time(at: now)
        let pressed = min(current, clock.time(at: hostPress))

        switch settings.mode {
        case .everyone:
            guard input.layoutID == questionLayoutID,
                  case .button(let id) = input.value,
                  let choice = answerIndex(from: id),
                  choices[player] == nil,
                  pressed <= phaseEndsAt
            else { return }
            choices[player] = choice
            answerElapsed[player] = min(max(0, pressed - questionStartedAt), settings.answerTime)
            lockedIn.insert(player)
            expected.insert(player)
            sittingOut.remove(player)
            context.playHaptic(.light, for: player)
            context.play(.lockIn)
            if let p = playerInfo(player) {
                context.showLayout(layout(for: p), to: player)
            }
            if !isPaused, everyoneAnswered { reveal(at: current) }

        case .buzzIn:
            switch input.value {
            case .tap:
                guard input.layoutID == buzzLayoutID,
                      buzzer == nil,
                      !lockedOut.contains(player),
                      pendingBuzzes[player] == nil,
                      pressed <= phaseEndsAt
                else { return }
                pendingBuzzes[player] = pressed
                expected.insert(player)
                if buzzWindowEndsAt == nil {
                    buzzWindowEndsAt = current + settings.buzzWindow
                }
                context.playHaptic(.medium, for: player)
            case .button(let id):
                guard input.layoutID == buzzAnswerLayoutID, player == buzzer,
                      let choice = answerIndex(from: id)
                else { return }
                judgeBuzz(choice: choice, at: current)
            default:
                return
            }
        }
    }

    public func setPaused(_ paused: Bool, now: TimeInterval) {
        guard phase != .finished else { return }
        isManuallyPaused = paused
        updateWaiting()
        applyPause(now: now)
        gameTime = clock.time(at: now)
    }

    /// "Skip" on the TV while waiting for dropped players: they sit out until they reconnect.
    public func skipWaiting(now: TimeInterval) {
        guard !waitingFor.isEmpty else { return }
        sittingOut.formUnion(waitingFor)
        if let current = buzzer, waitingFor.contains(current) {
            // The player who buzzed dropped: no penalty, but they're out of this question.
            lockedOut.insert(current)
            buzzer = nil
            buzzerDeadline = nil
            attempt += 1
            phaseEndsAt = clock.time(at: now) + max(questionTimeLeftAtBuzz, 5)
        }
        waitingFor = []
        applyPause(now: now)
        broadcastLayouts()
    }

    /// Goes straight to the reveal (pause menu's "Skip question").
    public func skipQuestion(now: TimeInterval) {
        guard phase == .question else { return }
        waitingFor = []
        reveal(at: clock.time(at: now))
    }

    /// Read aloud: the TV finished speaking the question, so the answer clock starts now.
    /// While paused, the answers open as soon as play resumes.
    public func finishReading(now: TimeInterval) {
        guard phase == .question, isReading else { return }
        let t = clock.time(at: now)
        readingEndsAt = min(readingEndsAt, t)
        if !isPaused {
            gameTime = t
            openAnswers(at: t)
        }
    }

    // MARK: Read aloud

    /// What the TV reads aloud for a question, in the parts it's said in: the question, then
    /// (after a short beat) the answers by name, not letter ("A" is easily heard as a word).
    /// Questions without choices are one part.
    public static func spokenParts(for question: PreparedQuestion) -> [String] {
        var prompt = question.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = prompt.last, !".?!".contains(last) { prompt += "." }
        let answers = question.answers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard answers.count > 1 else { return [prompt] }
        let list = answers.dropLast().joined(separator: ", ") + ", or " + answers[answers.count - 1]
        return [prompt, "Is it \(list)?"]
    }

    /// Everything the TV reads aloud for a question, as one line.
    public static func spokenText(for question: PreparedQuestion) -> String {
        spokenParts(for: question).joined(separator: " ")
    }

    /// What the TV says at the reveal.
    public static func spokenAnswer(for question: PreparedQuestion) -> String {
        "It's \(question.correctAnswer)!"
    }

    /// A generous guess at how long `spokenText` takes to say (about two words a second, which
    /// is slower than the TV's voice), so a narrator that never reports back can't stall the game.
    public static func readingEstimate(for question: PreparedQuestion, limit: TimeInterval = 30) -> TimeInterval {
        let words = spokenText(for: question).split(whereSeparator: \.isWhitespace).count
        return min(max(Double(words) / 2 + 2, 4), limit)
    }

    // MARK: Phases

    private func beginQuestion(_ index: Int, at t: TimeInterval) {
        questionIndex = index
        phase = .question
        questionStartedAt = t
        phaseEndsAt = t + settings.answerTime
        isReading = false
        if settings.readAloud, let question = currentQuestion {
            isReading = true
            readingEndsAt = t + Self.readingEstimate(for: question, limit: settings.maxReadingTime)
            phaseEndsAt = readingEndsAt + settings.answerTime
        }
        choices = [:]
        answerElapsed = [:]
        lockedIn = []
        results = [:]
        buzzer = nil
        buzzerDeadline = nil
        lockedOut = []
        pendingBuzzes = [:]
        buzzWindowEndsAt = nil
        attempt = 0
        expected = Set((context?.players ?? []).filter(\.isConnected).map(\.id)).subtracting(sittingOut)
        broadcastLayouts()
    }

    /// Read aloud: the question has been read, so answers (or buzzes) open and the clock starts.
    private func openAnswers(at t: TimeInterval) {
        isReading = false
        questionStartedAt = t
        phaseEndsAt = t + settings.answerTime
        broadcastLayouts()
    }

    private func awardBuzz(at t: TimeInterval) {
        buzzWindowEndsAt = nil
        let earliest = pendingBuzzes.min { a, b in
            a.value != b.value ? a.value < b.value : a.key.rawValue < b.key.rawValue
        }
        pendingBuzzes = [:]
        guard let winner = earliest?.key else { return }
        buzzer = winner
        questionTimeLeftAtBuzz = max(0, phaseEndsAt - t)
        buzzerDeadline = t + settings.buzzAnswerTime
        if let color = playerInfo(winner)?.color {
            context?.play(.buzz(color))
        }
        context?.playHaptic(.heavy, for: winner)
        broadcastLayouts()
    }

    private func judgeBuzz(choice: Int?, at t: TimeInterval) {
        guard let player = buzzer, let question = currentQuestion, let context else { return }
        buzzer = nil
        buzzerDeadline = nil
        if let choice, choice == question.correctIndex {
            let points = settings.buzzCorrectPoints
            results[player] = Result(choice: choice, points: points, isCorrect: true)
            scores[player, default: 0] += points
            context.setScores(scores)
            context.playHaptic(.success, for: player)
            reveal(at: t, sound: .correct)
            return
        }
        // A wrong answer costs points (not for kids); running out of time just locks the player out.
        let isKid = context.players.first { $0.id == player }?.kid == true
        let penalty = choice == nil || isKid ? 0 : settings.wrongBuzzPenalty
        results[player] = Result(choice: choice, points: -penalty, isCorrect: false)
        scores[player, default: 0] -= penalty
        context.setScores(scores)
        context.playHaptic(.fail, for: player)
        context.play(.wrong)
        lockedOut.insert(player)
        attempt += 1
        phaseEndsAt = t + max(questionTimeLeftAtBuzz, 5)
        if nobodyLeftToBuzz {
            reveal(at: t)
        } else {
            broadcastLayouts()
        }
    }

    private func reveal(at t: TimeInterval, sound: GameSound? = nil) {
        guard let question = currentQuestion, let context else { return }
        phase = .reveal
        isReading = false
        phaseEndsAt = t + settings.revealTime
        buzzer = nil
        buzzerDeadline = nil
        buzzWindowEndsAt = nil
        pendingBuzzes = [:]
        waitingFor = []

        switch settings.mode {
        case .everyone:
            var anyCorrect = false
            for player in expected.union(choices.keys) {
                guard let choice = choices[player] else {
                    results[player] = Result(choice: nil, points: 0, isCorrect: false)
                    continue
                }
                let isCorrect = choice == question.correctIndex
                let points = isCorrect ? Self.points(elapsed: answerElapsed[player] ?? 0, limit: settings.answerTime) : 0
                results[player] = Result(choice: choice, points: points, isCorrect: isCorrect)
                scores[player, default: 0] += points
                anyCorrect = anyCorrect || isCorrect
                context.playHaptic(isCorrect ? .success : .fail, for: player)
            }
            context.setScores(scores)
            context.play(anyCorrect ? .correct : (sound ?? .wrong))
        case .buzzIn:
            if let sound { context.play(sound) }
        }
        broadcastLayouts()
    }

    private func finish() {
        phase = .finished
        waitingFor = []
        context?.setScores(scores)
        context?.play(.gameOver)
        broadcastLayouts()
        context?.gameDidFinish()
    }

    // MARK: Scoring

    /// 1000 for an instant answer down to 500 at the buzzer, in steps of 10.
    public static func points(elapsed: TimeInterval, limit: TimeInterval) -> Int {
        let fraction = 1 - min(max(elapsed / max(limit, 0.001), 0), 1)
        return Int(((500 + 500 * fraction) / 10).rounded()) * 10
    }

    // MARK: Pausing and dropped players

    private var everyoneAnswered: Bool {
        expected.subtracting(choices.keys).subtracting(sittingOut).isEmpty
    }

    private var nobodyLeftToBuzz: Bool {
        !(context?.players ?? []).contains { $0.isConnected && !lockedOut.contains($0.id) }
    }

    /// Pauses for players who dropped while the question needs them, and resumes once
    /// they're back (or gone for good).
    private func updateWaiting() {
        guard let context else { return }
        let players = Dictionary(uniqueKeysWithValues: context.players.map { ($0.id, $0) })
        // Back (or removed after the hold ran out): stop waiting.
        waitingFor = waitingFor.filter { players[$0]?.isConnected == false }
        sittingOut = sittingOut.filter { players[$0]?.isConnected != true }
        expected = expected.filter { players[$0] != nil }
        guard phase == .question else { return }

        let needed: Set<PlayerID>
        switch settings.mode {
        case .everyone: needed = expected.subtracting(choices.keys).subtracting(sittingOut)
        case .buzzIn: needed = buzzer.map { [$0] } ?? []
        }
        for id in needed where players[id]?.isConnected == false {
            waitingFor.insert(id)
        }
    }

    private func applyPause(now: TimeInterval) {
        let shouldPause = isPaused
        guard shouldPause != clock.isPaused else { return }
        if shouldPause {
            clock.pause(at: now)
        } else {
            clock.resume(at: now)
        }
        broadcastLayouts()
    }

    // MARK: Layouts

    private var questionLayoutID: String { "trivia-q\(questionIndex)" }
    private var buzzLayoutID: String { "trivia-q\(questionIndex)-buzz\(attempt)" }
    private var buzzAnswerLayoutID: String { "trivia-q\(questionIndex)-answer\(attempt)" }

    private func answerIndex(from buttonID: String) -> Int? {
        guard buttonID.hasPrefix("answer-"), let index = Int(buttonID.dropFirst("answer-".count)),
              currentQuestion?.answers.indices.contains(index) == true
        else { return nil }
        return index
    }

    /// Kids get fewer answers (`AgeBand.triviaAnswerCount`: two up to age 9, three for 10–12):
    /// the right one plus wrong ones that vary from question to question. Ids keep the
    /// original indexes, so judging is unchanged.
    private func answerOptions(_ question: PreparedQuestion, for player: Player) -> [ControllerLayout.Option] {
        let all = answerOptions(question)
        guard let count = player.band.triviaAnswerCount, all.count > count, count >= 2 else { return all }
        let wrong = all.indices.filter { $0 != question.correctIndex }
        let first = (questionIndex + player.id.rawValue.count) % wrong.count
        let keep = Set((0..<(count - 1)).map { wrong[(first + $0) % wrong.count] })
        return all.indices.filter { $0 == question.correctIndex || keep.contains($0) }.map { all[$0] }
    }

    /// "A", "B", "C"… as on the TV's answer tiles.
    public static func answerLetter(_ index: Int) -> String {
        String(UnicodeScalar(UInt8(65 + index % 26)))
    }

    /// Answers sit two to a row, in the same spots as the TV's grid (A B / C D).
    static let answerColumns = 2

    private func answerOptions(_ question: PreparedQuestion) -> [ControllerLayout.Option] {
        question.answers.enumerated().map { index, answer in
            ControllerLayout.Option(
                id: "answer-\(index)",
                label: answer,
                color: Self.answerColors[index % Self.answerColors.count],
                badge: Self.answerLetter(index)
            )
        }
    }

    private func playerInfo(_ id: PlayerID) -> Player? {
        context?.players.first { $0.id == id }
    }

    private func waiting(_ id: String, _ message: String) -> ControllerLayout {
        ControllerLayout(id: id, content: .waiting(.init(message: message)))
    }

    private func broadcastLayouts() {
        guard let context else { return }
        for player in context.players where player.isConnected {
            context.showLayout(layout(for: player), to: player.id)
        }
    }

    public func layout(for player: Player) -> ControllerLayout {
        if isPaused, phase != .finished {
            return waiting("trivia-paused", "Paused. Look at the TV.")
        }
        guard let question = currentQuestion else {
            return waiting("trivia-empty", "Look at the TV.")
        }
        let score = scores[player.id] ?? 0

        switch phase {
        case .notStarted, .intro:
            switch settings.mode {
            case .everyone:
                return waiting("trivia-intro", "Get ready! Answer on your phone.\nFaster right answers score more.")
            case .buzzIn:
                return waiting("trivia-intro", "Get ready! Buzz in first, then pick the answer on your phone.")
            }

        case .question:
            if isReading {
                return waiting("\(questionLayoutID)-listen", "Listen…\n\n\(question.prompt)")
            }
            switch settings.mode {
            case .everyone:
                if let choice = choices[player.id] {
                    return waiting("\(questionLayoutID)-locked", "Locked in: \(question.answers[choice])\nWaiting for the others…")
                }
                return ControllerLayout(
                    id: questionLayoutID,
                    content: .buttons(.init(prompt: question.prompt, options: answerOptions(question, for: player), columns: Self.answerColumns))
                )
            case .buzzIn:
                if buzzer == player.id {
                    return ControllerLayout(
                        id: buzzAnswerLayoutID,
                        content: .buttons(.init(prompt: "You buzzed in! Pick your answer.", options: answerOptions(question, for: player), columns: Self.answerColumns))
                    )
                }
                if let buzzer {
                    let name = playerInfo(buzzer)?.name ?? "Someone"
                    return waiting("\(questionLayoutID)-wait\(attempt)", "\(name) buzzed in!")
                }
                if lockedOut.contains(player.id) {
                    return waiting("\(questionLayoutID)-out", "You're locked out of this one.\nWatch the TV!")
                }
                return ControllerLayout(id: buzzLayoutID, content: .bigButton(.init(label: "Buzz!", color: player.color)))
            }

        case .reveal:
            let answer = question.correctAnswer
            let message: String
            if let result = results[player.id] {
                if result.isCorrect {
                    message = "Correct! +\(result.points)"
                } else if result.points < 0 {
                    message = "Wrong answer: \(result.points)\nIt was \(answer)."
                } else if result.choice != nil {
                    message = "Not quite. It was \(answer)."
                } else {
                    message = "The answer was \(answer)."
                }
            } else {
                message = "The answer was \(answer)."
            }
            return waiting("\(questionLayoutID)-reveal", "\(message)\nYou have \(score) points.")

        case .finished:
            let standing = standings.first { $0.player.id == player.id }
            let place = standing?.place ?? 0
            let message = place == 1
                ? "You won with \(score) points!"
                : "You finished \(Standing.ordinal(max(place, 1))) with \(score) points."
            return waiting("trivia-final", message)
        }
    }
}
