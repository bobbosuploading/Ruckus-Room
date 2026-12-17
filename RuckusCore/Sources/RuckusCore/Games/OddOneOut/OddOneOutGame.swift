import Foundation
import Observation

/// A pack of places for Odd One Out, as stored in `Content/places/*.json`.
public struct PlacePack: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    /// "family" (missing means family) or "afterDark".
    public var rating: Crowd?
    public var places: [String]

    public init(id: String, title: String, rating: Crowd? = nil, places: [String]) {
        self.id = id
        self.title = title
        self.rating = rating
        self.places = places
    }

    public var problems: [String] {
        var problems: [String] = []
        if places.isEmpty { problems.append("\(id): no places") }
        var seen: Set<String> = []
        for place in places {
            let key = GuessMatcher.normalize(place)
            if key.isEmpty { problems.append("\(id): empty place") }
            if !seen.insert(key).inserted { problems.append("\(id): duplicate \"\(place)\"") }
            if place.count > 28 { problems.append("\(id): over 28 characters: \"\(place)\"") }
        }
        return problems
    }

    public static func loadAll(from directory: URL) -> [PlacePack] {
        loadPacks(from: directory, label: "Places") { (pack: PlacePack) in pack.problems }
    }

    /// Every place `crowd` plays, without repeats: (After Dark, family) lists.
    public static func pools(in packs: [PlacePack], crowd: Crowd) -> (spicy: [String], tame: [String]) {
        var seen: Set<String> = []
        func list(_ include: (PlacePack) -> Bool) -> [String] {
            packs.filter { crowd.allows($0.rating) && $0.rating != .kids && include($0) }
                .flatMap(\.places)
                .filter { seen.insert(GuessMatcher.normalize($0)).inserted }
        }
        let spicy = crowd == .afterDark ? list { $0.rating == .afterDark } : []
        return (spicy, list { $0.rating != .afterDark })
    }
}

/// Odd One Out, decided on the TV: everyone's phone shows the same secret place, except one
/// player, the odd one out, who only sees a list of possible places. Players take turns asking
/// each other questions out loud ("Would you wear shoes here?"). Everyone tries to prove they
/// know the place without giving it away; the odd one out tries to blend in and work it out.
/// Then everyone votes for who they think it is.
///
/// Catch them and they get one last guess at the place. Points: everyone else 200 for a catch
/// (or for a wrong early guess); the odd one out 300 for escaping or naming the place. The odd
/// one out can also tap the place any time during the questions (one try).
@MainActor
@Observable
public final class OddOneOutGame: PausableGame {
    public struct Settings: Sendable, Equatable {
        public var rounds: Int
        public var introTime: TimeInterval
        public var questionTime: TimeInterval
        public var voteTime: TimeInterval
        public var guessTime: TimeInterval
        public var revealTime: TimeInterval
        /// Places listed for the odd one out (and on the TV), the real one among them.
        public var candidateCount: Int
        public var catchPoints: Int
        public var escapePoints: Int
        public var subtitle: String?

        public init(
            rounds: Int = 3,
            introTime: TimeInterval = 10,
            questionTime: TimeInterval = 180,
            voteTime: TimeInterval = 30,
            guessTime: TimeInterval = 25,
            revealTime: TimeInterval = 10,
            candidateCount: Int = 16,
            catchPoints: Int = 200,
            escapePoints: Int = 300,
            subtitle: String? = nil
        ) {
            self.rounds = rounds
            self.introTime = introTime
            self.questionTime = questionTime
            self.voteTime = voteTime
            self.guessTime = guessTime
            self.revealTime = revealTime
            self.candidateCount = candidateCount
            self.catchPoints = catchPoints
            self.escapePoints = escapePoints
            self.subtitle = subtitle
        }
    }

    public enum Phase: Equatable, Sendable {
        case notStarted, intro, questions, voting, lastGuess, reveal, finished
    }

    /// How a round ended.
    public enum Outcome: Equatable, Sendable {
        /// Voted out, and missed (or ran out of time on) the last guess.
        case caught
        /// Voted out, but named the place.
        case caughtButGuessed
        /// Named the place during the questions.
        case guessedEarly
        /// Guessed wrong during the questions.
        case guessedWrong
        /// The vote picked someone else, or tied.
        case escaped
    }

    public static let info = GameInfo(
        id: "oddOneOut",
        name: "Odd One Out",
        tagline: "Everyone knows the secret place except one. Find them before they work it out!",
        category: .secretRoles,
        minPlayers: 4,
        maxPlayers: 12
    )

    public let settings: Settings
    public private(set) var phase: Phase = .notStarted
    public private(set) var round = 0
    /// This round's odd one out.
    public private(set) var oddOne: PlayerID?
    public private(set) var place = ""
    /// The places listed for the odd one out and on the TV, in a fixed order.
    public private(set) var candidates: [String] = []
    /// Who asks the first question this round.
    public private(set) var firstAsker: PlayerID?
    /// Players who tapped "Ready to vote".
    public private(set) var ready: Set<PlayerID> = []
    /// Voter → suspect.
    public private(set) var votes: [PlayerID: PlayerID] = [:]
    /// The odd one out's guess, if any.
    public private(set) var guess: String?
    public private(set) var outcome: Outcome?
    /// The most-voted player (nil on a tie or no votes).
    public private(set) var accused: PlayerID?
    public private(set) var roundPoints: [PlayerID: Int] = [:]
    public private(set) var scores: [PlayerID: Int] = [:]
    public private(set) var gameTime: TimeInterval = 0
    public private(set) var phaseEndsAt: TimeInterval = 0
    public private(set) var isManuallyPaused = false
    public var waitingFor: Set<PlayerID> { [] }

    @ObservationIgnored private weak var context: (any GameContext)?
    @ObservationIgnored private var clock = GameClock(startingAt: 0)
    @ObservationIgnored private var rng: SeededGenerator
    @ObservationIgnored private let spicyPlaces: [String]
    @ObservationIgnored private let tamePlaces: [String]
    @ObservationIgnored private var timesOdd: [PlayerID: Int] = [:]
    @ObservationIgnored private var usedPlaces: Set<String> = []
    /// Everyone in this round (connected when it started).
    @ObservationIgnored private var roundPlayers: [PlayerID] = []

    /// `places` are the crowd's pools from `PlacePack.pools`: After Dark rounds play a spicy
    /// place two times in three while they last.
    public init(settings: Settings = Settings(), spicyPlaces: [String] = [], places: [String], context: any GameContext, rng: SeededGenerator = SeededGenerator()) {
        self.settings = settings
        self.spicyPlaces = spicyPlaces
        self.tamePlaces = places
        self.context = context
        self.rng = rng
    }

    // MARK: State for the TV

    public var isPaused: Bool { isManuallyPaused }
    public var isFinished: Bool { phase == .finished }
    public var timeLeft: TimeInterval { max(0, phaseEndsAt - gameTime) }
    public var countdownTimeLeft: TimeInterval? {
        switch phase {
        case .voting, .lastGuess: timeLeft
        case .questions: timeLeft <= 10 ? timeLeft : nil
        default: nil
        }
    }
    public var skipLabel: String? {
        switch phase {
        case .questions: "Vote now"
        case .voting: "End the vote"
        default: nil
        }
    }
    public var standings: [Standing] { Standing.rank(context?.players ?? [], scores: scores) }

    /// Players to show on the TV (connected, or with points).
    public var players: [Player] {
        (context?.players ?? []).filter { $0.isConnected || scores[$0.id, default: 0] > 0 }
    }

    public func voteCount(for player: PlayerID) -> Int { votes.values.filter { $0 == player }.count }

    /// Who's in this round, in join order.
    public var inRound: [Player] {
        (context?.players ?? []).filter { roundPlayers.contains($0.id) }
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
        guard !isPaused, gameTime >= phaseEndsAt else { return }
        advance(at: gameTime)
    }

    private func advance(at t: TimeInterval) {
        switch phase {
        case .intro: beginRound(at: t)
        case .questions: beginVote(at: t)
        case .voting: countVotes(at: t)
        case .lastGuess: end(.caught, at: t)
        case .reveal:
            if round < settings.rounds { beginRound(at: t) } else { finish() }
        case .notStarted, .finished: break
        }
    }

    public func handle(_ envelope: Envelope, from player: PlayerID, now: TimeInterval) {
        guard case .input(let input) = envelope.message, case .button(let id) = input.value,
              !isPaused, let context, roundPlayers.contains(player) else { return }
        let t = clock.time(at: now)
        let info = context.players.first { $0.id == player }
        switch phase {
        case .questions where input.layoutID == questionsLayoutID(for: player):
            if id == "ready" {
                ready.insert(player)
            } else if id == "notReady" {
                ready.remove(player)
            } else if player == oddOne, let place = place(forOption: id) {
                guess = place
                end(place == self.place ? .guessedEarly : .guessedWrong, at: t)
                return
            }
            if let info { context.showLayout(layout(for: info), to: player) }
            let present = context.players.filter { $0.isConnected && roundPlayers.contains($0.id) }
            if !present.isEmpty, present.allSatisfy({ ready.contains($0.id) }) { beginVote(at: t) }
        case .voting where input.layoutID == voteLayoutID && votes[player] == nil:
            guard let suspect = roundPlayers.first(where: { Self.voteID(for: $0) == id }), suspect != player else { return }
            votes[player] = suspect
            context.play(.lockIn)
            if let info { context.showLayout(layout(for: info), to: player) }
            let present = context.players.filter { $0.isConnected && roundPlayers.contains($0.id) }
            if present.allSatisfy({ votes[$0.id] != nil }) { countVotes(at: t) }
        case .lastGuess where player == oddOne && input.layoutID == guessLayoutID:
            guard let place = place(forOption: id) else { return }
            guess = place
            end(place == self.place ? .caughtButGuessed : .caught, at: t)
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
        guard phase == .questions || phase == .voting else { return }
        advance(at: clock.time(at: now))
    }

    // MARK: Rounds

    private func nextPlace() -> String? {
        let wantSpicy = !spicyPlaces.isEmpty && round % 3 != 2
        func take(from list: [String]) -> String? {
            let fresh = list.filter { !usedPlaces.contains($0) }
            return fresh.randomElement(using: &rng) ?? list.randomElement(using: &rng)
        }
        let picked = wantSpicy ? (take(from: spicyPlaces) ?? take(from: tamePlaces)) : (take(from: tamePlaces) ?? take(from: spicyPlaces))
        if let picked { usedPlaces.insert(picked) }
        return picked
    }

    private func beginRound(at t: TimeInterval) {
        guard let context else { return }
        roundPlayers = context.players.filter(\.isConnected).map(\.id)
        guard !roundPlayers.isEmpty, let picked = nextPlace() else {
            finish()
            return
        }
        round += 1
        place = picked
        // The real place plus others from the same crowd, in a random order.
        let others = (spicyPlaces + tamePlaces).filter { $0 != picked }.shuffled(using: &rng)
        var list = Array(others.prefix(max(0, settings.candidateCount - 1))) + [picked]
        list.shuffle(using: &rng)
        candidates = list
        // The odd one out: whoever has been it least, at random among them.
        let fewest = roundPlayers.map { timesOdd[$0, default: 0] }.min() ?? 0
        oddOne = roundPlayers.filter { timesOdd[$0, default: 0] == fewest }.randomElement(using: &rng)
        if let oddOne { timesOdd[oddOne, default: 0] += 1 }
        firstAsker = roundPlayers.randomElement(using: &rng)
        ready = []
        votes = [:]
        guess = nil
        outcome = nil
        accused = nil
        roundPoints = [:]
        phase = .questions
        phaseEndsAt = t + settings.questionTime
        context.play(.go)
        broadcastLayouts()
    }

    private func beginVote(at t: TimeInterval) {
        guard phase == .questions else { return }
        phase = .voting
        phaseEndsAt = t + settings.voteTime
        context?.play(.timeUp)
        broadcastLayouts()
    }

    private func countVotes(at t: TimeInterval) {
        guard phase == .voting else { return }
        let best = roundPlayers.map(voteCount(for:)).max() ?? 0
        let top = roundPlayers.filter { voteCount(for: $0) == best }
        accused = best > 0 && top.count == 1 ? top[0] : nil
        guard let accused, accused == oddOne else {
            end(.escaped, at: t)
            return
        }
        phase = .lastGuess
        phaseEndsAt = t + settings.guessTime
        context?.play(.surprise)
        broadcastLayouts()
    }

    private func end(_ result: Outcome, at t: TimeInterval) {
        guard let context, let oddOne else { return }
        outcome = result
        var points: [PlayerID: Int] = [:]
        switch result {
        case .caught, .guessedWrong:
            for player in roundPlayers where player != oddOne { points[player] = settings.catchPoints }
        case .caughtButGuessed, .guessedEarly, .escaped:
            points[oddOne] = settings.escapePoints
        }
        roundPoints = points
        for (player, earned) in points {
            scores[player, default: 0] += earned
            context.playHaptic(.success, for: player)
        }
        context.setScores(scores)
        context.play(points[oddOne] != nil ? .wrong : .correct)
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

    /// Changes as the player taps Ready, so the phone redraws.
    private func questionsLayoutID(for player: PlayerID) -> String {
        "odd-r\(round)-q\(ready.contains(player) ? "-ready" : "")"
    }
    private var voteLayoutID: String { "odd-r\(round)-vote" }
    private var guessLayoutID: String { "odd-r\(round)-guess" }
    /// "answer-<player>" so bots vote.
    static func voteID(for player: PlayerID) -> String { "answer-\(player.rawValue)" }
    /// "place-3": not "answer-", so bots never guess the place.
    static func placeID(_ index: Int) -> String { "place-\(index)" }

    private func place(forOption id: String) -> String? {
        guard id.hasPrefix("place-"), let index = Int(id.dropFirst("place-".count)), candidates.indices.contains(index) else { return nil }
        return candidates[index]
    }

    private var placeOptions: [ControllerLayout.Option] {
        candidates.enumerated().map { .init(id: Self.placeID($0.offset), label: $0.element, color: .navy) }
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

    private func name(of id: PlayerID?) -> String {
        context?.players.first { $0.id == id }?.name ?? "?"
    }

    public func layout(for player: Player) -> ControllerLayout {
        if isPaused, phase != .finished {
            return waiting("odd-paused", "Paused. Look at the TV.\n(Keep your phone hidden!)")
        }
        let score = scores[player.id] ?? 0
        let inThisRound = roundPlayers.contains(player.id)
        switch phase {
        case .notStarted, .intro:
            return waiting("odd-intro", "Odd One Out!\nKeep your phone to yourself. Everyone gets the secret place except one player.")
        case .questions:
            guard inThisRound else { return waiting("odd-r\(round)-watch", "You'll join next round. Listen in!") }
            let readyOption: ControllerLayout.Option = ready.contains(player.id)
                ? .init(id: "notReady", label: "Wait, more questions!", color: .orange)
                : .init(id: "ready", label: "Ready to vote", color: .green)
            if player.id == oddOne {
                return ControllerLayout(
                    id: questionsLayoutID(for: player.id),
                    content: .buttons(.init(
                        prompt: "You're the ODD ONE OUT!\nBlend in. Know the place? Tap it (one try only).",
                        options: [readyOption] + placeOptions,
                        columns: 2
                    )),
                    hapticOnShow: .heavy
                )
            }
            return ControllerLayout(
                id: questionsLayoutID(for: player.id),
                content: .buttons(.init(
                    prompt: "The secret place is\n\(place.uppercased())\n\nAsk and answer questions. Don't make it too obvious!",
                    options: [readyOption]
                )),
                hapticOnShow: .heavy
            )
        case .voting:
            guard inThisRound else { return waiting("odd-r\(round)-watch", "Watch the vote on the TV.") }
            if let suspect = votes[player.id] {
                return waiting("\(voteLayoutID)-done", "You voted for \(name(of: suspect)).")
            }
            let options = inRound.filter { $0.id != player.id }.map {
                ControllerLayout.Option(id: Self.voteID(for: $0.id), label: $0.name, color: $0.color)
            }
            return ControllerLayout(
                id: voteLayoutID,
                content: .buttons(.init(prompt: "Who's the Odd One Out?", options: options, columns: options.count > 4 ? 2 : nil)),
                hapticOnShow: .light
            )
        case .lastGuess:
            if player.id == oddOne {
                return ControllerLayout(
                    id: guessLayoutID,
                    content: .buttons(.init(prompt: "Busted! Name the place to steal the win:", options: placeOptions, columns: 2)),
                    hapticOnShow: .heavy
                )
            }
            return waiting("odd-r\(round)-guessing", "\(name(of: oddOne)) was the Odd One Out!\nNow they get one guess at the place…")
        case .reveal:
            let earned = roundPoints[player.id].map { "\n+\($0) points!" } ?? ""
            return waiting("odd-r\(round)-reveal", "The place was \(place).\n\(name(of: oddOne)) was the Odd One Out.\(earned)\nYou have \(score) points.")
        case .finished:
            let place = standings.first { $0.player.id == player.id }?.place ?? 0
            let message = place == 1
                ? "You won with \(score) points!"
                : "You finished \(Standing.ordinal(max(place, 1))) with \(score) points."
            return waiting("odd-final", message)
        }
    }
}
