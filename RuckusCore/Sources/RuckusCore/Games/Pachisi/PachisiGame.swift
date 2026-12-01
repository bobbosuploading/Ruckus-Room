import Foundation
import Observation

/// Pachisi, the traditional cross-and-circle race game, decided entirely on the TV. Up to four
/// sides race their pieces around the board and into the home in the middle. On your turn you
/// tap Roll! on your phone; if more than one piece can move, you tap which. Land on someone
/// else's piece (off the star and start squares) and it gets knocked back to its yard. A 6
/// rolls again. Land on a "?" square for a surprise: roll again, zoom ahead 3, or swap places
/// with someone ahead of you. First side with every piece home wins.
///
/// Built for mixed ages: no reading needed beyond numbers, no exact roll needed to get home,
/// and the TV moves for you when there's only one choice. More than four players (or the
/// teams setting) makes teams that share a side and take turns rolling for it.
///
/// Driven by `tick(now:)` with the host's monotonic time; deadlines are in game time
/// (`GameClock`), so pausing freezes them. The dice are the host's seeded generator.
@MainActor
@Observable
public final class PachisiGame: PausableGame {
    public struct Settings: Sendable, Equatable {
        /// Pieces each side races home: 1–4. Two makes a game of about 15 minutes.
        public var piecesPerSide: Int
        /// Rolls that bring a piece out of its yard.
        public var enterRolls: Set<Int>
        /// Number of teams; nil means everyone plays alone up to four players, then four teams.
        public var teamCount: Int?
        public var introTime: TimeInterval
        /// Time to tap Roll! before the TV rolls for you.
        public var rollTime: TimeInterval
        /// Time to pick a piece before the TV picks one.
        public var chooseTime: TimeInterval
        /// How long the die shows before a piece the TV moves starts moving.
        public var showRollTime: TimeInterval
        /// When nothing can move: how long the TV says so.
        public var noMoveTime: TimeInterval
        /// One hop of a moving piece.
        public var stepTime: TimeInterval
        /// Pause after a piece lands, so a bump or a piece getting home sinks in.
        public var landTime: TimeInterval
        /// How long the TV waits before rolling for a side nobody's holding a phone for.
        public var autoRollTime: TimeInterval
        /// "?" squares on the board.
        public var surprises: Bool
        /// How long a knockout holds the screen before play goes on.
        public var knockoutTime: TimeInterval
        /// How long the TV shows which surprise came up before it happens.
        public var surpriseTime: TimeInterval
        /// Longest the roller can hold (or shake) the dice before they roll by themselves.
        public var maxShakeTime: TimeInterval
        /// Shown on the intro screen, e.g. "2 pieces each".
        public var subtitle: String?

        public init(
            piecesPerSide: Int = 2,
            enterRolls: Set<Int> = [1, 6],
            teamCount: Int? = nil,
            introTime: TimeInterval = 8,
            rollTime: TimeInterval = 40,
            chooseTime: TimeInterval = 25,
            showRollTime: TimeInterval = 1.2,
            noMoveTime: TimeInterval = 2,
            stepTime: TimeInterval = 0.22,
            landTime: TimeInterval = 1,
            autoRollTime: TimeInterval = 1.5,
            surprises: Bool = true,
            knockoutTime: TimeInterval = 2.4,
            surpriseTime: TimeInterval = 2.4,
            maxShakeTime: TimeInterval = 6,
            subtitle: String? = nil
        ) {
            self.piecesPerSide = piecesPerSide
            self.enterRolls = enterRolls
            self.teamCount = teamCount
            self.introTime = introTime
            self.rollTime = rollTime
            self.chooseTime = chooseTime
            self.showRollTime = showRollTime
            self.noMoveTime = noMoveTime
            self.stepTime = stepTime
            self.landTime = landTime
            self.autoRollTime = autoRollTime
            self.surprises = surprises
            self.knockoutTime = knockoutTime
            self.surpriseTime = surpriseTime
            self.maxShakeTime = maxShakeTime
            self.subtitle = subtitle
        }
    }

    public enum Phase: Equatable, Sendable {
        case notStarted, intro
        /// Waiting for the roller to tap Roll!
        case rolling
        /// The die is showing; then the only move is made, or the turn passes if there's none.
        case rolled
        /// The roller is picking which piece moves.
        case choosing
        /// A piece is hopping along the board.
        case moving
        /// A piece landed on a "?" square; the TV shows which surprise came up.
        case surprise
        /// A piece just landed.
        case landed
        case finished
    }

    /// A side of the board: one player, or a team taking turns.
    public struct Side: Identifiable, Equatable, Sendable {
        /// Index in `sides`.
        public var id: Int
        /// Which arm of the board (0 left, 1 top, 2 right, 3 bottom).
        public var boardSide: Int
        public var members: [PlayerID]
        public var color: PlayerColor
        public var name: String
        /// Each piece's progress (see `PachisiBoard`), nil in the yard.
        public var pieces: [Int?]

        public var homeCount: Int { pieces.filter { ($0 ?? -1) >= PachisiBoard.home }.count }
        public var isDone: Bool { homeCount == pieces.count }
        public var isTeam: Bool { members.count > 1 }
    }

    /// One way to use a roll.
    public struct Move: Equatable, Sendable {
        public struct Bump: Equatable, Sendable {
            public var side: Int
            public var piece: Int
        }

        public var piece: Int
        public var from: Int?
        public var to: Int
        /// Pieces sent back to their yards.
        public var bumps: [Bump]

        public var enters: Bool { from == nil }
        public var reachesHome: Bool { to >= PachisiBoard.home }
    }

    /// What a "?" square does.
    public enum Surprise: String, Equatable, Sendable, CaseIterable {
        case rollAgain
        /// Hop 3 more squares (and bump whoever's there).
        case zoomAhead
        /// Trade places with someone else's piece further along.
        case swap

        public var title: String {
            switch self {
            case .rollAgain: "Roll again!"
            case .zoomAhead: "Zoom ahead 3!"
            case .swap: "Swap places!"
            }
        }
    }

    /// What just happened, for the TV's message line.
    public enum Event: Equatable, Sendable {
        case rolled(side: Int, value: Int)
        case noMove(side: Int, value: Int)
        case bumped(by: Int, sides: [Int])
        case reachedHome(side: Int)
        case rollAgain(side: Int)
        case surprise(side: Int, Surprise)
        case swapped(side: Int, with: Int)
    }

    /// How far a "?" square's zoom goes.
    public static let zoomSquares = 3

    public static let info = GameInfo(
        id: "pachisi",
        name: "Pachisi",
        tagline: "Roll on your phone and race your pieces home. Bump others back to the start!",
        category: .classics,
        minPlayers: 2,
        maxPlayers: 12,
        isKidFriendly: true
    )

    public let settings: Settings

    public private(set) var phase: Phase = .notStarted
    public private(set) var sides: [Side] = []
    public private(set) var scores: [PlayerID: Int] = [:]
    public private(set) var gameTime: TimeInterval = 0
    public private(set) var phaseEndsAt: TimeInterval = 0
    /// Index in `sides` of the side whose turn it is.
    public private(set) var turnSide = 0
    /// Who rolls this turn (nil while the TV rolls for a side with nobody here).
    public private(set) var roller: PlayerID?
    /// The die (nil before the first roll of a turn).
    public private(set) var die: Int?
    /// Counts every roll, so the TV can tumble the die even when the number repeats.
    public private(set) var rollCount = 0
    /// Moves the roller can pick from (one per distinct result).
    public private(set) var choices: [Move] = []
    /// The piece hopping along right now: side and piece index.
    public private(set) var movingPiece: (side: Int, piece: Int)?
    public private(set) var lastEvent: Event?
    public private(set) var winner: Int?
    /// Loop squares with a surprise ("?"), empty when surprises are off.
    public private(set) var surpriseSquares: Set<Int> = []
    /// The surprise showing right now.
    public private(set) var surprise: Surprise?
    /// The roller is holding Roll! (or shaking their phone): the TV's die tumbles and rattles
    /// until they let go.
    public private(set) var isShakingDice = false
    /// Counts knockouts, so the TV can shake and flash each one.
    public private(set) var knockoutCount = 0
    /// Times each piece was knocked out, per side (the TV spins a piece as it flies home).
    public private(set) var timesKnockedOut: [[Int]] = []
    /// The roller dropped with no teammate to take over; the game pauses until they're back or skipped.
    public private(set) var waitingFor: Set<PlayerID> = []
    public private(set) var isManuallyPaused = false
    /// Players skipped while offline: the TV rolls for them until they're back.
    public private(set) var sittingOut: Set<PlayerID> = []

    @ObservationIgnored private weak var context: (any GameContext)?
    @ObservationIgnored private var clock = GameClock(startingAt: 0)
    @ObservationIgnored private var rng: SeededGenerator
    /// Bumps a turn counter for layout ids, so a stale tap can't roll twice.
    @ObservationIgnored private var turnNumber = 0
    @ObservationIgnored private var sixesInARow = 0
    /// Where each side's rotation of rollers is.
    @ObservationIgnored private var nextMember: [Int] = []
    @ObservationIgnored private var pendingMove: Move?
    @ObservationIgnored private var moveTarget = 0
    /// The TV is rolling for this turn's side.
    @ObservationIgnored private var isAutoTurn = false
    /// A surprise gave this turn an extra roll.
    @ObservationIgnored private var bonusRoll = false
    /// The move in progress came from a surprise (it can't trigger another).
    @ObservationIgnored private var moveIsSurprise = false
    @ObservationIgnored private var surpriseSoundPlayed = false
    @ObservationIgnored private var shakeStartedAt: TimeInterval = 0
    @ObservationIgnored private var nextRattleAt: TimeInterval = 0
    /// How often the rattle repeats while the dice are being shaken.
    static let rattleInterval: TimeInterval = 0.3
    /// Tests pick the surprise.
    @ObservationIgnored var riggedSurprise: Surprise?
    /// Tests load the dice: given the side rolling, returns the roll.
    @ObservationIgnored var riggedRoll: ((Int) -> Int)?

    public init(settings: Settings = Settings(), context: any GameContext, rng: SeededGenerator = SeededGenerator()) {
        self.settings = settings
        self.context = context
        self.rng = rng
    }

    // MARK: Teams

    /// Splits players into sides, dealing them out in join order like cards.
    public static func makeTeams(_ players: [Player], teamCount: Int?) -> [[Player]] {
        guard !players.isEmpty else { return [] }
        let count = max(1, min(4, min(players.count, teamCount ?? (players.count <= 4 ? players.count : 4))))
        var teams = Array(repeating: [Player](), count: count)
        for (index, player) in players.enumerated() {
            teams[index % count].append(player)
        }
        return teams
    }

    static func teamName(_ names: [String]) -> String {
        switch names.count {
        case 0: return "Nobody"
        case 1: return names[0]
        case 2: return "\(names[0]) & \(names[1])"
        default: return names.dropLast().joined(separator: ", ") + " & " + names.last!
        }
    }

    // MARK: State for the TV

    public var isPaused: Bool { isManuallyPaused || !waitingFor.isEmpty }
    public var isFinished: Bool { phase == .finished }

    public var standings: [Standing] {
        Standing.rank(context?.players ?? [], scores: scores)
    }

    public var timeLeft: TimeInterval { max(0, phaseEndsAt - gameTime) }

    /// No ticking clock: nobody should feel rushed in a dice game.
    public var countdownTimeLeft: TimeInterval? { nil }

    public var skipLabel: String? {
        switch phase {
        case .rolling, .choosing: "Skip turn"
        default: nil
        }
    }

    /// "Mia & Dad win!" when a team wins (the shared results screen would call it a tie).
    public var resultsTitle: String? {
        guard let winner, sides.indices.contains(winner), sides[winner].isTeam else { return nil }
        return "\(sides[winner].name) win!"
    }

    /// The surprise card is up (after any knockout on the same square has had its moment).
    public var surpriseRevealed: Bool {
        phase == .surprise && timeLeft <= settings.surpriseTime + 0.01
    }

    public var currentSide: Side? { sides.indices.contains(turnSide) ? sides[turnSide] : nil }

    /// Pieces the roller can pick right now, to highlight on the board.
    public var movablePieces: Set<Int> { phase == .choosing ? Set(choices.map(\.piece)) : [] }

    /// The side a player is on.
    public func side(of player: PlayerID) -> Side? {
        sides.first { $0.members.contains(player) }
    }

    // MARK: PartyGame

    public func start(now: TimeInterval) {
        guard phase == .notStarted, let context else { return }
        clock = GameClock(startingAt: now)
        gameTime = 0
        let teams = Self.makeTeams(context.players.filter(\.isConnected), teamCount: settings.teamCount)
        let boardSides = PachisiBoard.sides(forTeams: teams.count)
        let pieces = max(1, min(4, settings.piecesPerSide))
        sides = teams.enumerated().map { index, members in
            Side(
                id: index,
                boardSide: boardSides[index],
                members: members.map(\.id),
                color: members[0].color,
                name: Self.teamName(members.map(\.name)),
                pieces: Array(repeating: nil, count: pieces)
            )
        }
        nextMember = Array(repeating: 0, count: sides.count)
        timesKnockedOut = sides.map { Array(repeating: 0, count: $0.pieces.count) }
        surpriseSquares = settings.surprises ? PachisiBoard.surpriseIndices : []
        scores = Dictionary(uniqueKeysWithValues: context.players.map { ($0.id, 0) })
        context.setScores(scores)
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
        // Shaking the dice: rattle (and buzz the roller's phone) until they let go.
        if phase == .rolling, isShakingDice {
            if t - shakeStartedAt >= settings.maxShakeTime { return roll(at: t) }
            if t >= nextRattleAt { rattle(at: t) }
        }
        // After a knockout on a "?" square, the surprise sound waits for the surprise card.
        if phase == .surprise, !surpriseSoundPlayed, phaseEndsAt - t <= settings.surpriseTime + 0.01 {
            surpriseSoundPlayed = true
            context?.play(.surprise)
        }
        guard t >= phaseEndsAt else { return }

        switch phase {
        case .intro:
            beginTurn(side: 0, again: false, at: t)
        case .rolling:
            roll(at: t)
        case .rolled:
            if let move = pendingMove {
                startMove(move, at: t)
            } else {
                endTurn(at: t)
            }
        case .choosing:
            if let move = Self.bestMove(choices) { startMove(move, at: t) }
        case .moving:
            hop(at: t)
        case .surprise:
            applySurprise(at: t)
        case .landed:
            endTurn(at: t)
        case .notStarted, .finished:
            break
        }
    }

    public func handle(_ envelope: Envelope, from player: PlayerID, now: TimeInterval) {
        guard case .input(let input) = envelope.message, !isPaused, player == roller else { return }
        let t = clock.time(at: now)
        switch input.value {
        case .button(id: "shake") where phase == .rolling && input.layoutID == rollLayoutID:
            // Finger down on Roll! (or the phone started shaking): shake until they let go.
            guard !isShakingDice else { return }
            isShakingDice = true
            shakeStartedAt = t
            rattle(at: t)
        case .tap where phase == .rolling && input.layoutID == rollLayoutID:
            roll(at: t)
        case .button(let id) where phase == .choosing && input.layoutID == chooseLayoutID:
            guard id.hasPrefix("piece-"), let piece = Int(id.dropFirst("piece-".count)),
                  let move = choices.first(where: { $0.piece == piece }) else { return }
            startMove(move, at: t)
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

    /// Skipped players sit out: the TV rolls for them until they reconnect.
    public func skipWaiting(now: TimeInterval) {
        guard !waitingFor.isEmpty else { return }
        sittingOut.formUnion(waitingFor)
        waitingFor = []
        let t = clock.time(at: now)
        if phase == .rolling || phase == .choosing {
            // Restart this turn with the TV rolling.
            beginTurn(side: turnSide, again: true, at: t)
        }
        applyPause(now: now)
    }

    /// Passes the turn to the next side.
    public func skip(now: TimeInterval) {
        guard phase == .rolling || phase == .choosing else { return }
        waitingFor = []
        sixesInARow = 0
        beginTurn(side: (turnSide + 1) % max(1, sides.count), again: false, at: clock.time(at: now))
        applyPause(now: now)
    }

    // MARK: Turns

    private func beginTurn(side index: Int, again: Bool, at t: TimeInterval) {
        guard sides.indices.contains(index) else { return finish() }
        turnSide = index
        turnNumber += 1
        die = nil
        choices = []
        pendingMove = nil
        movingPiece = nil
        surprise = nil
        isShakingDice = false
        bonusRoll = false
        moveIsSurprise = false
        if !again { lastEvent = nil }
        if !again || roller == nil || !isHere(roller!) {
            roller = pickRoller(for: index)
        }
        isAutoTurn = roller == nil
        phase = .rolling
        phaseEndsAt = t + (isAutoTurn ? settings.autoRollTime : settings.rollTime)
        if let roller { context?.playHaptic(.medium, for: roller) }
        broadcastLayouts()
    }

    /// The next teammate in the side's rotation who's here; nil if nobody is.
    private func pickRoller(for index: Int) -> PlayerID? {
        let members = sides[index].members
        guard !members.isEmpty else { return nil }
        for offset in 0..<members.count {
            let slot = (nextMember[index] + offset) % members.count
            if isHere(members[slot]) {
                nextMember[index] = slot + 1
                return members[slot]
            }
        }
        return nil
    }

    private func isHere(_ id: PlayerID) -> Bool {
        context?.players.first { $0.id == id }?.isConnected == true && !sittingOut.contains(id)
    }

    private func roll(at t: TimeInterval) {
        isShakingDice = false
        let value = riggedRoll.map { min(max($0(turnSide), 1), 6) } ?? Int.random(in: 1...6, using: &rng)
        die = value
        rollCount += 1
        sixesInARow = value == 6 ? sixesInARow + 1 : 0
        context?.play(.diceRoll)
        let moves = Self.moves(for: turnSide, roll: value, sides: sides, enterRolls: settings.enterRolls)
        pendingMove = nil
        choices = []
        if moves.isEmpty {
            lastEvent = .noMove(side: turnSide, value: value)
            phase = .rolled
            phaseEndsAt = t + settings.noMoveTime
        } else if isAutoTurn || Self.distinct(moves).count == 1 {
            lastEvent = .rolled(side: turnSide, value: value)
            pendingMove = isAutoTurn ? Self.bestMove(moves) : moves[0]
            phase = .rolled
            phaseEndsAt = t + settings.showRollTime
        } else {
            lastEvent = .rolled(side: turnSide, value: value)
            choices = Self.distinct(moves)
            phase = .choosing
            phaseEndsAt = t + settings.chooseTime
        }
        broadcastLayouts()
    }

    private func rattle(at t: TimeInterval) {
        nextRattleAt = t + Self.rattleInterval
        context?.play(.diceShake)
        if let roller { context?.playHaptic(.light, for: roller) }
    }

    private func startMove(_ move: Move, at t: TimeInterval, fromSurprise: Bool = false) {
        pendingMove = move
        moveIsSurprise = fromSurprise
        choices = []
        movingPiece = (turnSide, move.piece)
        moveTarget = move.to
        phase = .moving
        if move.enters {
            sides[turnSide].pieces[move.piece] = 0
        } else {
            sides[turnSide].pieces[move.piece] = min((move.from ?? 0) + 1, move.to)
        }
        phaseEndsAt = t + settings.stepTime
        broadcastLayouts()
    }

    /// One square forward; lands when the piece reaches its square.
    private func hop(at t: TimeInterval) {
        guard let moving = movingPiece, let current = sides[moving.side].pieces[moving.piece] else { return land(at: t) }
        if current < moveTarget {
            sides[moving.side].pieces[moving.piece] = current + 1
            phaseEndsAt = t + settings.stepTime
        } else {
            land(at: t)
        }
    }

    private func land(at t: TimeInterval) {
        guard let context, let move = pendingMove else { return endTurn(at: t) }
        let side = turnSide
        sides[side].pieces[move.piece] = move.to
        var holdTime = settings.landTime
        if !move.bumps.isEmpty {
            for bump in move.bumps {
                sides[bump.side].pieces[bump.piece] = nil
                timesKnockedOut[bump.side][bump.piece] += 1
            }
            knockoutCount += 1
            let bumped = Array(Set(move.bumps.map(\.side))).sorted()
            lastEvent = .bumped(by: side, sides: bumped)
            context.play(.knockout)
            for index in bumped {
                for member in sides[index].members { context.playHaptic(.fail, for: member) }
            }
            for member in sides[side].members { context.playHaptic(.success, for: member) }
            holdTime = settings.knockoutTime
        } else if move.reachesHome {
            lastEvent = .reachedHome(side: side)
            context.play(.correct)
            for member in sides[side].members { context.playHaptic(.success, for: member) }
        }
        updateScores()
        movingPiece = nil
        if sides[side].isDone {
            winner = side
            updateScores()
            return finish()
        }
        if !moveIsSurprise, let square = PachisiBoard.trackIndex(side: sides[side].boardSide, progress: move.to),
           surpriseSquares.contains(square) {
            let picked = riggedSurprise ?? pickSurprise(piece: move.piece)
            surprise = picked
            // A knockout keeps the spotlight until the surprise is revealed.
            if move.bumps.isEmpty { lastEvent = .surprise(side: side, picked) }
            surpriseSoundPlayed = move.bumps.isEmpty
            if surpriseSoundPlayed { context.play(.surprise) }
            for member in sides[side].members { context.playHaptic(.medium, for: member) }
            phase = .surprise
            // Let a knockout play out before the surprise shows.
            phaseEndsAt = t + settings.surpriseTime + (move.bumps.isEmpty ? 0 : settings.knockoutTime * 0.5)
            broadcastLayouts()
            return
        }
        phase = .landed
        phaseEndsAt = t + holdTime
        broadcastLayouts()
    }

    /// A random surprise that can happen right now (a swap needs someone ahead to swap with).
    private func pickSurprise(piece: Int) -> Surprise {
        let possible = Surprise.allCases.filter { $0 != .swap || swapTarget(for: piece) != nil }
        return possible.randomElement(using: &rng) ?? .rollAgain
    }

    /// The other side's piece the best swap trades with: the one furthest ahead of `piece`
    /// on its own path, that ends up on the loop of its path too.
    func swapTarget(for piece: Int) -> Move.Bump? {
        let me = sides[turnSide]
        guard let mine = me.pieces[piece], let myIndex = PachisiBoard.trackIndex(side: me.boardSide, progress: mine) else { return nil }
        let myStart = PachisiBoard.startIndex(side: me.boardSide)
        var best: (gain: Int, target: Move.Bump)?
        for other in sides where other.id != me.id {
            let theirStart = PachisiBoard.startIndex(side: other.boardSide)
            for (index, theirs) in other.pieces.enumerated() {
                guard let theirs, let theirIndex = PachisiBoard.trackIndex(side: other.boardSide, progress: theirs) else { continue }
                let myNew = (theirIndex - myStart + PachisiBoard.trackLength) % PachisiBoard.trackLength
                let theirNew = (myIndex - theirStart + PachisiBoard.trackLength) % PachisiBoard.trackLength
                guard myNew <= PachisiBoard.lastLoopProgress, theirNew <= PachisiBoard.lastLoopProgress, myNew > mine else { continue }
                if myNew - mine > best?.gain ?? 0 {
                    best = (myNew - mine, Move.Bump(side: other.id, piece: index))
                }
            }
        }
        return best?.target
    }

    private func applySurprise(at t: TimeInterval) {
        guard let context, let move = pendingMove, let surprise else { return endTurn(at: t) }
        let side = turnSide
        lastEvent = .surprise(side: side, surprise)
        switch surprise {
        case .rollAgain:
            bonusRoll = true
            phase = .landed
            phaseEndsAt = t + 0.4
            broadcastLayouts()
        case .zoomAhead:
            let to = min(move.to + Self.zoomSquares, PachisiBoard.home)
            let zoom = Move(piece: move.piece, from: move.to, to: to, bumps: Self.bumps(landingAt: to, side: side, sides: sides))
            startMove(zoom, at: t, fromSurprise: true)
        case .swap:
            guard let target = swapTarget(for: move.piece),
                  let mine = sides[side].pieces[move.piece],
                  let theirs = sides[target.side].pieces[target.piece],
                  let myIndex = PachisiBoard.trackIndex(side: sides[side].boardSide, progress: mine),
                  let theirIndex = PachisiBoard.trackIndex(side: sides[target.side].boardSide, progress: theirs) else {
                phase = .landed
                phaseEndsAt = t + settings.landTime
                broadcastLayouts()
                return
            }
            let length = PachisiBoard.trackLength
            sides[side].pieces[move.piece] = (theirIndex - PachisiBoard.startIndex(side: sides[side].boardSide) + length) % length
            sides[target.side].pieces[target.piece] = (myIndex - PachisiBoard.startIndex(side: sides[target.side].boardSide) + length) % length
            lastEvent = .swapped(side: side, with: target.side)
            context.play(.lockIn)
            for member in sides[target.side].members { context.playHaptic(.fail, for: member) }
            updateScores()
            phase = .landed
            phaseEndsAt = t + settings.knockoutTime
            broadcastLayouts()
        }
    }

    private func endTurn(at t: TimeInterval) {
        // A 6 rolls again, up to three times in a row.
        if (die == 6 && sixesInARow < 3) || bonusRoll, !sides[turnSide].isDone {
            lastEvent = .rollAgain(side: turnSide)
            beginTurn(side: turnSide, again: true, at: t)
        } else {
            sixesInARow = 0
            beginTurn(side: (turnSide + 1) % max(1, sides.count), again: false, at: t)
        }
    }

    private func finish() {
        phase = .finished
        roller = nil
        choices = []
        waitingFor = []
        context?.setScores(scores)
        context?.play(.gameOver)
        broadcastLayouts()
        context?.gameDidFinish()
    }

    /// Tests set up a position.
    func placePieces(_ pieces: [Int?], forSide index: Int) {
        sides[index].pieces = pieces
    }

    // MARK: Rules

    /// Every legal way to use `roll` for side `index`.
    public static func moves(for index: Int, roll: Int, sides: [Side], enterRolls: Set<Int>) -> [Move] {
        guard sides.indices.contains(index) else { return [] }
        let side = sides[index]
        var moves: [Move] = []
        for (piece, progress) in side.pieces.enumerated() {
            if let progress {
                guard progress < PachisiBoard.home else { continue }
                // No exact roll needed: anything that reaches home gets in.
                let to = min(progress + roll, PachisiBoard.home)
                moves.append(Move(piece: piece, from: progress, to: to, bumps: bumps(landingAt: to, side: index, sides: sides)))
            } else if enterRolls.contains(roll) {
                moves.append(Move(piece: piece, from: nil, to: 0, bumps: []))
            }
        }
        return moves
    }

    /// Other sides' pieces on the square a piece would land on (none on safe squares).
    static func bumps(landingAt progress: Int, side index: Int, sides: [Side]) -> [Move.Bump] {
        guard let square = PachisiBoard.trackIndex(side: sides[index].boardSide, progress: progress),
              !PachisiBoard.safeIndices.contains(square) else { return [] }
        var bumps: [Move.Bump] = []
        for other in sides where other.id != index {
            for (piece, theirs) in other.pieces.enumerated() {
                if let theirs, PachisiBoard.trackIndex(side: other.boardSide, progress: theirs) == square {
                    bumps.append(Move.Bump(side: other.id, piece: piece))
                }
            }
        }
        return bumps
    }

    /// One move per different outcome (pieces in the yard, or stacked, are all the same).
    static func distinct(_ moves: [Move]) -> [Move] {
        var seen = Set<String>()
        return moves.filter { seen.insert("\($0.from.map(String.init) ?? "yard")-\($0.to)").inserted }
    }

    /// What the TV picks when it moves for someone: bump, get home, come out, then the piece furthest along.
    static func bestMove(_ moves: [Move]) -> Move? {
        moves.max { value($0) < value($1) }
    }

    private static func value(_ move: Move) -> Int {
        var value = move.bumps.count * 1000
        if move.reachesHome { value += 600 }
        if move.enters { value += 400 }
        return value + (move.from ?? 0)
    }

    // MARK: Scores

    /// Squares travelled by every piece (one point a square), plus 100 for the winners.
    private func updateScores() {
        guard let context else { return }
        for side in sides {
            let travelled = side.pieces.reduce(0) { $0 + (($1 ?? -1) + 1) }
            let score = travelled + (winner == side.id ? 100 : 0)
            for member in side.members { scores[member] = score }
        }
        context.setScores(scores)
    }

    // MARK: Pausing and dropped players

    /// When the roller drops, a teammate takes over; with nobody to take over, the game
    /// pauses until they're back (or skipped, and then the TV rolls for them).
    private func updateWaiting(now: TimeInterval) {
        guard let context else { return }
        let players = Dictionary(uniqueKeysWithValues: context.players.map { ($0.id, $0) })
        sittingOut = sittingOut.filter { players[$0]?.isConnected != true }
        waitingFor = waitingFor.filter { players[$0]?.isConnected == false }
        guard phase == .rolling || phase == .choosing, let roller else { return }
        if players[roller]?.isConnected == true { return }
        if let stand = sides[turnSide].members.first(where: { isHere($0) }) {
            // A teammate rolls (or picks) instead.
            waitingFor = []
            self.roller = stand
            isShakingDice = false
            turnNumber += 1
            broadcastLayouts()
        } else if players[roller] == nil {
            // Gone for good: the TV plays for their side.
            waitingFor = []
            sittingOut.insert(roller)
            skipWaitingTurn(at: clock.time(at: now))
        } else {
            waitingFor.insert(roller)
        }
    }

    private func skipWaitingTurn(at t: TimeInterval) {
        if phase == .choosing, let move = Self.bestMove(choices) {
            startMove(move, at: t)
        } else {
            beginTurn(side: turnSide, again: true, at: t)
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

    private var rollLayoutID: String { "pachisi-\(turnNumber)-roll" }
    private var chooseLayoutID: String { "pachisi-\(turnNumber)-choose" }

    private func name(_ id: PlayerID?) -> String {
        guard let id else { return "The TV" }
        return context?.players.first { $0.id == id }?.name ?? "Someone"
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

    /// "You're Red." / "You're on the Red team with Dad."
    private func teamLine(for player: Player) -> String {
        guard let side = side(of: player.id) else { return "You're watching this one." }
        let color = side.color.rawValue.capitalized
        guard side.isTeam else { return "You're \(color)." }
        let mates = side.members.filter { $0 != player.id }.map { name($0) }
        return "You're on the \(color) team with \(Self.teamName(mates))."
    }

    /// Short description of a move for the piece buttons, e.g. "Piece 2: bump Mia!".
    private func label(for move: Move) -> String {
        let number = "Piece \(move.piece + 1)"
        if let bump = move.bumps.first { return "\(number): bump \(sides[bump.side].name)!" }
        if move.reachesHome { return "\(number): go home!" }
        if move.enters { return "\(number): come out" }
        return number
    }

    public func layout(for player: Player) -> ControllerLayout {
        if isPaused, phase != .finished {
            return waiting("pachisi-paused", "Paused. Look at the TV.")
        }
        let mySide = side(of: player.id)
        let isMyTurn = mySide?.id == turnSide && phase != .intro && phase != .notStarted
        let isRoller = player.id == roller
        let turnName = currentSide?.name ?? "Someone"

        switch phase {
        case .notStarted, .intro:
            return waiting("pachisi-intro-\(mySide?.id ?? -1)", "Get ready! \(teamLine(for: player))\nTap Roll! on your phone when it's your turn.")

        case .rolling:
            if isRoller, let side = currentSide {
                let again = lastEvent == .rollAgain(side: turnSide)
                return ControllerLayout(
                    id: rollLayoutID,
                    content: .bigButton(.init(
                        label: again ? "Roll again!" : "Roll!",
                        color: side.color,
                        shape: .die,
                        pressID: "shake",
                        shakeToTap: true,
                        heldLabel: "Let go!"
                    )),
                    hapticOnShow: .medium
                )
            }
            if isMyTurn {
                return waiting("pachisi-\(turnNumber)-team", "Your team's turn!\n\(name(roller)) is rolling.")
            }
            return waiting("pachisi-\(turnNumber)-wait", "\(turnName)'s turn.\nLook at the TV!")

        case .choosing:
            if isRoller, let side = currentSide, let die {
                return ControllerLayout(
                    id: chooseLayoutID,
                    content: .buttons(.init(
                        prompt: "You rolled \(die)! Which piece?",
                        options: choices.map { .init(id: "piece-\($0.piece)", label: label(for: $0), color: side.color, badge: "\($0.piece + 1)", badgeStyle: .piece) }
                    )),
                    hapticOnShow: .light
                )
            }
            if isMyTurn {
                return waiting("pachisi-\(turnNumber)-team-choose", "Your team rolled \(die ?? 0)!\n\(name(roller)) is picking a piece.")
            }
            return waiting("pachisi-\(turnNumber)-wait-choose", "\(turnName) rolled \(die ?? 0).")

        case .rolled, .moving, .surprise, .landed:
            let rolled = die.map { isMyTurn ? (isRoller ? "You rolled \($0)!" : "Your team rolled \($0)!") : "\(turnName) rolled \($0)." } ?? ""
            var extra = ""
            switch lastEvent {
            case .noMove: extra = "\nNo piece can move this time."
            case .bumped(let by, let bumped):
                if let mySide, bumped.contains(mySide.id) {
                    extra = "\nOh no! \(sides[by].name) bumped you back to the start."
                } else if mySide?.id == by {
                    extra = "\nBump! Back to the start they go!"
                }
            case .reachedHome(let side) where side == mySide?.id:
                extra = "\nA piece made it home!"
            case .surprise(let side, let kind) where side == mySide?.id:
                extra = "\nSurprise! \(kind.title)"
            case .surprise(let side, let kind):
                extra = "\n\(sides[side].name) got a surprise: \(kind.title)"
            case .swapped(let by, let with):
                if mySide?.id == with {
                    extra = "\nSwap! \(sides[by].name) traded places with you."
                } else if mySide?.id == by {
                    extra = "\nSwap! You zipped ahead!"
                }
            default: break
            }
            let step = switch phase {
            case .landed: "landed"
            case .surprise: "surprise"
            default: "rolled"
            }
            return waiting("pachisi-\(turnNumber)-\(step)", rolled + extra)

        case .finished:
            let place = standings.first { $0.player.id == player.id }?.place ?? 0
            if let winner, mySide?.id == winner {
                return waiting("pachisi-final", mySide?.isTeam == true ? "Your team won! 🎉" : "You won! 🎉")
            }
            let winnerName = winner.map { sides[$0].name } ?? "Someone"
            return waiting("pachisi-final", "\(winnerName) won!\nYou finished \(Standing.ordinal(max(place, 1))).")
        }
    }
}
