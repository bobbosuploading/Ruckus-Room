import Foundation
import Observation

/// Scribble Chain, decided on the TV: everyone starts a chain with a secret word and draws it on
/// their phone. Each drawing passes to the next player, who guesses what it is; that guess
/// passes on to be drawn; and so on, drawing and guessing in turn, every chain at once. At the
/// end the TV plays each chain back step by step to watch the word drift.
///
/// While guessing, the TV shows every current drawing with the guesser's name under it. Points
/// for every guess that gets the drawing right: 100 to the guesser and 100 to the artist.
@MainActor
@Observable
public final class ScribbleChainGame: PausableGame {
    public struct Settings: Sendable, Equatable {
        public var introTime: TimeInterval
        public var drawTime: TimeInterval
        public var guessTime: TimeInterval
        /// Seconds per step when a chain is played back.
        public var revealStepTime: TimeInterval
        /// Most steps in a chain (draw, guess, draw…); fewer with fewer players.
        public var maxSteps: Int
        public var matchPoints: Int
        public var subtitle: String?

        public init(
            introTime: TimeInterval = 8,
            drawTime: TimeInterval = 60,
            guessTime: TimeInterval = 30,
            revealStepTime: TimeInterval = 3.5,
            maxSteps: Int = 6,
            matchPoints: Int = 100,
            subtitle: String? = nil
        ) {
            self.introTime = introTime
            self.drawTime = drawTime
            self.guessTime = guessTime
            self.revealStepTime = revealStepTime
            self.maxSteps = maxSteps
            self.matchPoints = matchPoints
            self.subtitle = subtitle
        }
    }

    public enum Phase: Equatable, Sendable {
        case notStarted, intro, drawing, guessing, reveal, finished
    }

    /// One link in a chain.
    public enum Entry: Sendable, Equatable {
        case drawing(by: PlayerID, strokes: [Stroke])
        /// Nil text: no guess in time.
        case guess(by: PlayerID, text: String?, isMatch: Bool)
    }

    public struct Chain: Sendable, Equatable, Identifiable {
        public var id: Int
        /// Who started it (and drew the first picture).
        public var owner: PlayerID
        public var word: PreparedWord
        public var entries: [Entry] = []

        /// What the next drawer should draw: the last guess, or the word.
        public var textToDraw: String {
            for entry in entries.reversed() {
                if case .guess(_, let text?, _) = entry { return text }
            }
            return word.word
        }
    }

    public static let info = GameInfo(
        id: "scribbleChain",
        name: "Scribble Chain",
        tagline: "Draw, guess, draw, guess… then watch every word drift into nonsense.",
        category: .drawing,
        minPlayers: 4,
        maxPlayers: 12
    )

    /// Steps per chain for `players`: one per player (so nobody sees their own chain twice),
    /// at most `maxSteps`.
    public static func steps(players: Int, maxSteps: Int) -> Int {
        max(1, min(players, maxSteps))
    }

    public let settings: Settings
    public private(set) var phase: Phase = .notStarted
    /// 0-based step: even steps draw, odd steps guess.
    public private(set) var step = 0
    public private(set) var stepCount = 0
    public private(set) var chains: [Chain] = []
    /// Everyone playing, in seat order (fixed at the start).
    public private(set) var seats: [PlayerID] = []
    /// Live drawings this step, by chain.
    public private(set) var drawings: [Int: [Stroke]] = [:]
    /// Players done with this step.
    public private(set) var done: Set<PlayerID> = []
    /// Playback: which chain, and how many of its links are showing (0 is just the word).
    public private(set) var revealChain = 0
    public private(set) var revealShown = 0
    public private(set) var scores: [PlayerID: Int] = [:]
    public private(set) var gameTime: TimeInterval = 0
    public private(set) var phaseEndsAt: TimeInterval = 0
    public private(set) var isManuallyPaused = false
    public var waitingFor: Set<PlayerID> { [] }

    @ObservationIgnored private weak var context: (any GameContext)?
    @ObservationIgnored private var clock = GameClock(startingAt: 0)
    @ObservationIgnored private var words: [PreparedWord]
    @ObservationIgnored private var guesses: [Int: String] = [:]
    @ObservationIgnored private var pointCounts: [Int: Int] = [:]

    public init(settings: Settings = Settings(), words: [PreparedWord], context: any GameContext) {
        self.settings = settings
        self.words = words
        self.context = context
    }

    // MARK: State for the TV

    public var isPaused: Bool { isManuallyPaused }
    public var isFinished: Bool { phase == .finished }
    public var timeLeft: TimeInterval { max(0, phaseEndsAt - gameTime) }
    public var countdownTimeLeft: TimeInterval? { phase == .drawing || phase == .guessing ? timeLeft : nil }
    public var skipLabel: String? {
        switch phase {
        case .drawing: "Stop drawing"
        case .guessing: "Stop guessing"
        case .reveal: "Next chain"
        default: nil
        }
    }
    public var standings: [Standing] { Standing.rank(context?.players ?? [], scores: scores) }

    /// Players to show on the TV (connected, or with points).
    public var players: [Player] {
        (context?.players ?? []).filter { $0.isConnected || scores[$0.id, default: 0] > 0 }
    }

    /// Who handles `chain` at `step`: seats shift by one each step.
    public func handler(of chain: Int, at step: Int) -> PlayerID? {
        seats.isEmpty ? nil : seats[(chain + step) % seats.count]
    }

    /// The chain `player` works on this step.
    public func chain(for player: PlayerID) -> Int? {
        chains.indices.first { handler(of: $0, at: step) == player }
    }

    /// The drawing a chain's guesser is looking at this step.
    public func drawingToGuess(in chain: Int) -> [Stroke] {
        guard chains.indices.contains(chain) else { return [] }
        for entry in chains[chain].entries.reversed() {
            if case .drawing(_, let strokes) = entry { return strokes }
        }
        return []
    }

    // MARK: PartyGame

    public func start(now: TimeInterval) {
        guard phase == .notStarted, let context else { return }
        clock = GameClock(startingAt: now)
        gameTime = 0
        scores = Dictionary(uniqueKeysWithValues: context.players.map { ($0.id, 0) })
        context.setScores(scores)
        seats = context.players.filter(\.isConnected).map(\.id)
        chains = zip(seats, words).enumerated().map { Chain(id: $0.offset, owner: $0.element.0, word: $0.element.1) }
        seats = Array(seats.prefix(chains.count))
        guard !chains.isEmpty else {
            finish()
            return
        }
        stepCount = Self.steps(players: seats.count, maxSteps: settings.maxSteps)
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
        case .intro: beginStep(0, at: t)
        case .drawing, .guessing: endStep(at: t)
        case .reveal: nextReveal(at: t)
        case .notStarted, .finished: break
        }
    }

    public func handle(_ envelope: Envelope, from player: PlayerID, now: TimeInterval) {
        guard case .input(let input) = envelope.message, !isPaused, let context,
              let index = chain(for: player), !done.contains(player) else { return }
        let t = clock.time(at: now)
        switch input.value {
        case .strokes(let batch) where phase == .drawing && input.layoutID == drawLayoutID:
            add(batch, to: index)
        case .button(let id) where phase == .drawing && input.layoutID == drawLayoutID:
            switch id {
            case "undo":
                if let last = drawings[index]?.popLast() { pointCounts[index, default: 0] -= last.points.count }
            case "clear":
                drawings[index] = []
                pointCounts[index] = 0
            case "done":
                markDone(player, at: t)
            default:
                break
            }
        case .text(let text) where phase == .guessing && input.layoutID == guessLayoutID:
            let guess = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            guard !GuessMatcher.normalize(guess).isEmpty else { return }
            guesses[index] = guess
            context.play(.lockIn)
            markDone(player, at: t)
        default:
            break
        }
    }

    private func markDone(_ player: PlayerID, at t: TimeInterval) {
        guard let context else { return }
        done.insert(player)
        context.playHaptic(.success, for: player)
        if let info = context.players.first(where: { $0.id == player }) {
            context.showLayout(layout(for: info), to: player)
        }
        // Everyone still here who has a part this step is done.
        let active = chains.indices.compactMap { handler(of: $0, at: step) }
        let present = context.players.filter(\.isConnected).map(\.id).filter(active.contains)
        if present.allSatisfy(done.contains) { endStep(at: t) }
    }

    private func add(_ batch: [Stroke], to chain: Int) {
        for var stroke in batch {
            let room = DrawingGame.maxPoints - pointCounts[chain, default: 0]
            guard room > 0 else { return }
            if stroke.points.count > room { stroke.points = Array(stroke.points.prefix(room)) }
            stroke.points = stroke.points.map { StrokePoint(x: min(max($0.x, 0), 1), y: min(max($0.y, 0), 1)) }
            stroke.width = min(max(stroke.width, 0.002), 0.1)
            pointCounts[chain, default: 0] += stroke.points.count
            var strokes = drawings[chain] ?? []
            if let last = strokes.lastIndex(where: { $0.id == stroke.id }) {
                strokes[last].points += stroke.points
                strokes[last].isEnd = strokes[last].isEnd || stroke.isEnd
            } else {
                strokes.append(stroke)
            }
            drawings[chain] = strokes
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
        let t = clock.time(at: now)
        switch phase {
        case .drawing, .guessing: endStep(at: t)
        case .reveal:
            // Jump to the end of this chain's playback, then on.
            revealShown = chains.indices.contains(revealChain) ? chains[revealChain].entries.count + 1 : 0
            nextReveal(at: t)
        default: break
        }
    }

    // MARK: Steps

    private func beginStep(_ index: Int, at t: TimeInterval) {
        step = index
        done = []
        drawings = [:]
        guesses = [:]
        pointCounts = [:]
        let drawingStep = index % 2 == 0
        phase = drawingStep ? .drawing : .guessing
        phaseEndsAt = t + (drawingStep ? settings.drawTime : settings.guessTime)
        context?.play(.go)
        broadcastLayouts()
    }

    private func endStep(at t: TimeInterval) {
        guard (phase == .drawing || phase == .guessing), let context else { return }
        for index in chains.indices {
            guard let player = handler(of: index, at: step) else { continue }
            if phase == .drawing {
                chains[index].entries.append(.drawing(by: player, strokes: drawings[index] ?? []))
            } else {
                let text = guesses[index]
                // A right guess is judged against what the artist was asked to draw.
                let target = chains[index].textToDraw
                let isMatch = text.map { GuessMatcher.judge($0, against: target, alternates: target == chains[index].word.word ? chains[index].word.alternates : []) == .correct } ?? false
                if isMatch {
                    scores[player, default: 0] += settings.matchPoints
                    if case .drawing(let artist, _)? = chains[index].entries.last {
                        scores[artist, default: 0] += settings.matchPoints
                    }
                }
                chains[index].entries.append(.guess(by: player, text: text, isMatch: isMatch))
            }
        }
        context.setScores(scores)
        context.play(.timeUp)
        if step + 1 < stepCount {
            beginStep(step + 1, at: t)
        } else {
            phase = .reveal
            revealChain = 0
            revealShown = 0
            phaseEndsAt = t + settings.revealStepTime
            broadcastLayouts()
        }
    }

    private func nextReveal(at t: TimeInterval) {
        guard chains.indices.contains(revealChain) else {
            finish()
            return
        }
        if revealShown < chains[revealChain].entries.count {
            revealShown += 1
            context?.play(.lockIn)
            // A pause on the last link before the next chain.
            let last = revealShown == chains[revealChain].entries.count
            phaseEndsAt = t + settings.revealStepTime * (last ? 1.6 : 1)
            if last, finalGuessMatches(chains[revealChain]) { context?.play(.correct) }
        } else if revealChain + 1 < chains.count {
            revealChain += 1
            revealShown = 0
            phaseEndsAt = t + settings.revealStepTime
            broadcastLayouts()
        } else {
            finish()
        }
    }

    /// The chain ends on a guess that matches the starting word.
    public func finalGuessMatches(_ chain: Chain) -> Bool {
        guard case .guess(_, let text?, _)? = chain.entries.last else { return false }
        return GuessMatcher.judge(text, against: chain.word.word, alternates: chain.word.alternates) == .correct
    }

    private func finish() {
        phase = .finished
        context?.setScores(scores)
        context?.play(.gameOver)
        broadcastLayouts()
        context?.gameDidFinish()
    }

    // MARK: Layouts

    private var drawLayoutID: String { "scribble-s\(step)-draw" }
    private var guessLayoutID: String { "scribble-s\(step)-guess" }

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
            return waiting("scribble-paused", "Paused. Look at the TV.")
        }
        let score = scores[player.id] ?? 0
        switch phase {
        case .notStarted, .intro:
            return waiting("scribble-intro", "Scribble Chain!\nDraw what you're given, guess what you're shown. No letters or numbers in drawings!")
        case .drawing:
            guard let index = chain(for: player.id) else { return waiting("scribble-s\(step)-watch", "You'll join the next game. Enjoy the show!") }
            if done.contains(player.id) { return waiting("scribble-s\(step)-done", "Nice! Waiting for the other artists…") }
            return ControllerLayout(
                id: drawLayoutID,
                content: .drawCanvas(.init(
                    prompt: "Draw: \(chains[index].textToDraw.uppercased())",
                    palette: DrawingGame.palette,
                    actions: [
                        .init(id: "undo", label: "Undo"),
                        .init(id: "clear", label: "Clear", color: .red),
                        .init(id: "done", label: "Done!", color: .green),
                    ],
                    strokes: drawings[index]
                ))
            )
        case .guessing:
            guard chain(for: player.id) != nil else { return waiting("scribble-s\(step)-watch", "You'll join the next game. Enjoy the show!") }
            if done.contains(player.id) { return waiting("scribble-s\(step)-done", "Got it! Waiting for the other guessers…") }
            return ControllerLayout(
                id: guessLayoutID,
                content: .textInput(.init(
                    prompt: "Find the drawing with YOUR name under it on the TV.\nWhat is it?",
                    placeholder: "Your guess",
                    maxLength: 40
                )),
                hapticOnShow: .light
            )
        case .reveal:
            return waiting("scribble-reveal-\(revealChain)", "Watch the chains on the TV!\nYou have \(score) points.")
        case .finished:
            let place = standings.first { $0.player.id == player.id }?.place ?? 0
            let message = place == 1
                ? "You won with \(score) points!"
                : "You finished \(Standing.ordinal(max(place, 1))) with \(score) points."
            return waiting("scribble-final", message)
        }
    }
}
