import Foundation
import Observation

/// Draw & Guess, decided entirely on the TV. Each turn one player (the drawer) picks one of
/// a few secret words and draws it with a finger on their phone; the drawing streams to the
/// TV live, and everyone else types guesses on their phones. Close spellings count. Faster
/// right guesses score more, and the drawer scores for each player who gets it. The drawer
/// rotates through everyone, `rounds` times.
///
/// Kid mode (`Player.band` under 13) helps young guessers spell: sounds-like guesses count, the
/// hint starts with the first letter, and after a while (`kidPicksAfter` for ages 7–9, half
/// that for 4–6, double for 10–12) a few word buttons appear under the field (the answer plus
/// decoys) so they can tap instead of type. After a wrong tap the buttons lock for
/// `kidPickCooldown` seconds (typing still works), so tapping every button isn't a strategy.
/// Kids who draw are offered easier words.
///
/// Driven by `tick(now:)` with the host's monotonic time; deadlines are in game time
/// (`GameClock`), so pausing freezes them.
@MainActor
@Observable
public final class DrawingGame: PausableGame {
    public struct Settings: Sendable, Equatable {
        /// Times each player draws.
        public var rounds: Int
        /// How many words the drawer picks from.
        public var wordChoices: Int
        public var introTime: TimeInterval
        /// Time the drawer has to pick a word before the first one is picked for them.
        public var chooseTime: TimeInterval
        public var drawTime: TimeInterval
        public var revealTime: TimeInterval
        /// Points for an instant right guess, falling to `minGuessPoints` at the buzzer.
        public var maxGuessPoints: Int
        public var minGuessPoints: Int
        /// Drawer's points for each player who guesses right.
        public var drawerPointsPerGuess: Int
        /// Fractions of the drawing time at which a letter of the word is revealed.
        public var hintTimes: [Double]
        /// Shown on the intro screen, e.g. "Animals · Easy".
        public var subtitle: String?
        /// Seconds into the drawing before 7–9 year-olds get word buttons to tap (see
        /// `AgeBand.wordButtonsAfter(base:)` for the other bands).
        public var kidPicksAfter: TimeInterval
        /// How many word buttons kids get (the answer plus decoys).
        public var kidPickCount: Int
        /// Seconds a kid's word buttons are locked after a wrong tap, so they can't just tap
        /// through them all. Typed guesses are never locked.
        public var kidPickCooldown: TimeInterval
        /// Kids crowd: the pool is kids packs, where difficulty means age (1: 4–6, 2: 7–9,
        /// 3: 10–12), and each drawer is offered words for their own band. Otherwise kids who
        /// draw are offered the easiest words in the pool and grown-ups get any.
        public var wordsByAge: Bool
        /// Mixed topics: show each word's topic (e.g. "Food") on the TV and guessers' phones,
        /// as trivia does, so guessers have somewhere to start.
        public var showsWordTopic: Bool

        public init(
            rounds: Int = 1,
            wordChoices: Int = 3,
            introTime: TimeInterval = 5,
            chooseTime: TimeInterval = 15,
            drawTime: TimeInterval = 80,
            revealTime: TimeInterval = 6,
            maxGuessPoints: Int = 1000,
            minGuessPoints: Int = 400,
            drawerPointsPerGuess: Int = 200,
            hintTimes: [Double] = [0.5, 0.75],
            subtitle: String? = nil,
            kidPicksAfter: TimeInterval = 12,
            kidPickCount: Int = 4,
            kidPickCooldown: TimeInterval = 5,
            wordsByAge: Bool = false,
            showsWordTopic: Bool = false
        ) {
            self.rounds = rounds
            self.wordChoices = wordChoices
            self.introTime = introTime
            self.chooseTime = chooseTime
            self.drawTime = drawTime
            self.revealTime = revealTime
            self.maxGuessPoints = maxGuessPoints
            self.minGuessPoints = minGuessPoints
            self.drawerPointsPerGuess = drawerPointsPerGuess
            self.hintTimes = hintTimes
            self.subtitle = subtitle
            self.kidPicksAfter = kidPicksAfter
            self.kidPickCount = kidPickCount
            self.kidPickCooldown = kidPickCooldown
            self.wordsByAge = wordsByAge
            self.showsWordTopic = showsWordTopic
        }
    }

    public enum Phase: Equatable, Sendable {
        case notStarted, intro, choosing, drawing, reveal, finished
    }

    /// One line in the TV's guess feed.
    public struct Guess: Identifiable, Equatable, Sendable {
        public var id: Int
        public var player: PlayerID
        /// What they typed. The TV hides it for right and close guesses.
        public var text: String
        public var verdict: GuessMatcher.Verdict
        public var points: Int
    }

    public static let info = GameInfo(
        id: "drawing",
        name: "Draw & Guess",
        tagline: "Take turns drawing a secret word on your phone. Everyone else races to guess it.",
        category: .drawing,
        minPlayers: 2,
        isKidFriendly: true
    )

    /// Pen colors on the drawer's phone.
    public static let palette = ["#1C1C1E", "#FF3B30", "#FF9500", "#FFCC00", "#34C759", "#007AFF", "#AF52DE", "#8E5A2B", "#FFFFFF"]
    /// Most points a drawing can hold, so a phone's layout (which carries the drawing) stays small.
    public static let maxPoints = 12_000

    public let settings: Settings

    public private(set) var phase: Phase = .notStarted
    public private(set) var scores: [PlayerID: Int] = [:]
    /// Current game time, refreshed every tick (drives the TV's timer).
    public private(set) var gameTime: TimeInterval = 0
    /// When the current phase ends, in game time.
    public private(set) var phaseEndsAt: TimeInterval = 0
    /// Index into the turn order of the current turn.
    public private(set) var turnIndex = -1
    public private(set) var drawer: PlayerID?
    /// Words the drawer is choosing between.
    public private(set) var choices: [PreparedWord] = []
    /// The secret word (nil while choosing).
    public private(set) var word: PreparedWord?
    /// The drawing so far, in stroke order.
    public private(set) var strokes: [Stroke] = []
    /// This turn's guesses, oldest first.
    public private(set) var guesses: [Guess] = []
    /// Who guessed right this turn, first first.
    public private(set) var solvedBy: [PlayerID] = []
    /// Points each player won this turn (shown at the reveal).
    public private(set) var turnPoints: [PlayerID: Int] = [:]
    /// Letter positions shown in the hint.
    public private(set) var revealedLetters: Set<Int> = []
    /// The drawer dropped; the game pauses until they're back or skipped.
    public private(set) var waitingFor: Set<PlayerID> = []
    public private(set) var isManuallyPaused = false

    @ObservationIgnored private weak var context: (any GameContext)?
    @ObservationIgnored private var clock = GameClock(startingAt: 0)
    private let wordPool: [PreparedWord]
    /// Keys of words already offered this game, so nobody is offered the same word twice.
    @ObservationIgnored private var offered: Set<String> = []
    /// Who draws each turn, and in which round.
    @ObservationIgnored private var turnOrder: [(player: PlayerID, round: Int)] = []
    @ObservationIgnored private var drawStartedAt: TimeInterval = 0
    /// Wrong guesses per player this turn; part of the guess layout's id so the field clears.
    @ObservationIgnored private var attempts: [PlayerID: Int] = [:]
    @ObservationIgnored private var feedback: [PlayerID: String] = [:]
    @ObservationIgnored private var pointCount = 0
    @ObservationIgnored private var rng: SeededGenerator
    /// Word buttons for kids this turn (the answer plus decoys), in display order.
    @ObservationIgnored private var kidPicks: [String] = []
    /// Buttons each kid already tried (wrong ones disappear).
    @ObservationIgnored private var kidPicksTried: [PlayerID: Set<String>] = [:]
    /// Kids whose word buttons have appeared this turn.
    @ObservationIgnored private var kidPicksShownTo: Set<PlayerID> = []
    /// Game time each kid's word buttons unlock after a wrong tap.
    @ObservationIgnored private var kidPicksLockedUntil: [PlayerID: TimeInterval] = [:]

    /// `words` should hold at least `wordChoices` per turn; it's reused from the start if it runs out.
    public init(settings: Settings, words: [PreparedWord], context: any GameContext, rng: SeededGenerator = SeededGenerator()) {
        self.settings = settings
        self.wordPool = words
        self.context = context
        self.rng = rng
    }

    // MARK: State for the TV

    public var isPaused: Bool { isManuallyPaused || !waitingFor.isEmpty }
    public var isFinished: Bool { phase == .finished }

    public var standings: [Standing] {
        Standing.rank(context?.players ?? [], scores: scores)
    }

    public var turnCount: Int { turnOrder.count }
    public var round: Int { turnOrder.indices.contains(turnIndex) ? turnOrder[turnIndex].round : 1 }

    /// Seconds left in the current phase.
    public var timeLeft: TimeInterval { max(0, phaseEndsAt - gameTime) }

    /// The drawing clock; nil while choosing a word, at the reveal, and between turns.
    public var countdownTimeLeft: TimeInterval? { phase == .drawing ? timeLeft : nil }

    /// Length of the current phase, for the TV's timer bar.
    public var phaseLength: TimeInterval {
        switch phase {
        case .intro: settings.introTime
        case .choosing: settings.chooseTime
        case .drawing: settings.drawTime
        case .reveal: settings.revealTime
        case .notStarted, .finished: 1
        }
    }

    /// The current word's topic when topics are mixed (`Settings.showsWordTopic`), else nil.
    public var wordTopic: String? {
        guard settings.showsWordTopic else { return nil }
        return word?.topic
    }

    /// The word as blanks with any revealed letters, e.g. "L _ _ _ _".
    public var hint: String {
        guard let word else { return "" }
        return GuessMatcher.hint(for: word.word, revealed: revealedLetters)
    }

    /// Players who can guess this turn (connected, not drawing).
    public var guessers: [Player] {
        (context?.players ?? []).filter { $0.isConnected && $0.id != drawer }
    }

    public var skipLabel: String? {
        switch phase {
        case .choosing, .drawing: "Skip turn"
        default: nil
        }
    }

    // MARK: PartyGame

    public func start(now: TimeInterval) {
        guard phase == .notStarted, let context else { return }
        clock = GameClock(startingAt: now)
        gameTime = 0
        let players = context.players.filter(\.isConnected)
        scores = Dictionary(uniqueKeysWithValues: context.players.map { ($0.id, 0) })
        context.setScores(scores)
        turnOrder = (1...max(1, settings.rounds)).flatMap { round in players.map { (player: $0.id, round: round) } }
        phase = .intro
        phaseEndsAt = settings.introTime
        broadcastLayouts()
    }

    public func tick(now: TimeInterval) {
        guard phase != .notStarted, phase != .finished else { return }
        updateWaiting(now: now)
        applyPause(now: now)
        gameTime = clock.time(at: now)
        guard !isPaused else { return }
        let t = gameTime

        switch phase {
        case .intro:
            if t >= phaseEndsAt { beginTurn(after: -1, at: t) }
        case .choosing:
            if t >= phaseEndsAt, let first = choices.first { choose(first, at: t) }
        case .drawing:
            if t >= phaseEndsAt {
                reveal(at: t, sound: solvedBy.isEmpty ? .timeUp : .lockIn)
            } else if everyoneSolved {
                reveal(at: t, sound: nil)
            } else {
                revealHints(at: t)
                showKidPicksIfDue(at: t)
                unlockKidPicksIfDue(at: t)
            }
        case .reveal:
            if t >= phaseEndsAt { beginTurn(after: turnIndex, at: t) }
        case .notStarted, .finished:
            break
        }
    }

    public func handle(_ envelope: Envelope, from player: PlayerID, now: TimeInterval) {
        guard case .input(let input) = envelope.message, let context else { return }
        let current = clock.time(at: now)

        switch input.value {
        case .button(let id) where player == drawer && phase == .choosing && input.layoutID == chooseLayoutID:
            guard id.hasPrefix("word-"), let index = Int(id.dropFirst("word-".count)), choices.indices.contains(index) else { return }
            choose(choices[index], at: current)

        case .button(let id) where player == drawer && phase == .drawing && input.layoutID == canvasLayoutID:
            switch id {
            case "undo":
                if let last = strokes.popLast() { pointCount -= last.points.count }
            case "clear":
                strokes = []
                pointCount = 0
            default:
                break
            }

        case .strokes(let batch) where player == drawer && phase == .drawing && input.layoutID == canvasLayoutID:
            add(batch)

        case .text(let text) where player != drawer && phase == .drawing && !isPaused:
            guard input.layoutID == guessLayoutID(for: player), !solvedBy.contains(player), let word else { return }
            let hostPress = context.hostTime(of: envelope, from: player) ?? now
            let pressed = min(current, clock.time(at: hostPress))
            guard pressed <= phaseEndsAt else { return }
            let guess = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            guard !guess.isEmpty else { return }
            gameTime = max(gameTime, current) // so the screen we send back counts from now
            let tapped = isKidPickTap(guess, from: player)
            if tapped, kidPicksLocked(for: player, at: current) {
                // Phones grey the buttons out while locked; this catches older phones.
                feedback[player] = "Hold on! Think about it, then tap again when the timer ends."
                if let info = playerInfo(player) { context.showLayout(layout(for: info), to: player) }
                return
            }
            judge(guess, from: player, word: word, elapsed: pressed - drawStartedAt, at: current, tapped: tapped)

        default:
            return
        }
    }

    public func setPaused(_ paused: Bool, now: TimeInterval) {
        guard phase != .finished else { return }
        isManuallyPaused = paused
        updateWaiting(now: now)
        applyPause(now: now)
        gameTime = clock.time(at: now)
    }

    /// Skipping a dropped drawer ends their turn.
    public func skipWaiting(now: TimeInterval) {
        guard !waitingFor.isEmpty else { return }
        waitingFor = []
        skip(now: now)
    }

    /// Ends the current turn: straight to the next drawer while choosing, to the reveal while drawing.
    public func skip(now: TimeInterval) {
        let t = clock.time(at: now)
        switch phase {
        case .choosing:
            waitingFor = []
            beginTurn(after: turnIndex, at: t)
        case .drawing:
            waitingFor = []
            reveal(at: t, sound: nil)
        default:
            return
        }
        applyPause(now: now)
    }

    // MARK: Turns

    private func beginTurn(after index: Int, at t: TimeInterval) {
        guard let context else { return }
        // Next drawer who's still here; players who left or are offline lose this turn.
        let connected = Set(context.players.filter(\.isConnected).map(\.id))
        guard let next = turnOrder.indices.first(where: { $0 > index && connected.contains(turnOrder[$0].player) }) else {
            finish()
            return
        }
        turnIndex = next
        drawer = turnOrder[next].player
        word = nil
        strokes = []
        pointCount = 0
        guesses = []
        solvedBy = []
        turnPoints = [:]
        revealedLetters = []
        attempts = [:]
        feedback = [:]
        kidPicks = []
        kidPicksTried = [:]
        kidPicksShownTo = []
        kidPicksLockedUntil = [:]
        choices = takeWords(settings.wordChoices, for: playerInfo(turnOrder[next].player))
        phase = .choosing
        phaseEndsAt = t + settings.chooseTime
        broadcastLayouts()
    }

    /// Words for the drawer to pick from: ones not offered yet this game first, then the ones
    /// nearest the drawer's level (`drawLevel(for:)`), in pool order (the pool is shuffled).
    private func takeWords(_ count: Int, for drawer: Player?) -> [PreparedWord] {
        guard !wordPool.isEmpty else { return [PreparedWord(key: "none", word: "house")] }
        if offered.count >= wordPool.count { offered = [] } // a long game starts the pool over
        let level = drawer.flatMap { drawLevel(for: $0) }
        func rank(_ word: PreparedWord) -> Int {
            (offered.contains(word.key) ? 10 : 0) + (level.map { abs(word.level - $0) } ?? 0)
        }
        let picked = wordPool.enumerated()
            .sorted { a, b in
                let ra = rank(a.element), rb = rank(b.element)
                return ra != rb ? ra < rb : a.offset < b.offset
            }
            .prefix(min(max(1, count), wordPool.count))
            .map(\.element)
        offered.formUnion(picked.map(\.key))
        return picked
    }

    /// The word level a drawer should get, or nil for any.
    private func drawLevel(for player: Player) -> Int? {
        if settings.wordsByAge { return player.band.kidsLevel }
        return player.kid ? 1 : nil
    }

    private func choose(_ chosen: PreparedWord, at t: TimeInterval) {
        word = chosen
        kidPicks = makeKidPicks(answer: chosen)
        phase = .drawing
        drawStartedAt = t
        phaseEndsAt = t + settings.drawTime
        context?.play(.lockIn)
        broadcastLayouts()
    }

    private func add(_ batch: [Stroke]) {
        for var stroke in batch {
            let room = Self.maxPoints - pointCount
            guard room > 0 else { return }
            if stroke.points.count > room { stroke.points = Array(stroke.points.prefix(room)) }
            stroke.points = stroke.points.map { StrokePoint(x: min(max($0.x, 0), 1), y: min(max($0.y, 0), 1)) }
            stroke.width = min(max(stroke.width, 0.002), 0.1)
            pointCount += stroke.points.count
            // Batches of a stroke share its id; usually it's the last one.
            if let index = strokes.lastIndex(where: { $0.id == stroke.id }) {
                strokes[index].points += stroke.points
                strokes[index].isEnd = strokes[index].isEnd || stroke.isEnd
            } else {
                strokes.append(stroke)
            }
        }
    }

    private func judge(_ text: String, from player: PlayerID, word: PreparedWord, elapsed: TimeInterval, at t: TimeInterval, tapped: Bool = false) {
        guard let context else { return }
        let isKid = playerInfo(player)?.kid == true
        let verdict = GuessMatcher.judge(text, against: word.word, alternates: word.alternates, forgiving: isKid)
        // A wrong word button disappears for that kid.
        if verdict != .correct, let tried = kidPicks.first(where: { GuessMatcher.normalize($0) == GuessMatcher.normalize(text) }) {
            kidPicksTried[player, default: []].insert(tried)
        }
        if verdict != .correct, tapped, settings.kidPickCooldown > 0 {
            kidPicksLockedUntil[player] = t + settings.kidPickCooldown
        }
        var points = 0
        switch verdict {
        case .correct:
            points = Self.points(elapsed: elapsed, limit: settings.drawTime, max: settings.maxGuessPoints, min: settings.minGuessPoints)
            solvedBy.append(player)
            turnPoints[player, default: 0] += points
            scores[player, default: 0] += points
            if let drawer {
                turnPoints[drawer, default: 0] += settings.drawerPointsPerGuess
                scores[drawer, default: 0] += settings.drawerPointsPerGuess
                context.playHaptic(.light, for: drawer)
            }
            context.setScores(scores)
            context.playHaptic(.success, for: player)
            context.play(.correct)
        case .close:
            attempts[player, default: 0] += 1
            feedback[player] = "So close! \"\(text)\" is nearly it."
            context.playHaptic(.medium, for: player)
        case .wrong:
            attempts[player, default: 0] += 1
            feedback[player] = tapped
                ? "Not \(text)! Look closely at the drawing."
                : "Not \"\(text)\". Keep guessing!"
            context.playHaptic(.fail, for: player)
        }
        guesses.append(Guess(id: guesses.count, player: player, text: text, verdict: verdict, points: points))
        if let info = playerInfo(player) {
            context.showLayout(layout(for: info), to: player)
        }
        if verdict == .correct, everyoneSolved {
            reveal(at: t, sound: nil)
        }
    }

    private func revealHints(at t: TimeInterval) {
        guard let word else { return }
        let letters = GuessMatcher.letterCount(word.word)
        // Always leave at least 3 letters hidden; short words get no hints.
        let allowed = min(settings.hintTimes.count, max(0, letters - 3))
        let due = settings.hintTimes.prefix(allowed).filter { t - drawStartedAt >= $0 * settings.drawTime }.count
        guard revealedLetters.count < due else { return }
        let hidden = (0..<letters).filter { !revealedLetters.contains($0) }
        guard let pick = hidden.randomElement(using: &rng) else { return }
        revealedLetters.insert(pick)
        // Only guessers' hints change; the drawer keeps drawing undisturbed.
        for player in guessers where !solvedBy.contains(player.id) {
            context?.showLayout(layout(for: player), to: player.id)
        }
    }

    // MARK: Kid mode

    /// The answer plus decoys: the drawer's other choices first (same topic and level), then
    /// other words from the pool. Shuffled, so the answer isn't always in the same spot.
    private func makeKidPicks(answer: PreparedWord) -> [String] {
        var seen: Set<String> = [GuessMatcher.normalize(answer.word)]
        var decoys: [String] = []
        let candidates = choices.map(\.word) + wordPool.shuffled(using: &rng).map(\.word)
        for candidate in candidates where decoys.count < max(0, settings.kidPickCount - 1) {
            if seen.insert(GuessMatcher.normalize(candidate)).inserted { decoys.append(candidate) }
        }
        return ([answer.word] + decoys).shuffled(using: &rng)
    }

    /// Whether this player's word buttons are showing yet (their band decides when).
    private func kidPicksDue(for player: Player) -> Bool {
        guard phase == .drawing, kidPicks.count > 1,
              let after = player.band.wordButtonsAfter(base: settings.kidPicksAfter) else { return false }
        return gameTime - drawStartedAt >= after
    }

    private func showKidPicksIfDue(at t: TimeInterval) {
        for player in guessers where player.kid && !solvedBy.contains(player.id) && !kidPicksShownTo.contains(player.id) {
            guard kidPicksDue(for: player) else { continue }
            kidPicksShownTo.insert(player.id)
            context?.showLayout(layout(for: player), to: player.id)
        }
    }

    /// Whether this guess is a tap on one of the kid's word buttons. Buttons send their label
    /// as `.text`, so a tap is an exact match of a label (typing goes in lowercase).
    private func isKidPickTap(_ text: String, from player: PlayerID) -> Bool {
        guard let info = playerInfo(player), info.kid else { return false }
        return kidPicks.contains { $0.capitalized == text }
    }

    private func kidPicksLocked(for player: PlayerID, at t: TimeInterval) -> Bool {
        guard let until = kidPicksLockedUntil[player] else { return false }
        return t < until
    }

    /// Whole seconds left on a kid's button lock (rounded up, so phones never unlock early).
    private func kidPicksLockSeconds(for player: PlayerID) -> Int? {
        guard let until = kidPicksLockedUntil[player], gameTime < until else { return nil }
        return Int((until - gameTime).rounded(.up))
    }

    /// Re-sends the screen when a lock ends, so phones that don't count down get live buttons.
    private func unlockKidPicksIfDue(at t: TimeInterval) {
        for (player, until) in kidPicksLockedUntil where t >= until {
            kidPicksLockedUntil[player] = nil
            if !solvedBy.contains(player), let info = playerInfo(player), info.isConnected {
                context?.showLayout(layout(for: info), to: player)
            }
        }
    }

    /// Word buttons for a kid right now (none before their band's time, and none for grown-ups).
    private func kidPickOptions(for player: Player) -> [ControllerLayout.Option]? {
        guard player.kid, kidPicksDue(for: player) else { return nil }
        let tried = kidPicksTried[player.id] ?? []
        let colors: [PlayerColor] = [.blue, .green, .orange, .purple, .pink, .teal]
        let options = kidPicks.enumerated().compactMap { index, pick -> ControllerLayout.Option? in
            tried.contains(pick) ? nil : .init(id: "pick-\(index)", label: pick.capitalized, color: colors[index % colors.count])
        }
        return options.isEmpty ? nil : options
    }

    /// Kids always see the first letter.
    private func hint(for player: Player) -> String {
        guard let word else { return "" }
        guard player.kid, GuessMatcher.letterCount(word.word) > 0 else { return hint }
        return GuessMatcher.hint(for: word.word, revealed: revealedLetters.union([0]))
    }

    private func reveal(at t: TimeInterval, sound: GameSound?) {
        guard let context else { return }
        phase = .reveal
        phaseEndsAt = t + settings.revealTime
        waitingFor = []
        if let sound { context.play(sound) }
        if let drawer, word != nil {
            context.playHaptic(solvedBy.isEmpty ? .fail : .success, for: drawer)
        }
        broadcastLayouts()
    }

    private func finish() {
        phase = .finished
        drawer = nil
        waitingFor = []
        context?.setScores(scores)
        context?.play(.gameOver)
        broadcastLayouts()
        context?.gameDidFinish()
    }

    // MARK: Scoring

    /// `max` for an instant guess down to `min` at the buzzer, in steps of 10.
    public static func points(elapsed: TimeInterval, limit: TimeInterval, max high: Int, min low: Int) -> Int {
        let fraction = 1 - Swift.min(Swift.max(elapsed / Swift.max(limit, 0.001), 0), 1)
        return Int((((Double(low) + Double(high - low) * fraction)) / 10).rounded()) * 10
    }

    private var everyoneSolved: Bool {
        let waitingOn = guessers.map(\.id)
        return !waitingOn.isEmpty && waitingOn.allSatisfy(solvedBy.contains)
    }

    // MARK: Pausing and dropped players

    /// Pauses while the drawer is offline during their turn, and resumes once they're back.
    private func updateWaiting(now: TimeInterval) {
        guard let context else { return }
        let players = Dictionary(uniqueKeysWithValues: context.players.map { ($0.id, $0) })
        waitingFor = waitingFor.filter { players[$0]?.isConnected == false }
        guard phase == .choosing || phase == .drawing, let drawer else { return }
        if players[drawer] == nil {
            // Gone for good (their held spot ran out): end the turn.
            waitingFor = []
            skip(now: now)
        } else if players[drawer]?.isConnected == false {
            waitingFor.insert(drawer)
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

    private var chooseLayoutID: String { "draw-t\(turnIndex)-choose" }
    private var canvasLayoutID: String { "draw-t\(turnIndex)-canvas" }
    private func guessLayoutID(for player: PlayerID) -> String {
        "draw-t\(turnIndex)-guess-\(attempts[player] ?? 0)"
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
            return waiting("draw-paused", "Paused. Look at the TV.")
        }
        let score = scores[player.id] ?? 0
        let drawerName = drawer.flatMap(playerInfo)?.name ?? "Someone"
        let isDrawer = player.id == drawer

        switch phase {
        case .notStarted, .intro:
            return waiting("draw-intro", "Get ready! When it's your turn, draw the secret word on your phone. Otherwise, type your guesses.")

        case .choosing:
            if isDrawer {
                return ControllerLayout(
                    id: chooseLayoutID,
                    content: .buttons(.init(
                        prompt: "Your turn to draw! Pick a word. Keep it secret!",
                        options: choices.enumerated().map { index, word in
                            .init(id: "word-\(index)", label: word.word.capitalized, color: [PlayerColor.green, .blue, .purple, .orange][index % 4])
                        }
                    )),
                    hapticOnShow: .medium
                )
            }
            return waiting("draw-t\(turnIndex)-wait", "\(drawerName) is picking a word…\nGet ready to guess!")

        case .drawing:
            guard let word else { return waiting("draw-empty", "Look at the TV.") }
            if isDrawer {
                return ControllerLayout(
                    id: canvasLayoutID,
                    content: .drawCanvas(.init(
                        prompt: "Draw: \(word.word.uppercased())",
                        palette: Self.palette,
                        actions: [.init(id: "undo", label: "Undo"), .init(id: "clear", label: "Clear", color: .red)],
                        strokes: strokes
                    ))
                )
            }
            if solvedBy.contains(player.id) {
                let points = turnPoints[player.id] ?? 0
                return waiting("draw-t\(turnIndex)-solved", "You got it! +\(points)\nThe word is \(word.word.uppercased()). Shh!")
            }
            let picks = kidPickOptions(for: player)
            let topicNote = wordTopic.map { "\nTopic: \($0)" } ?? ""
            return ControllerLayout(
                id: guessLayoutID(for: player.id),
                content: .textInput(.init(
                    prompt: (picks == nil ? "What is \(drawerName) drawing?" : "What is \(drawerName) drawing? Tap it or type it.") + topicNote,
                    placeholder: player.kid ? "Spell it how it sounds" : "Type a guess",
                    maxLength: 40,
                    hint: hint(for: player),
                    feedback: feedback[player.id],
                    choices: picks,
                    choicesLockedFor: picks == nil ? nil : kidPicksLockSeconds(for: player.id)
                ))
            )

        case .reveal:
            let answer = word?.word.uppercased() ?? "?"
            let message: String
            if isDrawer {
                let count = solvedBy.count
                message = count == 0
                    ? "Nobody got \(answer) this time."
                    : "\(count) of \(guessers.count) guessed \(answer)! +\(turnPoints[player.id] ?? 0)"
            } else if solvedBy.contains(player.id) {
                message = "You got \(answer)! +\(turnPoints[player.id] ?? 0)"
            } else {
                message = "It was \(answer)."
            }
            return waiting("draw-t\(turnIndex)-reveal", "\(message)\nYou have \(score) points.")

        case .finished:
            let place = standings.first { $0.player.id == player.id }?.place ?? 0
            let message = place == 1
                ? "You won with \(score) points!"
                : "You finished \(Standing.ordinal(max(place, 1))) with \(score) points."
            return waiting("draw-final", message)
        }
    }
}
