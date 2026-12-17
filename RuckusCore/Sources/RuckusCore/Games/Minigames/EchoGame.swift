import Foundation
import Observation

/// Echo, decided on the TV: the TV flashes a sequence of colored pads, then everyone repeats
/// it on their phone at the same time. The sequence grows by one each round. A mistake (or
/// running out of time) costs a life; with no lives left you're out. Rounds you finish score
/// 100 points per color. No reading needed, so it suits young kids. Kids get extra lives,
/// more the younger they are (`Player.band`).
@MainActor
@Observable
public final class EchoGame: PausableGame {
    public struct Settings: Sendable, Equatable {
        public var introTime: TimeInterval
        /// Length of the first sequence.
        public var startLength: Int
        public var maxRounds: Int
        /// How long each color is shown (lit for most of it).
        public var stepTime: TimeInterval
        /// Time to repeat: `baseInputTime` plus `inputTimePerStep` per color.
        public var baseInputTime: TimeInterval
        public var inputTimePerStep: TimeInterval
        public var roundEndTime: TimeInterval
        public var lives: Int
        public var kidLives: Int

        public init(
            introTime: TimeInterval = 5,
            startLength: Int = 3,
            maxRounds: Int = 12,
            stepTime: TimeInterval = 0.8,
            baseInputTime: TimeInterval = 4,
            inputTimePerStep: TimeInterval = 1.2,
            roundEndTime: TimeInterval = 3,
            lives: Int = 1,
            kidLives: Int = 3
        ) {
            self.introTime = introTime
            self.startLength = startLength
            self.maxRounds = maxRounds
            self.stepTime = stepTime
            self.baseInputTime = baseInputTime
            self.inputTimePerStep = inputTimePerStep
            self.roundEndTime = roundEndTime
            self.lives = lives
            self.kidLives = kidLives
        }
    }

    public enum Phase: Equatable, Sendable {
        case notStarted, intro, showing, repeating, roundEnd, finished
    }

    /// How a player did this round.
    public enum Progress: Equatable, Sendable {
        case working(Int), done, missed
    }

    /// The four pads, in order. Their player colors also pick the TV's tone for each. The TV
    /// and the phones both lay them out two to a row in this order (red blue / green yellow).
    public static let pads: [PlayerColor] = [.red, .blue, .green, .yellow]
    public static let padNames = ["Red", "Blue", "Green", "Yellow"]

    public static let info = GameInfo(
        id: "echo",
        name: "Echo",
        tagline: "Watch the colors flash, then tap them back in order. It gets longer every round!",
        category: .minigames,
        minPlayers: 1,
        maxPlayers: 12,
        isKidFriendly: true
    )

    public let settings: Settings
    public private(set) var phase: Phase = .notStarted
    public private(set) var round = 0
    /// Pad indexes this round.
    public private(set) var sequence: [Int] = []
    public private(set) var scores: [PlayerID: Int] = [:]
    public private(set) var lives: [PlayerID: Int] = [:]
    public private(set) var progress: [PlayerID: Progress] = [:]
    public private(set) var gameTime: TimeInterval = 0
    public private(set) var phaseEndsAt: TimeInterval = 0
    public private(set) var isManuallyPaused = false
    public var waitingFor: Set<PlayerID> { [] }

    @ObservationIgnored private weak var context: (any GameContext)?
    @ObservationIgnored private var clock = GameClock(startingAt: 0)
    @ObservationIgnored private var rng: SeededGenerator
    @ObservationIgnored private var showStartedAt: TimeInterval = 0
    @ObservationIgnored private var lastFlash = -1
    /// Players in this game: everyone connected at the start, plus anyone who joins or comes
    /// back (a phone that was locked when the game began) before a later round. Observed, so
    /// the TV's list updates when someone is let in.
    private var entrants: [PlayerID] = []

    public init(settings: Settings = Settings(), context: any GameContext, rng: SeededGenerator = SeededGenerator()) {
        self.settings = settings
        self.context = context
        self.rng = rng
    }

    // MARK: State for the TV

    public var isPaused: Bool { isManuallyPaused }
    public var isFinished: Bool { phase == .finished }
    public var timeLeft: TimeInterval { max(0, phaseEndsAt - gameTime) }
    public var countdownTimeLeft: TimeInterval? { phase == .repeating ? timeLeft : nil }
    public var skipLabel: String? { nil }
    public var standings: [Standing] { Standing.rank(context?.players ?? [], scores: scores) }

    /// The pad lit on the TV right now (while showing the sequence), if any.
    public var litPad: Int? {
        guard phase == .showing else { return nil }
        let elapsed = gameTime - showStartedAt
        guard elapsed >= 0 else { return nil }
        let step = Int(elapsed / settings.stepTime)
        guard sequence.indices.contains(step), elapsed - Double(step) * settings.stepTime < settings.stepTime * 0.7 else { return nil }
        return sequence[step]
    }

    /// Everyone in this game, in join order.
    public var players: [Player] {
        (context?.players ?? []).filter { entrants.contains($0.id) }
    }

    public func isOut(_ player: PlayerID) -> Bool { (lives[player] ?? 0) <= 0 }

    // MARK: PartyGame

    public func start(now: TimeInterval) {
        guard phase == .notStarted, let context else { return }
        clock = GameClock(startingAt: now)
        gameTime = 0
        entrants = context.players.filter(\.isConnected).map(\.id)
        scores = Dictionary(uniqueKeysWithValues: context.players.map { ($0.id, 0) })
        for player in context.players where entrants.contains(player.id) {
            lives[player.id] = startingLives(for: player)
        }
        context.setScores(scores)
        sequence = (0..<max(1, settings.startLength - 1)).map { _ in Int.random(in: 0..<Self.pads.count, using: &rng) }
        phase = .intro
        phaseEndsAt = settings.introTime
        broadcastLayouts()
    }

    public func tick(now: TimeInterval) {
        guard phase != .notStarted, phase != .finished else { return }
        gameTime = clock.time(at: now)
        guard !isPaused else { return }
        let t = gameTime
        if phase == .showing, let pad = litPad {
            let step = Int((t - showStartedAt) / settings.stepTime)
            if step != lastFlash {
                lastFlash = step
                context?.play(.buzz(Self.pads[pad]))
            }
        }
        guard t >= phaseEndsAt else { return }
        switch phase {
        case .intro:
            beginRound(at: t)
        case .showing:
            phase = .repeating
            phaseEndsAt = t + settings.baseInputTime + settings.inputTimePerStep * Double(sequence.count)
            broadcastLayouts()
        case .repeating:
            endRound(at: t)
        case .roundEnd:
            if alive.isEmpty || round >= settings.maxRounds { finish() } else { beginRound(at: t) }
        case .notStarted, .finished:
            break
        }
    }

    public func handle(_ envelope: Envelope, from player: PlayerID, now: TimeInterval) {
        guard case .input(let input) = envelope.message, case .button(let id) = input.value, let context else { return }
        guard phase == .repeating, !isPaused, input.layoutID == repeatLayoutID,
              id.hasPrefix("pad-"), let pad = Int(id.dropFirst("pad-".count)), Self.pads.indices.contains(pad),
              case .working(let step) = progress[player] else { return }
        if sequence[step] == pad {
            if step + 1 == sequence.count {
                progress[player] = .done
                context.playHaptic(.success, for: player)
                showLayout(to: player)
                if nobodyStillWorking { endRound(at: clock.time(at: now)) }
            } else {
                progress[player] = .working(step + 1)
                context.playHaptic(.light, for: player)
            }
        } else {
            miss(player)
            showLayout(to: player)
            if nobodyStillWorking { endRound(at: clock.time(at: now)) }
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
    public func skip(now: TimeInterval) {}

    // MARK: Rounds

    /// Players still in, who are connected.
    private var alive: [PlayerID] {
        let connected = Set((context?.players ?? []).filter(\.isConnected).map(\.id))
        return entrants.filter { !isOut($0) && connected.contains($0) }
    }

    /// Everyone still in has finished or slipped up this round.
    private var nobodyStillWorking: Bool {
        !progress.values.contains { if case .working = $0 { true } else { false } }
    }

    /// Lets in connected players who missed the start, with full lives. Without this, a phone
    /// that was asleep when the game began stayed "out" all game, which looked like being out
    /// from the last match carried over.
    private func admitNewcomers() {
        guard let context else { return }
        for player in context.players where player.isConnected && !entrants.contains(player.id) {
            entrants.append(player.id)
            lives[player.id] = startingLives(for: player)
            scores[player.id] = scores[player.id] ?? 0
        }
    }

    /// Grown-ups get `lives`, 7–9 year-olds `kidLives`, 4–6 one more, 10–12 one fewer.
    public func startingLives(for player: Player) -> Int { startingLives(for: player.band) }

    public func startingLives(for band: AgeBand) -> Int {
        switch band {
        case .grownUp: settings.lives
        case .tenToTwelve: max(settings.lives, settings.kidLives - 1)
        case .sevenToNine: settings.kidLives
        case .fourToSix: settings.kidLives + 1
        }
    }

    // MARK: Explaining lives

    /// Age bands in this game, oldest first.
    private var bandsPlaying: [AgeBand] {
        let present = Set(players.map(\.band))
        return AgeBand.allCases.filter(present.contains)
    }

    /// True when not everyone starts with the same number of lives (kids get extra).
    public var hasMixedLives: Bool {
        Set(bandsPlaying.map { startingLives(for: $0) }).count > 1
    }

    private static func livesWord(_ count: Int) -> String {
        count == 1 ? "1 life" : "\(count) lives"
    }

    /// One line for the TV's intro that says who starts with how many lives, so a grown-up
    /// with 1 heart next to a kid with 4 knows why. Only names the age groups playing.
    public var livesRule: String {
        let bands = bandsPlaying
        guard hasMixedLives else {
            let count = startingLives(for: bands.first ?? .grownUp)
            return count == 1
                ? "❤️ Everyone gets 1 life. One slip and you're out!"
                : "❤️ Everyone starts with \(count) lives."
        }
        let kidParts = bands.filter(\.isKid).map { "\(startingLives(for: $0)) for ages \($0.shortName)" }
        let kids = kidParts.count < 2 ? kidParts.joined() : kidParts.dropLast().joined(separator: ", ") + " and " + kidParts[kidParts.count - 1]
        if bands.contains(.grownUp) {
            return "❤️ Grown-ups get \(Self.livesWord(settings.lives)). Kids get extra: \(kids)."
        }
        return "❤️ Younger kids get extra lives: \(kids)."
    }

    /// The same idea on one player's phone during the intro.
    private func phoneLivesNote(for player: Player) -> String {
        let count = startingLives(for: player)
        let mine = "You start with \(Self.livesWord(count)) ❤️"
        guard hasMixedLives else { return mine + "." }
        if player.kid, count > settings.lives {
            return mine + ". Bonus lives for ages \(player.band.shortName)!"
        }
        return mine + ". Younger players get extra."
    }

    private func beginRound(at t: TimeInterval) {
        admitNewcomers()
        round += 1
        sequence.append(Int.random(in: 0..<Self.pads.count, using: &rng))
        progress = Dictionary(uniqueKeysWithValues: alive.map { ($0, Progress.working(0)) })
        phase = .showing
        showStartedAt = t + 0.6 // a short beat before the first flash
        lastFlash = -1
        phaseEndsAt = showStartedAt + settings.stepTime * Double(sequence.count) + 0.3
        broadcastLayouts()
    }

    private func miss(_ player: PlayerID) {
        progress[player] = .missed
        lives[player, default: 0] -= 1
        if isOut(player) {
            // Last life gone: a big falling buzz on their phone and a "wah-wah" on the TV.
            context?.playHapticPattern(.knockedOut, for: player)
            context?.play(.eliminated)
        } else {
            context?.playHaptic(.fail, for: player)
            context?.play(.wrong)
        }
    }

    private func endRound(at t: TimeInterval) {
        guard phase == .repeating, let context else { return }
        for (player, state) in progress {
            switch state {
            case .done: scores[player, default: 0] += 100 * sequence.count
            case .working: miss(player) // ran out of time
            case .missed: break
            }
        }
        context.setScores(scores)
        context.play(progress.values.contains(.done) ? .correct : .timeUp)
        phase = .roundEnd
        phaseEndsAt = t + settings.roundEndTime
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

    private var repeatLayoutID: String { "echo-r\(round)" }

    private func broadcastLayouts() {
        guard let context else { return }
        for player in context.players where player.isConnected {
            context.showLayout(layout(for: player), to: player.id)
        }
    }

    private func showLayout(to id: PlayerID) {
        guard let player = context?.players.first(where: { $0.id == id }) else { return }
        context?.showLayout(layout(for: player), to: id)
    }

    private func waiting(_ id: String, _ message: String) -> ControllerLayout {
        ControllerLayout(id: id, content: .waiting(.init(message: message)))
    }

    private func livesText(_ id: PlayerID) -> String {
        let left = lives[id] ?? 0
        return left == 1 ? "1 life left" : "\(left) lives left"
    }

    public func layout(for player: Player) -> ControllerLayout {
        if isPaused, phase != .finished {
            return waiting("echo-paused", "Paused. Look at the TV.")
        }
        let score = scores[player.id] ?? 0
        let playing = entrants.contains(player.id)
        switch phase {
        case .notStarted, .intro:
            guard playing else {
                return waiting("echo-intro", "Watch the colors on the TV, then tap them back in the same order!")
            }
            return waiting("echo-intro", "Watch the colors on the TV, then tap them back in the same order!\n\n\(phoneLivesNote(for: player))")
        case .showing:
            guard playing else { return waiting("echo-r\(round)-watch-new", "Watch the TV!\nYou'll join in next round.") }
            guard !isOut(player.id) else { return waiting("echo-r\(round)-watch-out", "Watch the TV!") }
            return waiting("echo-r\(round)-watch", "Watch the TV!\n\(sequence.count) colors")
        case .repeating:
            guard playing else {
                return waiting("echo-r\(round)-new", "You'll join in next round. Watch the TV!")
            }
            guard !isOut(player.id) || progress[player.id] == .missed else {
                return waiting("echo-r\(round)-out", "You're out. Cheer the others on!")
            }
            switch progress[player.id] {
            case .done:
                return waiting("echo-r\(round)-done", "You got it! 🎉")
            case .missed:
                return waiting("echo-r\(round)-miss", isOut(player.id) ? "Oops! You're out." : "Oops! \(livesText(player.id)).")
            case .working, nil:
                return ControllerLayout(
                    id: repeatLayoutID,
                    content: .buttons(.init(
                        prompt: "Tap the \(sequence.count) colors in order",
                        options: Self.pads.enumerated().map { index, color in
                            .init(id: "pad-\(index)", label: Self.padNames[index], color: color)
                        },
                        columns: 2,
                        style: .pads
                    )),
                    hapticOnShow: .medium
                )
            }
        case .roundEnd:
            guard playing else { return waiting("echo-r\(round)-end-new", "You'll join in next round!") }
            if isOut(player.id) { return waiting("echo-r\(round)-end-out", "You're out with \(score) points.") }
            let note = progress[player.id] == .done ? "Nice!" : livesText(player.id)
            return waiting("echo-r\(round)-end", "\(note)\nYou have \(score) points.")
        case .finished:
            let place = standings.first { $0.player.id == player.id }?.place ?? 0
            let message = place == 1
                ? "You won with \(score) points!"
                : "You finished \(Standing.ordinal(max(place, 1))) with \(score) points."
            return waiting("echo-final", message)
        }
    }
}
