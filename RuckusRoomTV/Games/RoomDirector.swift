import Foundation
import Observation
import RuckusCore

/// Runs the room on the TV: lobby → game setup (ready up, leader starts) → game → results.
/// Routes phone input to whatever is on screen, decides what each phone shows, and is the
/// `GameContext` games use to reach the room.
@MainActor
@Observable
final class RoomDirector {
    enum Screen {
        case lobby
        case setup(GameInfo)
        case trivia(TriviaGame)

        var isLobby: Bool {
            if case .lobby = self { true } else { false }
        }
    }

    static let games = [TriviaGame.info, TriviaGame.buzzInfo]
    static let questionsPerGame = 10

    private(set) var screen: Screen = .lobby
    private(set) var bots: [BotPlayer] = []
    var showsPingOverlay = false
    /// Testing tools: buzzer test in the lobby, ping overlay and switches, bots. Off by
    /// default so the lobby stays clean; remembered on the TV.
    var debugMode = UserDefaults.standard.bool(forKey: "debugMode") {
        didSet {
            UserDefaults.standard.set(debugMode, forKey: "debugMode")
            if !debugMode { showsPingOverlay = false }
            refreshLayouts()
        }
    }
    /// Set when no trivia pack could be loaded from the app bundle.
    private(set) var contentProblem: String?

    /// Trivia topic for the next game; nil mixes every topic. Remembered on the TV.
    var topic: String? = UserDefaults.standard.string(forKey: "triviaTopic") {
        didSet { UserDefaults.standard.set(topic, forKey: "triviaTopic") }
    }
    var difficulty = TriviaDifficulty(rawValue: UserDefaults.standard.integer(forKey: "triviaDifficulty")) ?? .mixed {
        didSet { UserDefaults.standard.set(difficulty.rawValue, forKey: "triviaDifficulty") }
    }

    let session: HostSession
    let buzzTest: BuzzTest

    @ObservationIgnored let tones = TonePlayer()
    @ObservationIgnored private let botHub: LoopbackHub
    @ObservationIgnored private let packs: [TriviaPack]
    /// Questions asked recently, kept across app launches so the next session doesn't repeat them.
    @ObservationIgnored private var recentQuestions = Set(UserDefaults.standard.stringArray(forKey: "recentTriviaQuestions") ?? []) {
        didSet { UserDefaults.standard.set(Array(recentQuestions), forKey: "recentTriviaQuestions") }
    }
    @ObservationIgnored private var tickTask: Task<Void, Never>?

    init(session: HostSession, botHub: LoopbackHub) {
        self.session = session
        self.botHub = botHub
        buzzTest = BuzzTest(session: session, tones: tones)

        let triviaFolder = Bundle.main.resourceURL?.appendingPathComponent("Content/trivia")
        packs = triviaFolder.map(TriviaPack.loadAll(from:)) ?? []
        if packs.isEmpty { contentProblem = "No trivia questions found in the app." }
        topics = TriviaPack.topics(in: packs)
        if let saved = topic, !topics.contains(saved) { topic = nil }

        // Installed before listening starts, so the first phone already gets the right screen.
        session.layoutForJoiningPlayer = { [weak self] player in
            self?.layout(for: player) ?? BuzzTest.layout(for: player)
        }
        session.onInput = { [weak self] envelope, player in
            self?.handle(envelope, from: player)
        }
        session.onLeaderChanged = { [weak self] in
            self?.refreshLayouts()
        }
    }

    /// Every trivia topic in the bundled packs.
    let topics: [String]

    var topicName: String { topic ?? "Mix of everything" }

    func cycleTopic() {
        let choices: [String?] = [nil] + topics
        let index = choices.firstIndex(where: { $0 == topic }) ?? 0
        topic = choices[(index + 1) % choices.count]
        refreshLeaderLayout()
    }

    func cycleDifficulty() {
        let all = TriviaDifficulty.allCases
        difficulty = all[((all.firstIndex(of: difficulty) ?? 0) + 1) % all.count]
        refreshLeaderLayout()
    }

    var leader: Player? { session.players.first(where: \.isVIP) }
    var connectedCount: Int { session.players.filter(\.isConnected).count }

    func canStart(_ info: GameInfo) -> Bool {
        contentProblem == nil && connectedCount >= info.minPlayers
    }

    // MARK: Actions (Siri Remote or the leader's phone)

    func choose(_ info: GameInfo) {
        stopTicking()
        session.clearReady()
        screen = .setup(info)
        refreshLayouts()
    }

    func startGame() {
        guard case .setup(let info) = screen, canStart(info) else { return }
        start(info)
    }

    func playAgain() {
        guard case .trivia(let game) = screen, game.isFinished else { return }
        start(game.settings.mode == .buzzIn ? TriviaGame.buzzInfo : TriviaGame.info)
    }

    func backToLobby() {
        stopTicking()
        session.clearReady()
        screen = .lobby
        refreshLayouts()
    }

    /// Play/Pause on the remote, and the pause menu's Resume.
    func togglePause() {
        guard case .trivia(let game) = screen, !game.isFinished else { return }
        game.setPaused(!game.isManuallyPaused, now: MonotonicClock.now())
    }

    func pause() {
        guard case .trivia(let game) = screen, !game.isFinished else { return }
        game.setPaused(true, now: MonotonicClock.now())
    }

    func skipWaiting() {
        guard case .trivia(let game) = screen else { return }
        game.skipWaiting(now: MonotonicClock.now())
    }

    func skipQuestion() {
        guard case .trivia(let game) = screen else { return }
        game.setPaused(false, now: MonotonicClock.now())
        game.skipQuestion(now: MonotonicClock.now())
    }

    func addBot() {
        guard session.players.count < HostSession.maxPlayers else { return }
        let usedColors = Set(session.players.map(\.color))
        let usedNames = Set(session.players.map(\.name))
        let color = PlayerColor.allCases.first { !usedColors.contains($0) } ?? .teal
        let name = BotPlayer.names.first { !usedNames.contains($0) } ?? "Bot \(bots.count + 1)"
        let bot = BotPlayer(name: name, color: color, hub: botHub)
        bots.append(bot)
        Task { await bot.join() }
    }

    func removeBots() {
        bots.forEach { $0.leave() }
        bots = []
    }

    // MARK: Game flow

    private func start(_ info: GameInfo) {
        var rng = SeededGenerator()
        let topicPacks = packs.filter { topic == nil || $0.topicName == topic }
        let allKeys = Set(topicPacks.flatMap { pack in pack.questions.map { "\(pack.id)/\($0.id)" } })
        // Once nearly everything in this topic has been asked, start its rotation over.
        if allKeys.subtracting(recentQuestions).count < Self.questionsPerGame {
            recentQuestions.subtract(allKeys)
        }
        let questions = PreparedQuestion.pick(
            from: packs,
            count: Self.questionsPerGame,
            topic: topic,
            difficulty: difficulty,
            avoiding: recentQuestions,
            using: &rng
        )
        guard !questions.isEmpty else { return }
        recentQuestions.formUnion(questions.map(\.key))

        let mode: TriviaGame.Mode = info.id == TriviaGame.buzzInfo.id ? .buzzIn : .everyone
        let game = TriviaGame(
            settings: .init(mode: mode, questionCount: Self.questionsPerGame, subtitle: "\(topicName) · \(difficulty.name)"),
            questions: questions,
            context: self
        )
        session.clearReady()
        screen = .trivia(game)
        game.start(now: MonotonicClock.now())
        startTicking(game)
    }

    private func startTicking(_ game: TriviaGame) {
        stopTicking()
        tickTask = Task { [weak self, weak game] in
            var lastPauseState = ""
            while !Task.isCancelled, let game, !game.isFinished {
                game.tick(now: MonotonicClock.now())
                // The leader's pause menu depends on who we're waiting for: keep it current.
                let pauseState = Self.pauseState(of: game)
                if pauseState != lastPauseState {
                    lastPauseState = pauseState
                    self?.refreshLeaderLayout()
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private static func pauseState(of game: TriviaGame) -> String {
        "\(game.isPaused) \(game.isManuallyPaused) \(game.waitingFor.map(\.rawValue).sorted())"
    }

    private func refreshLeaderLayout() {
        guard let leader, leader.isConnected else { return }
        session.showLayout(layout(for: leader), to: leader.id)
    }

    private func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
    }

    // MARK: Phones

    private func handle(_ envelope: Envelope, from player: PlayerID) {
        let buttonID: String? = {
            if case .input(let input) = envelope.message, case .button(let id) = input.value { return id }
            return nil
        }()
        let isLeader = session.players.first { $0.id == player }?.isVIP == true

        switch screen {
        case .lobby:
            if isLeader, let buttonID, buttonID.hasPrefix("game-"),
               let info = Self.games.first(where: { "game-\($0.id)" == buttonID }) {
                choose(info)
            } else if isLeader, buttonID == "addBot", debugMode {
                addBot()
            } else if debugMode {
                buzzTest.handle(envelope, from: player)
            }

        case .setup:
            switch buttonID {
            case "start" where isLeader: startGame()
            case "cycleTopic" where isLeader: cycleTopic()
            case "cycleDifficulty" where isLeader: cycleDifficulty()
            case "lobby" where isLeader: backToLobby()
            case "ready", "unready":
                session.setReady(buttonID == "ready", for: player)
                if let updated = session.players.first(where: { $0.id == player }) {
                    session.showLayout(layout(for: updated), to: player)
                }
                refreshLeaderLayout()
            default: break
            }

        case .trivia(let game):
            if game.isPaused, !game.isFinished, isLeader, let buttonID {
                switch buttonID {
                case "resume": game.setPaused(false, now: MonotonicClock.now())
                case "skipWaiting": skipWaiting()
                case "skipQuestion": skipQuestion()
                case "endGame": backToLobby()
                default: break
                }
                refreshLeaderLayout()
            } else if game.isFinished {
                switch buttonID {
                case "playAgain" where isLeader: playAgain()
                case "lobby" where isLeader: backToLobby()
                default: break
                }
            } else {
                game.handle(envelope, from: player, now: MonotonicClock.now())
            }
        }
    }

    func layout(for player: Player) -> ControllerLayout {
        switch screen {
        case .lobby:
            guard player.isVIP else {
                if debugMode { return BuzzTest.layout(for: player) } // has the scoreboard
                return ControllerLayout(
                    id: "lobby-wait",
                    content: .waiting(.init(message: "Waiting for \(leader?.name ?? "the leader") to pick a game.")),
                    showsScoreboard: true
                )
            }
            var options = Self.games.map { ControllerLayout.Option(id: "game-\($0.id)", label: $0.name, color: .green) }
            if debugMode {
                options.append(.init(id: "buzz", label: "Test my buzzer", color: player.color))
                if session.players.count < HostSession.maxPlayers {
                    options.append(.init(id: "addBot", label: "Add a bot"))
                }
            }
            return ControllerLayout(id: "lobby-leader-\(debugMode)", content: .buttons(.init(
                prompt: "You're the leader. Pick a game:",
                options: options
            )), showsScoreboard: true)

        case .setup(let info):
            if player.isVIP {
                let others = session.players.filter { !$0.isVIP && $0.isConnected }
                let readyCount = others.filter(\.isReady).count
                let prompt = canStart(info)
                    ? (others.isEmpty
                        ? "\(info.name)\nStart when you're ready."
                        : "\(info.name)\n\(readyCount) of \(others.count) ready. Start when everyone's ready.")
                    : "\(info.name) needs at least \(info.minPlayers) players."
                return ControllerLayout(id: "setup-leader-\(topicName)-\(difficulty.rawValue)", content: .buttons(.init(prompt: prompt, options: [
                    .init(id: "start", label: "Start \(info.name)", color: .green),
                    .init(id: "cycleTopic", label: "Topic: \(topicName)", color: .blue),
                    .init(id: "cycleDifficulty", label: "Difficulty: \(difficulty.name)", color: .purple),
                    .init(id: "lobby", label: "Back to games"),
                ])))
            }
            if player.isReady {
                return ControllerLayout(id: "setup-ready", content: .buttons(.init(
                    prompt: "You're ready! Waiting for \(leader?.name ?? "the leader") to start.",
                    options: [.init(id: "unready", label: "Not ready yet")]
                )))
            }
            return ControllerLayout(id: "setup-not-ready", content: .buttons(.init(
                prompt: "\(info.name) is next.",
                options: [.init(id: "ready", label: "I'm ready!", color: .green)]
            )))

        case .trivia(let game):
            if player.isVIP, game.isPaused, !game.isFinished {
                var options: [ControllerLayout.Option] = []
                var prompt = "Paused"
                if !game.waitingFor.isEmpty {
                    let names = session.players.filter { game.waitingFor.contains($0.id) }.map(\.name)
                    let list = ListFormatter.localizedString(byJoining: names)
                    prompt = "Waiting for \(list) to reconnect…"
                    options.append(.init(id: "skipWaiting", label: "Skip \(list)", color: .orange))
                }
                if game.isManuallyPaused {
                    options.append(.init(id: "resume", label: "Resume", color: .green))
                }
                if game.phase == .question {
                    options.append(.init(id: "skipQuestion", label: "Skip question"))
                }
                options.append(.init(id: "endGame", label: "End game", color: .red))
                let signature = options.map(\.id).joined(separator: "-")
                return ControllerLayout(id: "pause-leader-\(signature)", content: .buttons(.init(prompt: prompt, options: options)))
            }
            guard game.isFinished else { return game.layout(for: player) }
            guard player.isVIP else {
                var layout = game.layout(for: player)
                layout.showsScoreboard = true
                return layout
            }
            var prompt = "Game over!"
            if case .waiting(let waiting) = game.layout(for: player).content, let message = waiting.message {
                prompt = message
            }
            return ControllerLayout(id: "trivia-final-leader", content: .buttons(.init(prompt: prompt, options: [
                .init(id: "playAgain", label: "Play again", color: .green),
                .init(id: "lobby", label: "Back to games"),
            ])), showsScoreboard: true)
        }
    }

    func refreshLayouts() {
        for player in session.players where player.isConnected {
            session.showLayout(layout(for: player), to: player.id)
        }
    }
}

extension RoomDirector: GameContext {
    var players: [Player] { session.players }

    func showLayout(_ layout: ControllerLayout, to player: PlayerID) {
        // Route through `layout(for:)` so the leader keeps their controls on the results screen.
        if case .trivia(let game) = screen,
           let info = session.players.first(where: { $0.id == player }),
           game.isFinished || (game.isPaused && info.isVIP) {
            session.showLayout(self.layout(for: info), to: player)
        } else {
            session.showLayout(layout, to: player)
        }
    }

    func playHaptic(_ style: HapticStyle, for player: PlayerID) {
        session.playHaptic(style, for: player)
    }

    func hostTime(of envelope: Envelope, from player: PlayerID) -> TimeInterval? {
        session.hostTime(of: envelope, from: player)
    }

    func setScores(_ scores: [PlayerID: Int]) {
        session.setScores(scores)
    }

    func play(_ sound: GameSound) {
        tones.play(sound)
    }

    func gameDidFinish() {
        if case .trivia(let game) = screen {
            session.recordFinishedGame(game.scores)
        }
        refreshLayouts()
    }
}
