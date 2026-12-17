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
        case playing(GameInfo, any PausableGame)

        var isLobby: Bool {
            if case .lobby = self { true } else { false }
        }
    }

    /// A choice on the setup screen and the leader's phone, e.g. "Topic: History".
    struct SetupChoice: Identifiable {
        let id: String
        let label: String
        let color: PlayerColor
        /// Choices with the same group share a row on the TV's setup screen.
        var group = 0
        /// Every value the setting can take, for the TV's dropdown. Empty for on/off switches,
        /// which stay one-press buttons. The leader's phone always cycles through `id`.
        var menu: [MenuItem] = []
    }

    /// One value in a setup dropdown on the TV. Its id goes to `applySetupChoice(_:)`.
    struct MenuItem: Identifiable {
        let id: String
        let label: String
        let isSelected: Bool
    }

    static let games = [TriviaGame.info, TriviaGame.buzzInfo, DrawingGame.info, FaceOffGame.info, SameBrainGame.info, MostLikelyGame.info, BluffGame.info, ScribbleChainGame.info, OddOneOutGame.info, TapFrenzyGame.info, EchoGame.info, HotPotatoGame.info, PachisiGame.info]
    /// Quick games with no setup choices and no content to load.
    static let minigameIDs: Set<String> = [TapFrenzyGame.info.id, EchoGame.info.id, HotPotatoGame.info.id]
    /// The party-prompt games and the content they play.
    static let promptGames: [String: PromptGameKind] = [
        FaceOffGame.info.id: .faceOff,
        SameBrainGame.info.id: .sameBrain,
        MostLikelyGame.info.id: .mostLikely,
    ]
    static let questionsPerGame = 10

    private(set) var screen: Screen = .lobby {
        didSet { updateMusic() }
    }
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
    /// Music: the lobby loop (lobby and game setup) and the board-game loop (Pachisi). Game
    /// sounds and timer ticks always play.
    /// Remembered on the TV; on by default.
    var musicOn = UserDefaults.standard.object(forKey: "musicOn") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(musicOn, forKey: "musicOn")
            updateMusic()
            refreshLeaderLayout()
        }
    }
    /// Timer ticks start when this many seconds are left.
    static let countdownTicks = 5

    /// Set when no trivia pack could be loaded from the app bundle.
    private(set) var contentProblem: String?
    /// Set when no word pack could be loaded from the app bundle.
    private(set) var wordsProblem: String?

    /// Who's playing: Family, After Dark or Kids. Picks the games the lobby offers and the
    /// content packs. Remembered on the TV, except After Dark: a fresh launch never starts
    /// there, so the morning after doesn't open on grown-up content in front of the kids.
    ///
    /// Only the TV can switch to After Dark, with the grown-up PIN (`unlockAfterDark(pin:)`);
    /// see `AfterDarkLock`. The TV's Crowd dropdown goes through `chooseCrowd(_:)`, the leader's
    /// phone through `cycleCrowd(fromPhone:)`.
    private(set) var crowd: Crowd = {
        let saved = Crowd(rawValue: UserDefaults.standard.string(forKey: "crowd") ?? "") ?? .family
        return saved == .afterDark ? .family : saved
    }() {
        didSet {
            UserDefaults.standard.set(crowd.rawValue, forKey: "crowd")
            // Topics that this crowd doesn't play fall back to the mix.
            if let saved = topic, !topics.contains(saved) { topic = nil }
            if let saved = wordTopic, !wordTopics.contains(saved) { wordTopic = nil }
            refreshLayouts()
        }
    }

    /// The grown-up PIN for After Dark, kept on the TV.
    let afterDarkLock = AfterDarkLock()
    /// Whether a grown-up has set up After Dark on this TV. Until then the Crowd dropdown only
    /// offers Family and Kids. Mirrors `afterDarkLock.isSetUp` so the lobby redraws.
    private(set) var afterDarkSetUp = AfterDarkLock().isSetUp

    /// What the TV's Crowd dropdown offers: Family, Kids, and After Dark once it's set up.
    var crowdChoices: [Crowd] { Crowd.menuChoices(afterDarkAvailable: afterDarkSetUp) }

    /// A pick from the TV's Crowd dropdown. Returns true when After Dark was picked (and isn't
    /// already on): the TV then asks for the PIN and calls `unlockAfterDark(pin:)`, and the
    /// crowd stays put meanwhile, also if the prompt is cancelled.
    func chooseCrowd(_ choice: Crowd) -> Bool {
        guard choice != crowd, crowdChoices.contains(choice) else { return false }
        if choice == .afterDark { return true }
        crowd = choice
        return false
    }

    /// The leader's phone: Crowd button cycles, skipping After Dark. Phones can leave After
    /// Dark but never switch to it; that takes the PIN, on the TV.
    func cycleCrowd(fromPhone: Bool) {
        let next = crowd.next(afterDarkAvailable: afterDarkSetUp && !fromPhone)
        if next != .afterDark { crowd = next }
    }

    /// Switches to After Dark if `pin` is right.
    func unlockAfterDark(pin: String) -> AfterDarkLock.Attempt {
        let attempt = afterDarkLock.check(pin)
        if attempt == .unlocked { crowd = .afterDark }
        return attempt
    }

    /// A grown-up passed the check and chose a PIN: After Dark is now offered, and on.
    func finishAfterDarkSetup(pin: String) {
        guard afterDarkLock.setPIN(pin) else { return }
        afterDarkSetUp = true
        crowd = .afterDark
    }

    /// A new PIN after the old one, or after a grown-up check (forgot it). Crowd unchanged.
    func changeAfterDarkPIN(to pin: String) {
        afterDarkLock.setPIN(pin)
        afterDarkSetUp = afterDarkLock.isSetUp
    }

    /// Turns After Dark off on this TV (after the PIN): forgets the PIN and hides it again.
    func removeAfterDark() {
        afterDarkLock.remove()
        afterDarkSetUp = false
        if crowd == .afterDark { crowd = .family }
    }

    /// Games the lobby offers for the current crowd.
    var games: [GameInfo] { Self.games.filter { $0.isOffered(for: crowd) } }

    /// The lobby's game rows: one per category that has games for this crowd.
    var gameRows: [GameRow] { GameCategory.rows(for: games) }

    /// Whether the room's player count fits `info`. Games that don't are greyed out on the
    /// picker but can still be opened (the setup screen says why it can't start). Everything
    /// fits in an empty room, and with Debug tools on.
    func fitsRoom(_ info: GameInfo) -> Bool {
        debugMode || connectedCount == 0 || info.fits(playerCount: connectedCount)
    }

    /// After Dark with kids in the room: the TV shows a heads-up.
    var hasKidsInAfterDark: Bool {
        crowd == .afterDark && session.players.contains { $0.isConnected && $0.kid }
    }

    /// Trivia topic for the next game; nil mixes every topic. Remembered on the TV.
    var topic: String? = UserDefaults.standard.string(forKey: "triviaTopic") {
        didSet { UserDefaults.standard.set(topic, forKey: "triviaTopic") }
    }
    var difficulty = TriviaDifficulty(rawValue: UserDefaults.standard.integer(forKey: "triviaDifficulty")) ?? .mixed {
        didSet { UserDefaults.standard.set(difficulty.rawValue, forKey: "triviaDifficulty") }
    }

    /// Drawing game settings, remembered on the TV. A nil topic mixes every word pack.
    var wordTopic: String? = UserDefaults.standard.string(forKey: "wordTopic") {
        didSet { UserDefaults.standard.set(wordTopic, forKey: "wordTopic") }
    }
    var wordDifficulty = TriviaDifficulty(rawValue: UserDefaults.standard.integer(forKey: "wordDifficulty")) ?? .mixed {
        didSet { UserDefaults.standard.set(wordDifficulty.rawValue, forKey: "wordDifficulty") }
    }
    /// Times each player draws in a game: 1–3.
    var drawRounds = max(1, min(3, UserDefaults.standard.integer(forKey: "drawRounds"))) {
        didSet { UserDefaults.standard.set(drawRounds, forKey: "drawRounds") }
    }

    /// Trivia read aloud: the TV speaks each question and its answers before the clock starts.
    /// Remembered separately for the Kids crowd (on by default, for kids who can't read yet)
    /// and the others (off by default).
    var readAloud: Bool {
        get { crowd == .kids ? readAloudForKids : readAloudForOthers }
        set {
            if crowd == .kids { readAloudForKids = newValue } else { readAloudForOthers = newValue }
        }
    }
    var readAloudForKids = UserDefaults.standard.object(forKey: "readAloudKids") as? Bool ?? true {
        didSet { UserDefaults.standard.set(readAloudForKids, forKey: "readAloudKids") }
    }
    var readAloudForOthers = UserDefaults.standard.object(forKey: "readAloud") as? Bool ?? false {
        didSet { UserDefaults.standard.set(readAloudForOthers, forKey: "readAloud") }
    }
    /// The narrator's voice (nil: the best one installed) and style. Remembered on the TV.
    var narratorVoice: String? = UserDefaults.standard.string(forKey: "narratorVoice") {
        didSet { UserDefaults.standard.set(narratorVoice, forKey: "narratorVoice") }
    }
    var narratorStyle = Narrator.Style(rawValue: UserDefaults.standard.string(forKey: "narratorStyle") ?? "") ?? .normal {
        didSet { UserDefaults.standard.set(narratorStyle.rawValue, forKey: "narratorStyle") }
    }

    /// Pachisi settings, remembered on the TV. Pieces each side races home: 1–4.
    var pachisiPieces = UserDefaults.standard.object(forKey: "pachisiPieces") as? Int ?? 2 {
        didSet { UserDefaults.standard.set(pachisiPieces, forKey: "pachisiPieces") }
    }
    /// 0 is automatic (everyone alone up to 4 players, then 4 teams); 2–4 forces that many teams.
    var pachisiTeams = UserDefaults.standard.integer(forKey: "pachisiTeams") {
        didSet { UserDefaults.standard.set(pachisiTeams, forKey: "pachisiTeams") }
    }
    /// Rolls that bring a piece out: "1 or 6" (default), "6" (classic), or any roll (quickest).
    var pachisiStart = UserDefaults.standard.string(forKey: "pachisiStart") ?? "1or6" {
        didSet { UserDefaults.standard.set(pachisiStart, forKey: "pachisiStart") }
    }

    /// "?" surprise squares on the Pachisi board. On by default.
    var pachisiSurprises = UserDefaults.standard.object(forKey: "pachisiSurprises") as? Bool ?? true {
        didSet { UserDefaults.standard.set(pachisiSurprises, forKey: "pachisiSurprises") }
    }

    /// Party-prompt settings, remembered on the TV. Face Off rounds: 1–3.
    var faceOffRounds = max(1, min(3, UserDefaults.standard.object(forKey: "faceOffRounds") as? Int ?? 2)) {
        didSet { UserDefaults.standard.set(faceOffRounds, forKey: "faceOffRounds") }
    }
    /// Prompts in a Same Brain game.
    var sameBrainCount = UserDefaults.standard.object(forKey: "sameBrainCount") as? Int ?? 8 {
        didSet { UserDefaults.standard.set(sameBrainCount, forKey: "sameBrainCount") }
    }
    /// Prompts in a Who's Most Likely game.
    var mostLikelyCount = UserDefaults.standard.object(forKey: "mostLikelyCount") as? Int ?? 10 {
        didSet { UserDefaults.standard.set(mostLikelyCount, forKey: "mostLikelyCount") }
    }
    static let sameBrainCounts = [5, 8, 12]
    /// Questions in a Bluff Stuff game.
    var bluffCount = UserDefaults.standard.object(forKey: "bluffCount") as? Int ?? 7 {
        didSet { UserDefaults.standard.set(bluffCount, forKey: "bluffCount") }
    }
    static let bluffCounts = [5, 7, 10]
    /// Odd One Out rounds, and minutes of questions per round.
    var oddRounds = UserDefaults.standard.object(forKey: "oddRounds") as? Int ?? 3 {
        didSet { UserDefaults.standard.set(oddRounds, forKey: "oddRounds") }
    }
    static let oddRoundChoices = [2, 3, 5]
    var oddMinutes = UserDefaults.standard.object(forKey: "oddMinutes") as? Int ?? 3 {
        didSet { UserDefaults.standard.set(oddMinutes, forKey: "oddMinutes") }
    }
    static let oddMinuteChoices = [2, 3, 4, 5]
    static let mostLikelyCounts = [5, 10, 15]

    let session: HostSession
    let buzzTest: BuzzTest

    @ObservationIgnored let tones = TonePlayer()
    @ObservationIgnored private let narrator = Narrator()
    /// The last trivia step read aloud ("<game>-q3", "<game>-r3"), so each is said once.
    @ObservationIgnored private var narratedStep: String?
    @ObservationIgnored private let botHub: LoopbackHub
    /// The browser controller's server, for the join link on the lobby.
    @ObservationIgnored let web: WebHostTransport?
    @ObservationIgnored private let packs: [TriviaPack]
    @ObservationIgnored private let wordPacks: [WordPack]
    @ObservationIgnored private let promptPacks: [PromptPack]
    @ObservationIgnored private let bluffPacks: [BluffPack]
    @ObservationIgnored private let placePacks: [PlacePack]
    /// Bluff Stuff questions asked recently, kept across launches.
    @ObservationIgnored private var recentBluffs = Set(UserDefaults.standard.stringArray(forKey: "recentBluffs") ?? []) {
        didSet { UserDefaults.standard.set(Array(recentBluffs), forKey: "recentBluffs") }
    }
    /// Party prompts used recently, kept across launches so the next session doesn't repeat them.
    @ObservationIgnored private var recentPrompts = Set(UserDefaults.standard.stringArray(forKey: "recentPrompts") ?? []) {
        didSet { UserDefaults.standard.set(Array(recentPrompts), forKey: "recentPrompts") }
    }
    /// Words drawn recently, kept across launches so the next session doesn't repeat them.
    @ObservationIgnored private var recentWords = Set(UserDefaults.standard.stringArray(forKey: "recentDrawingWords") ?? []) {
        didSet { UserDefaults.standard.set(Array(recentWords), forKey: "recentDrawingWords") }
    }
    /// Questions asked recently, kept across app launches so the next session doesn't repeat them.
    @ObservationIgnored private var recentQuestions = Set(UserDefaults.standard.stringArray(forKey: "recentTriviaQuestions") ?? []) {
        didSet { UserDefaults.standard.set(Array(recentQuestions), forKey: "recentTriviaQuestions") }
    }
    @ObservationIgnored private var tickTask: Task<Void, Never>?

    init(session: HostSession, botHub: LoopbackHub, web: WebHostTransport? = nil) {
        self.session = session
        self.botHub = botHub
        self.web = web
        buzzTest = BuzzTest(session: session, tones: tones)

        let triviaFolder = Bundle.main.resourceURL?.appendingPathComponent("Content/trivia")
        packs = triviaFolder.map(TriviaPack.loadAll(from:)) ?? []
        if packs.isEmpty { contentProblem = "No trivia questions found in the app." }

        let wordsFolder = Bundle.main.resourceURL?.appendingPathComponent("Content/words")
        wordPacks = wordsFolder.map(WordPack.loadAll(from:)) ?? []
        if wordPacks.isEmpty { wordsProblem = "No drawing words found in the app." }

        let promptsFolder = Bundle.main.resourceURL?.appendingPathComponent("Content/prompts")
        promptPacks = promptsFolder.map(PromptPack.loadAll(from:)) ?? []
        bluffPacks = Bundle.main.resourceURL.map { BluffPack.loadAll(from: $0.appendingPathComponent("Content/bluff")) } ?? []
        placePacks = Bundle.main.resourceURL.map { PlacePack.loadAll(from: $0.appendingPathComponent("Content/places")) } ?? []

        // Forget a saved topic whose pack is gone (needs every stored property set first).
        if let saved = topic, !topics.contains(saved) { topic = nil }
        if let saved = wordTopic, !wordTopics.contains(saved) { wordTopic = nil }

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
        // Kid mode and age bands change what a player's phone shows (word buttons, fewer answers).
        session.onPlayerOptionsChanged = { [weak self] id in
            guard let self, let player = self.session.players.first(where: { $0.id == id }), player.isConnected else { return }
            self.session.showLayout(self.layout(for: player), to: id)
        }
    }

    /// Every trivia topic in the bundled packs that the crowd plays.
    var topics: [String] { TriviaPack.topics(in: packs, crowd: crowd) }
    /// Every drawing word topic in the bundled packs that the crowd plays.
    var wordTopics: [String] { WordPack.topics(in: wordPacks, crowd: crowd) }

    private var mixName: String { crowd == .kids ? "All kids" : "Mix of everything" }
    var topicName: String { topic ?? mixName }
    var wordTopicName: String { wordTopic ?? mixName }

    /// Kids crowd: what the setup screen says instead of a difficulty.
    static let byAgeName = "Matched to each age"

    /// Whether any connected player is 4–6 (Echo flashes slower for them).
    private var hasYoungKids: Bool {
        session.players.contains { $0.isConnected && $0.band == .fourToSix }
    }

    private static func next(after current: String?, in topics: [String]) -> String? {
        let choices: [String?] = [nil] + topics
        let index = choices.firstIndex(where: { $0 == current }) ?? 0
        return choices[(index + 1) % choices.count]
    }

    private static func next(after current: Int, in values: [Int]) -> Int {
        let index = values.firstIndex(of: current) ?? -1
        return values[(index + 1) % values.count]
    }

    private static func next(after current: TriviaDifficulty) -> TriviaDifficulty {
        let all = TriviaDifficulty.allCases
        return all[((all.firstIndex(of: current) ?? 0) + 1) % all.count]
    }

    /// The settings a game offers before it starts, as buttons for the TV and the leader's phone.
    func setupChoices(for info: GameInfo) -> [SetupChoice] {
        if Self.minigameIDs.contains(info.id) { return [] }
        switch info.id {
        case FaceOffGame.info.id:
            return [.init(id: "cycleFaceOffRounds", label: Self.faceOffRoundsName(faceOffRounds), color: .orange,
                          menu: (1...3).map { Self.item("setFaceOffRounds", "\($0)", Self.faceOffRoundsName($0), $0 == faceOffRounds) })]
        case SameBrainGame.info.id:
            return [.init(id: "cycleSameBrainCount", label: "\(sameBrainCount) prompts", color: .orange,
                          menu: Self.sameBrainCounts.map { Self.item("setSameBrainCount", "\($0)", "\($0) prompts", $0 == sameBrainCount) })]
        case MostLikelyGame.info.id:
            return [.init(id: "cycleMostLikelyCount", label: "\(mostLikelyCount) prompts", color: .orange,
                          menu: Self.mostLikelyCounts.map { Self.item("setMostLikelyCount", "\($0)", "\($0) prompts", $0 == mostLikelyCount) })]
        case BluffGame.info.id:
            return [.init(id: "cycleBluffCount", label: "\(bluffCount) questions", color: .orange,
                          menu: Self.bluffCounts.map { Self.item("setBluffCount", "\($0)", "\($0) questions", $0 == bluffCount) })]
        case OddOneOutGame.info.id:
            return [
                .init(id: "cycleOddRounds", label: "\(oddRounds) rounds", color: .orange,
                      menu: Self.oddRoundChoices.map { Self.item("setOddRounds", "\($0)", "\($0) rounds", $0 == oddRounds) }),
                .init(id: "cycleOddMinutes", label: "\(oddMinutes) min of questions", color: .blue,
                      menu: Self.oddMinuteChoices.map { Self.item("setOddMinutes", "\($0)", "\($0) min of questions", $0 == oddMinutes) }),
            ]
        default:
            break
        }
        if info.id == PachisiGame.info.id {
            let teams = teamsName(pachisiTeams)
            return [
                .init(id: "cyclePieces", label: piecesName(pachisiPieces), color: .blue,
                      menu: (1...4).map { Self.item("setPieces", "\($0)", piecesName($0), $0 == pachisiPieces) }),
                .init(id: "cycleTeams", label: teams, color: .purple,
                      menu: [0, 2, 3, 4].map { Self.item("setTeams", "\($0)", teamsName($0), $0 == pachisiTeams) }),
                .init(id: "cycleStart", label: pachisiStartName, color: .orange,
                      menu: ["1or6", "6", "any"].map { Self.item("setStart", $0, Self.startRuleName($0), $0 == pachisiStart) }),
                .init(id: "cycleSurprises", label: pachisiSurprises ? "? squares: on" : "? squares: off", color: .pink),
            ]
        }
        if info.id == DrawingGame.info.id {
            let rounds = SetupChoice(id: "cycleRounds", label: Self.roundsName(drawRounds), color: .orange,
                                     menu: (1...3).map { Self.item("setRounds", "\($0)", Self.roundsName($0), $0 == drawRounds) })
            let topicChoice = SetupChoice(id: "cycleWordTopic", label: "Words: \(wordTopicName)", color: .blue,
                                          menu: topicMenu("setWordTopic", topics: wordTopics, current: wordTopic))
            // Kids crowd: each drawer gets words for their age, so no difficulty to pick.
            if crowd == .kids {
                return (wordTopics.count > 1 ? [topicChoice] : []) + [rounds]
            }
            return [
                topicChoice,
                .init(id: "cycleWordDifficulty", label: "Difficulty: \(wordDifficulty.name)", color: .purple,
                      menu: Self.difficultyMenu("setWordDifficulty", current: wordDifficulty)),
                rounds,
            ]
        }
        let topicChoice = SetupChoice(id: "cycleTopic", label: "Topic: \(topicName)", color: .blue,
                                      menu: topicMenu("setTopic", topics: topics, current: topic))
        // Kids crowd: questions take turns between the ages in the room, so no difficulty.
        if crowd == .kids {
            return (topics.count > 1 ? [topicChoice] : []) + narrationChoices
        }
        return [
            topicChoice,
            .init(id: "cycleDifficulty", label: "Difficulty: \(difficulty.name)", color: .purple,
                  menu: Self.difficultyMenu("setDifficulty", current: difficulty)),
        ] + narrationChoices
    }

    /// Trivia's read-aloud switch, plus voice and style while it's on. Hidden when the TV has
    /// no English voice.
    private var narrationChoices: [SetupChoice] {
        guard narrator.isAvailable else { return [] }
        var choices = [SetupChoice(id: "cycleReadAloud", label: readAloud ? "Read aloud: on" : "Read aloud: off", color: .teal, group: 1)]
        if readAloud {
            if Narrator.voices.count > 1, let voice = Narrator.voice(for: narratorVoice) {
                choices.append(.init(id: "cycleVoice", label: "Voice: \(voice.name)", color: .pink, group: 1,
                                     menu: Narrator.voices.map { Self.item("setVoice", $0.identifier, $0.name, $0 == voice) }))
            }
            choices.append(.init(id: "cycleVoiceStyle", label: "Style: \(narratorStyle.name)", color: .orange, group: 1,
                                 menu: Narrator.Style.allCases.map { Self.item("setVoiceStyle", $0.rawValue, $0.name, $0 == narratorStyle) }))
        }
        return choices
    }

    /// Lets the room hear the voice after picking it.
    private func previewVoice() {
        let name = Narrator.voice(for: narratorVoice)?.name.split(separator: " ").first.map(String.init) ?? "your host"
        narrator.speak("Hi, I'm \(name)! Let's play trivia!", voice: narratorVoice, style: narratorStyle)
    }

    /// How to get a natural-sounding voice, shown on trivia's setup screen while read aloud is
    /// on and the Apple TV only has its small built-in voices.
    func voiceTip(for info: GameInfo) -> String? {
        guard info.id == TriviaGame.info.id, readAloud, Narrator.onlyBasicVoices else { return nil }
        return "For a more natural voice: on the Apple TV go to Settings > Accessibility > VoiceOver > Voice, download an English voice marked Enhanced or Premium, then reopen Ruckus Room. VoiceOver can stay off."
    }

    /// How the game fits the ages in the room, for the setup screen (Kids crowd only).
    func ageNote(for info: GameInfo) -> String? {
        guard crowd == .kids else { return nil }
        switch info.id {
        case TriviaGame.info.id: return "Questions take turns between the ages in the room. Pick your age on your phone."
        case DrawingGame.info.id: return "Everyone draws words picked for their age. Pick your age on your phone."
        default:
            let helpsKids = Self.minigameIDs.contains(info.id) && session.players.contains { $0.isConnected && $0.kid }
            return helpsKids ? "Younger players get a little head start." : nil
        }
    }

    // MARK: Setup dropdowns

    /// A dropdown value: its id is "<key>:<value>", read back by `applyMenuItem(_:)`.
    private static func item(_ key: String, _ value: String, _ label: String, _ isSelected: Bool) -> MenuItem {
        MenuItem(id: "\(key):\(value)", label: label, isSelected: isSelected)
    }

    /// The mix first, then every topic. The mix's value is empty.
    private func topicMenu(_ key: String, topics: [String], current: String?) -> [MenuItem] {
        [Self.item(key, "", mixName, current == nil)] + topics.map { Self.item(key, $0, $0, $0 == current) }
    }

    private static func difficultyMenu(_ key: String, current: TriviaDifficulty) -> [MenuItem] {
        TriviaDifficulty.allCases.map { item(key, "\($0.rawValue)", $0.name, $0 == current) }
    }

    private static func roundsName(_ rounds: Int) -> String {
        rounds == 1 ? "Everyone draws once" : "Everyone draws \(rounds) times"
    }

    private static func faceOffRoundsName(_ rounds: Int) -> String {
        switch rounds {
        case 1: "1 round"
        default: "\(rounds) rounds (last one doubles)"
        }
    }

    private func piecesName(_ pieces: Int) -> String {
        pieces == 1 ? "1 piece each" : "\(pieces) pieces each"
    }

    /// Pachisi teams in the dropdown. 0 is automatic: off up to 4 players, 4 teams above.
    private func teamsName(_ teams: Int) -> String {
        teams == 0 ? (connectedCount <= 4 ? "Teams: off" : "Teams: 4 (auto)") : "Teams: \(teams)"
    }

    /// Applies a value picked from a TV dropdown. False if `id` isn't one.
    private func applyMenuItem(_ id: String) -> Bool {
        guard let colon = id.firstIndex(of: ":") else { return false }
        let key = String(id[..<colon])
        let value = String(id[id.index(after: colon)...])
        switch key {
        case "setTopic":
            topic = topics.contains(value) ? value : nil
        case "setWordTopic":
            wordTopic = wordTopics.contains(value) ? value : nil
        case "setDifficulty":
            if let picked = Int(value).flatMap(TriviaDifficulty.init(rawValue:)) { difficulty = picked }
        case "setWordDifficulty":
            if let picked = Int(value).flatMap(TriviaDifficulty.init(rawValue:)) { wordDifficulty = picked }
        case "setRounds":
            if let picked = Int(value), (1...3).contains(picked) { drawRounds = picked }
        case "setBluffCount":
            if let picked = Int(value), Self.bluffCounts.contains(picked) { bluffCount = picked }
        case "setOddRounds":
            if let picked = Int(value), Self.oddRoundChoices.contains(picked) { oddRounds = picked }
        case "setOddMinutes":
            if let picked = Int(value), Self.oddMinuteChoices.contains(picked) { oddMinutes = picked }
        case "setFaceOffRounds":
            if let picked = Int(value), (1...3).contains(picked) { faceOffRounds = picked }
        case "setSameBrainCount":
            if let picked = Int(value), Self.sameBrainCounts.contains(picked) { sameBrainCount = picked }
        case "setMostLikelyCount":
            if let picked = Int(value), Self.mostLikelyCounts.contains(picked) { mostLikelyCount = picked }
        case "setPieces":
            if let picked = Int(value), (1...4).contains(picked) { pachisiPieces = picked }
        case "setTeams":
            if let picked = Int(value), [0, 2, 3, 4].contains(picked) { pachisiTeams = picked }
        case "setStart":
            if ["1or6", "6", "any"].contains(value) { pachisiStart = value }
        case "setVoice":
            guard Narrator.voices.contains(where: { $0.identifier == value }) else { return true }
            narratorVoice = value
            previewVoice()
        case "setVoiceStyle":
            guard let picked = Narrator.Style(rawValue: value) else { return true }
            narratorStyle = picked
            previewVoice()
        default:
            return false
        }
        return true
    }

    /// Applies a setup choice: a press on the TV or the leader's phone (cycles to the next
    /// value), or a value picked from a TV dropdown.
    func applySetupChoice(_ id: String) {
        if applyMenuItem(id) {
            refreshLeaderLayout()
            return
        }
        switch id {
        case "cycleTopic": topic = Self.next(after: topic, in: topics)
        case "cycleDifficulty": difficulty = Self.next(after: difficulty)
        case "cycleWordTopic": wordTopic = Self.next(after: wordTopic, in: wordTopics)
        case "cycleWordDifficulty": wordDifficulty = Self.next(after: wordDifficulty)
        case "cycleRounds": drawRounds = drawRounds % 3 + 1
        case "cycleBluffCount": bluffCount = Self.next(after: bluffCount, in: Self.bluffCounts)
        case "cycleOddRounds": oddRounds = Self.next(after: oddRounds, in: Self.oddRoundChoices)
        case "cycleOddMinutes": oddMinutes = Self.next(after: oddMinutes, in: Self.oddMinuteChoices)
        case "cycleFaceOffRounds": faceOffRounds = faceOffRounds % 3 + 1
        case "cycleSameBrainCount": sameBrainCount = Self.next(after: sameBrainCount, in: Self.sameBrainCounts)
        case "cycleMostLikelyCount": mostLikelyCount = Self.next(after: mostLikelyCount, in: Self.mostLikelyCounts)
        case "cyclePieces": pachisiPieces = pachisiPieces % 4 + 1
        case "cycleTeams": pachisiTeams = [0: 2, 2: 3, 3: 4][pachisiTeams] ?? 0
        case "cycleSurprises": pachisiSurprises.toggle()
        case "cycleStart": pachisiStart = ["1or6": "6", "6": "any"][pachisiStart] ?? "1or6"
        case "cycleReadAloud":
            readAloud.toggle()
            if readAloud { previewVoice() } else { narrator.stop() }
        case "cycleVoice":
            let voices = Narrator.voices
            let index = voices.firstIndex { $0 == Narrator.voice(for: narratorVoice) } ?? 0
            narratorVoice = voices.isEmpty ? nil : voices[(index + 1) % voices.count].identifier
            previewVoice()
        case "cycleVoiceStyle":
            narratorStyle = narratorStyle.next
            previewVoice()
        default: return
        }
        refreshLeaderLayout()
    }

    var pachisiStartName: String { Self.startRuleName(pachisiStart) }

    private static func startRuleName(_ rule: String) -> String {
        switch rule {
        case "6": "Come out on a 6"
        case "any": "Come out on any roll"
        default: "Come out on 1 or 6"
        }
    }

    private var pachisiEnterRolls: Set<Int> {
        switch pachisiStart {
        case "6": [6]
        case "any": Set(1...6)
        default: [1, 6]
        }
    }

    var leader: Player? { session.players.first(where: \.isVIP) }
    var connectedCount: Int { session.players.filter(\.isConnected).count }

    /// The address phones open to play in the browser, e.g. "http://192.168.1.23:8080/".
    /// Nil when the TV isn't on a local network (then the lobby shows the app invite only).
    var webJoinLink: String? { web?.joinURL?.absoluteString }

    /// Why a game can't be played at all (its content is missing), if so.
    func problem(for info: GameInfo) -> String? {
        if Self.minigameIDs.contains(info.id) { return nil }
        if let kind = Self.promptGames[info.id] {
            let crowd = self.crowd == .kids ? Crowd.family : self.crowd
            let found = promptPacks.contains { $0.game == kind && crowd.allows($0.rating) && $0.rating != .kids }
            return found ? nil : "No \(info.name) prompts found in the app."
        }
        let playCrowd = crowd == .kids ? Crowd.family : crowd
        switch info.id {
        case BluffGame.info.id:
            return bluffPacks.contains { playCrowd.allows($0.rating) } ? nil : "No Bluff Stuff questions found in the app."
        case OddOneOutGame.info.id:
            return PlacePack.pools(in: placePacks, crowd: playCrowd).tame.isEmpty ? "No Odd One Out places found in the app." : nil
        case ScribbleChainGame.info.id:
            return wordsProblem
        default:
            break
        }
        switch info.id {
        case DrawingGame.info.id: return wordsProblem
        case PachisiGame.info.id: return nil
        default: return contentProblem
        }
    }

    func canStart(_ info: GameInfo) -> Bool {
        problem(for: info) == nil && connectedCount >= info.minPlayers
    }

    /// Connected players (not the leader) who haven't tapped "I'm ready!" yet.
    var playersNotReady: [Player] { session.playersNotReady }

    /// True while the leader's phone asks "Start without …?" after they tapped "Start anyway".
    private(set) var confirmingStartAnyway = false

    /// The player who paused the game from their phone, or nil when it was paused on the TV
    /// (or isn't paused). Only they, the TV remote, or the leader (if they're gone) can resume,
    /// so nobody can keep un-pausing someone else's pause.
    private(set) var pausedBy: PlayerID?

    /// "Sam" while Sam's pause holds the game.
    var pauserName: String? {
        guard let pausedBy, activeGame?.isManuallyPaused == true else { return nil }
        return session.players.first { $0.id == pausedBy }?.name
    }

    /// Whether this player may resume the game from their phone: whoever paused it, or the
    /// leader when it was paused on the TV or the player who paused it has dropped or left.
    func canResume(_ player: Player) -> Bool {
        guard let game = activeGame, game.isManuallyPaused, !game.isFinished else { return false }
        if pausedBy == player.id { return true }
        guard player.isVIP else { return false }
        guard let pausedBy else { return true }
        return session.players.first { $0.id == pausedBy }?.isConnected != true
    }

    /// "Sam", "Sam and Ana", "Sam, Ana and Lee", or "5 players" for a long list.
    var notReadyNames: String {
        let names = playersNotReady.map(\.name)
        if names.count > 3 { return "\(names.count) players" }
        return ListFormatter.localizedString(byJoining: names)
    }

    /// The game on screen, if one is running or showing results.
    var activeGame: (any PausableGame)? {
        if case .playing(_, let game) = screen { game } else { nil }
    }

    // MARK: Actions (Siri Remote or the leader's phone)

    func choose(_ info: GameInfo) {
        stopTicking()
        session.clearReady()
        confirmingStartAnyway = false
        screen = .setup(info)
        refreshLayouts()
    }

    /// Starts the game once everyone is ready. Does nothing while anyone still has to ready up.
    func startGame() {
        guard case .setup(let info) = screen, canStart(info), playersNotReady.isEmpty else { return }
        start(info)
    }

    /// The leader starts without waiting for everyone (after confirming), so one player who
    /// wandered off can't hold up the whole room. Players who weren't ready still play.
    func startAnyway() {
        guard case .setup(let info) = screen, canStart(info) else { return }
        start(info)
    }

    /// Back to the ready-up screen for the same game (same settings), so everyone readies up again.
    func playAgain() {
        guard case .playing(let info, let game) = screen, game.isFinished else { return }
        choose(info)
    }

    func backToLobby() {
        stopTicking()
        session.clearReady()
        confirmingStartAnyway = false
        screen = .lobby
        refreshLayouts()
    }

    /// Play/Pause on the remote, and the pause menu's Resume. The remote can always resume,
    /// whoever paused.
    func togglePause() {
        guard let game = activeGame, !game.isFinished else { return }
        setManualPause(!game.isManuallyPaused, by: nil)
    }

    /// Menu on the remote opens the pause menu. If a player already paused, it stays theirs.
    func pause() {
        guard let game = activeGame, !game.isFinished, !game.isManuallyPaused else { return }
        setManualPause(true, by: nil)
    }

    /// The Pause button on any player's phone. Does nothing if the game is already paused
    /// by someone (so a second player can't take over the pause).
    func pause(by player: PlayerID) {
        guard let game = activeGame, !game.isFinished, !game.isManuallyPaused,
              session.players.contains(where: { $0.id == player && $0.isConnected }) else { return }
        setManualPause(true, by: player)
    }

    /// Records who paused before the game re-sends everyone's layout, so phones show the name.
    private func setManualPause(_ paused: Bool, by player: PlayerID?) {
        guard let game = activeGame else { return }
        pausedBy = paused ? player : nil
        let wasPaused = game.isPaused
        game.setPaused(paused, now: MonotonicClock.now())
        // The game re-sends everyone's layout when its clock stops or starts. A pause on top of
        // a dropped-player wait doesn't change the clock, so send the new screens here.
        if game.isPaused == wasPaused { refreshLayouts() }
    }

    func skipWaiting() {
        activeGame?.skipWaiting(now: MonotonicClock.now())
    }

    /// The pause menu's "Skip question" / "Skip turn".
    func skipStep() {
        guard let game = activeGame else { return }
        pausedBy = nil
        game.setPaused(false, now: MonotonicClock.now())
        game.skip(now: MonotonicClock.now())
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

    /// The TV remote's "Remove player" (e.g. someone who joined in the browser, then in the app).
    /// Bots just leave.
    func removePlayer(_ id: PlayerID) {
        if let index = bots.firstIndex(where: { $0.session.playerID == id }) {
            bots.remove(at: index).leave()
            return
        }
        session.kick(id, message: "The TV removed you from the game.")
    }

    // MARK: Game flow

    private func start(_ info: GameInfo) {
        confirmingStartAnyway = false
        if info.id == DrawingGame.info.id {
            startDrawing(info)
            return
        }
        if info.id == PachisiGame.info.id {
            startPachisi(info)
            return
        }
        if let kind = Self.promptGames[info.id] {
            startPromptGame(info, kind: kind)
            return
        }
        if [BluffGame.info.id, ScribbleChainGame.info.id, OddOneOutGame.info.id].contains(info.id) {
            startWave3Game(info)
            return
        }
        if Self.minigameIDs.contains(info.id) {
            let game: any PausableGame = switch info.id {
            case TapFrenzyGame.info.id: TapFrenzyGame(context: self)
            // Slower flashes and more time to tap them back when 4–6 year-olds are playing.
            case EchoGame.info.id: EchoGame(
                settings: hasYoungKids ? .init(stepTime: 1.1, inputTimePerStep: 1.6) : .init(),
                context: self
            )
            default: HotPotatoGame(context: self)
            }
            session.clearReady()
            screen = .playing(info, game)
            game.start(now: MonotonicClock.now())
            startTicking(game)
            return
        }
        var rng = SeededGenerator()
        let topicPacks = packs.filter { $0.isPlayed(for: topic, crowd: crowd) }
        let allKeys = Set(topicPacks.flatMap { pack in pack.questions.map { "\(pack.id)/\($0.id)" } })
        // Once nearly everything in this topic has been asked, start its rotation over.
        if allKeys.subtracting(recentQuestions).count < Self.questionsPerGame {
            recentQuestions.subtract(allKeys)
        }
        let questions = crowd == .kids
            // One question per age band in turn, labeled "Ages 4–6" etc. on the TV.
            ? PreparedQuestion.pickTakingTurns(
                levels: AgeBand.kidsLevels(for: session.players.filter(\.isConnected)),
                from: packs,
                count: Self.questionsPerGame,
                topic: topic,
                crowd: .kids,
                avoiding: recentQuestions,
                using: &rng
            )
            : PreparedQuestion.pick(
                from: packs,
                count: Self.questionsPerGame,
                topic: topic,
                crowd: crowd,
                difficulty: difficulty,
                avoiding: recentQuestions,
                using: &rng
            )
        guard !questions.isEmpty else { return }
        recentQuestions.formUnion(questions.map(\.key))

        let mode: TriviaGame.Mode = info.id == TriviaGame.buzzInfo.id ? .buzzIn : .everyone
        let game = TriviaGame(
            settings: .init(
                mode: mode,
                questionCount: Self.questionsPerGame,
                subtitle: "\(topicName) · \(crowd == .kids ? Self.byAgeName : difficulty.name)",
                readAloud: readAloud && narrator.isAvailable
            ),
            questions: questions,
            context: self
        )
        session.clearReady()
        screen = .playing(info, game)
        game.start(now: MonotonicClock.now())
        startTicking(game)
    }

    private func startDrawing(_ info: GameInfo) {
        var rng = SeededGenerator()
        let turns = connectedCount * drawRounds
        let needed = turns * 3
        let topicPacks = wordPacks.filter { $0.isPlayed(for: wordTopic, crowd: crowd) }
        let byAge = crowd == .kids
        let allKeys = Set(topicPacks.flatMap { pack in pack.words.map { "\(pack.id)/\($0.word)" } })
        // Once nearly every word in this topic has been offered, start its rotation over.
        if allKeys.subtracting(recentWords).count < needed {
            recentWords.subtract(allKeys)
        }
        // Kids crowd: a bigger pool of every age's words, so each drawer can be offered
        // words for their own age band.
        let words = PreparedWord.pick(
            from: wordPacks,
            count: byAge ? needed * 2 : needed,
            topic: wordTopic,
            crowd: crowd,
            difficulty: byAge ? .mixed : wordDifficulty,
            avoiding: recentWords,
            using: &rng
        )
        guard !words.isEmpty else { return }
        recentWords.formUnion(words.map(\.key))

        let game = DrawingGame(
            settings: .init(
                rounds: drawRounds,
                subtitle: "\(wordTopicName) · \(byAge ? Self.byAgeName : wordDifficulty.name)",
                wordsByAge: byAge,
                // Mixed topics show each word's topic; the Kids crowd's packs are all "Kids".
                showsWordTopic: wordTopic == nil && crowd != .kids
            ),
            words: words,
            context: self,
            rng: rng
        )
        session.clearReady()
        screen = .playing(info, game)
        game.start(now: MonotonicClock.now())
        startTicking(game)
    }

    private func startPromptGame(_ info: GameInfo, kind: PromptGameKind) {
        var rng = SeededGenerator()
        let needed = switch kind {
        case .faceOff: FaceOffGame.promptsNeeded(players: max(connectedCount, 2), rounds: faceOffRounds)
        case .sameBrain: sameBrainCount
        case .mostLikely: mostLikelyCount
        }
        let playCrowd = crowd == .kids ? Crowd.family : crowd
        let allKeys = Set(promptPacks.filter { $0.game == kind && playCrowd.allows($0.rating) }.flatMap { pack in
            pack.prompts.indices.map { "\(pack.id)/\($0)" }
        })
        // Once nearly every prompt has been played, start the rotation over.
        if allKeys.subtracting(recentPrompts).count < needed {
            recentPrompts.subtract(allKeys)
        }
        let prompts = PreparedPrompt.pick(from: promptPacks, game: kind, count: needed, crowd: playCrowd, avoiding: recentPrompts, using: &rng)
        guard !prompts.isEmpty else { return }
        recentPrompts.formUnion(prompts.map(\.key))
        let subtitle = playCrowd == .afterDark ? Crowd.afterDark.name : nil
        let game: any PausableGame = switch kind {
        case .faceOff:
            FaceOffGame(settings: .init(rounds: faceOffRounds, subtitle: subtitle), prompts: prompts, context: self, rng: rng)
        case .sameBrain:
            SameBrainGame(settings: .init(promptCount: sameBrainCount, subtitle: subtitle), prompts: prompts, context: self)
        case .mostLikely:
            MostLikelyGame(settings: .init(promptCount: mostLikelyCount, subtitle: subtitle), prompts: prompts, context: self)
        }
        session.clearReady()
        screen = .playing(info, game)
        game.start(now: MonotonicClock.now())
        startTicking(game)
    }

    /// Bluff Stuff, Scribble Chain and Odd One Out.
    private func startWave3Game(_ info: GameInfo) {
        var rng = SeededGenerator()
        let playCrowd = crowd == .kids ? Crowd.family : crowd
        let subtitle = playCrowd == .afterDark ? Crowd.afterDark.name : nil
        let game: any PausableGame
        switch info.id {
        case BluffGame.info.id:
            let allKeys = Set(bluffPacks.filter { playCrowd.allows($0.rating) }.flatMap { pack in pack.questions.indices.map { "\(pack.id)/\($0)" } })
            if allKeys.subtracting(recentBluffs).count < bluffCount { recentBluffs.subtract(allKeys) }
            let questions = PreparedBluff.pick(from: bluffPacks, count: bluffCount, crowd: playCrowd, avoiding: recentBluffs, using: &rng)
            guard !questions.isEmpty else { return }
            recentBluffs.formUnion(questions.map(\.key))
            game = BluffGame(settings: .init(questionCount: bluffCount, subtitle: subtitle), questions: questions, context: self, rng: rng)
        case ScribbleChainGame.info.id:
            let topicPacks = wordPacks.filter { $0.isPlayed(for: nil, crowd: playCrowd) }
            let allKeys = Set(topicPacks.flatMap { pack in pack.words.map { "\(pack.id)/\($0.word)" } })
            if allKeys.subtracting(recentWords).count < connectedCount { recentWords.subtract(allKeys) }
            let words = PreparedWord.pick(from: wordPacks, count: max(connectedCount, 1), crowd: playCrowd, avoiding: recentWords, using: &rng)
            guard !words.isEmpty else { return }
            recentWords.formUnion(words.map(\.key))
            game = ScribbleChainGame(settings: .init(subtitle: subtitle), words: words, context: self)
        default:
            let pools = PlacePack.pools(in: placePacks, crowd: playCrowd)
            guard !pools.tame.isEmpty else { return }
            game = OddOneOutGame(
                settings: .init(rounds: oddRounds, questionTime: TimeInterval(oddMinutes * 60), subtitle: subtitle),
                spicyPlaces: pools.spicy,
                places: pools.tame,
                context: self,
                rng: rng
            )
        }
        session.clearReady()
        screen = .playing(info, game)
        game.start(now: MonotonicClock.now())
        startTicking(game)
    }

    private func startPachisi(_ info: GameInfo) {
        let pieces = pachisiPieces == 1 ? "1 piece each" : "\(pachisiPieces) pieces each"
        let game = PachisiGame(
            settings: .init(
                piecesPerSide: pachisiPieces,
                enterRolls: pachisiEnterRolls,
                teamCount: pachisiTeams == 0 ? nil : pachisiTeams,
                surprises: pachisiSurprises,
                subtitle: "\(pieces) · \(pachisiStartName)"
            ),
            context: self
        )
        session.clearReady()
        screen = .playing(info, game)
        game.start(now: MonotonicClock.now())
        startTicking(game)
    }

    private func startTicking(_ game: any PausableGame) {
        stopTicking()
        tickTask = Task { [weak self, weak game] in
            var lastPauseState = ""
            var lastCountdown: Int?
            while !Task.isCancelled, let game, !game.isFinished {
                game.tick(now: MonotonicClock.now())
                if let trivia = game as? TriviaGame { self?.narrate(trivia) }
                // Tick once a second over the last few seconds of a timer.
                let countdown = game.isPaused ? nil : game.countdownTimeLeft.map { Int($0.rounded(.up)) }
                if let countdown, countdown != lastCountdown, (1...Self.countdownTicks).contains(countdown) {
                    self?.play(.countdown(secondsLeft: countdown))
                }
                lastCountdown = countdown
                // The leader's pause menu depends on who we're waiting for (and whether the
                // player who paused is still here): keep it current.
                let pauseState = Self.pauseState(of: game) + (self?.pauserState ?? "")
                if pauseState != lastPauseState {
                    lastPauseState = pauseState
                    self?.refreshLeaderLayout()
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// Who paused, and whether they're still connected.
    private var pauserState: String {
        guard let pausedBy else { return "" }
        let connected = session.players.first { $0.id == pausedBy }?.isConnected == true
        return " \(pausedBy.rawValue) \(connected)"
    }

    private static func pauseState(of game: any PausableGame) -> String {
        "\(game.isPaused) \(game.isManuallyPaused) \(game.isPaused ? game.skipLabel ?? "" : "") \(game.waitingFor.map(\.rawValue).sorted())"
    }

    /// Sends the leader their controls again. Also called when people join or leave the
    /// lobby, since the leader's game list greys out games that don't fit the player count.
    func refreshLeaderLayout() {
        guard let leader, leader.isConnected else { return }
        session.showLayout(layout(for: leader), to: leader.id)
    }

    /// Music plays in the lobby and on a game's setup screen, and fades out when a game starts.
    /// Also called when the app comes back from the background.
    /// Board games get their own livelier loop while they're being played.
    func updateMusic() {
        let track: TonePlayer.MusicTrack? = switch screen {
        case .lobby, .setup: .lobby
        case .playing(_, let game as PachisiGame) where !game.isFinished: .boardGame
        case .playing: nil
        }
        tones.setMusic(musicOn ? track : nil)
    }

    private func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
        narrator.stop()
        narratedStep = nil
        pausedBy = nil
    }

    /// Read aloud: speaks each question as it comes up (the answer clock starts when it's
    /// done), then the right answer at the reveal. Follows the game's pause.
    private func narrate(_ game: TriviaGame) {
        guard game.settings.readAloud else { return }
        narrator.setPaused(game.isPaused)
        guard !game.isPaused, let question = game.currentQuestion else { return }
        let gameID = ObjectIdentifier(game).hashValue
        switch game.phase {
        case .question where game.isReading:
            let step = "\(gameID)-q\(game.questionIndex)"
            guard step != narratedStep else { return }
            narratedStep = step
            let spoke = narrator.speak(TriviaGame.spokenParts(for: question), voice: narratorVoice, style: narratorStyle, delay: 0.3) { [weak game] in
                game?.finishReading(now: MonotonicClock.now())
            }
            if !spoke { game.finishReading(now: MonotonicClock.now()) }
        case .reveal:
            let step = "\(gameID)-r\(game.questionIndex)"
            guard step != narratedStep else { return }
            narratedStep = step
            // A beat after the reveal sound.
            narrator.speak(TriviaGame.spokenAnswer(for: question), voice: narratorVoice, style: narratorStyle, delay: 0.7)
        default:
            break
        }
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
               let info = games.first(where: { "game-\($0.id)" == buttonID }) {
                choose(info)
            } else if isLeader, buttonID == "cycleCrowd" {
                cycleCrowd(fromPhone: true)
            } else if isLeader, buttonID == "toggleMusic" {
                musicOn.toggle()
            } else if isLeader, buttonID == "addBot", debugMode {
                addBot()
            } else if debugMode {
                buzzTest.handle(envelope, from: player)
            }

        case .setup:
            switch buttonID {
            case "start" where isLeader: startGame()
            case "startAnyway" where isLeader:
                confirmingStartAnyway = true
                refreshLeaderLayout()
            case "confirmStart" where isLeader:
                // Everyone may have readied up meanwhile; either way, start.
                startAnyway()
            case "cancelStart" where isLeader:
                confirmingStartAnyway = false
                refreshLeaderLayout()
            case let id? where isLeader && id.hasPrefix("cycle"): applySetupChoice(id)
            case "lobby" where isLeader: backToLobby()
            case "ready", "unready":
                session.setReady(buttonID == "ready", for: player)
                if let updated = session.players.first(where: { $0.id == player }) {
                    session.showLayout(layout(for: updated), to: player)
                }
                refreshLeaderLayout()
            default: break
            }

        case .playing(_, let game):
            if buttonID == ControllerLayout.pauseButtonID {
                pause(by: player)
            } else if game.isPaused, !game.isFinished, let buttonID {
                let info = session.players.first { $0.id == player }
                switch buttonID {
                case "resume":
                    if let info, canResume(info) { setManualPause(false, by: nil) }
                case "skipWaiting" where isLeader: skipWaiting()
                case "skipStep" where isLeader: skipStep()
                case "skipQuestion" where isLeader: skipStep()
                case "endGame" where isLeader: backToLobby()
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
            // Grouped under the same headings as the TV's rows.
            var options = gameRows.flatMap { row in
                row.games.map { info in
                    ControllerLayout.Option(
                        id: "game-\(info.id)",
                        label: fitsRoom(info) ? info.name : "\(info.name) (\(info.playerRange))",
                        color: .green,
                        section: row.category.name,
                        dimmed: fitsRoom(info) ? nil : true
                    )
                }
            }
            options.append(.init(id: "cycleCrowd", label: "Crowd: \(crowd.name)", color: .purple, section: "Room"))
            options.append(.init(id: "toggleMusic", label: musicOn ? "Music: on" : "Music: off", section: "Room"))
            if debugMode {
                options.append(.init(id: "buzz", label: "Test my buzzer", color: player.color))
                if session.players.count < HostSession.maxPlayers {
                    options.append(.init(id: "addBot", label: "Add a bot"))
                }
            }
            return ControllerLayout(id: "lobby-leader-\(debugMode)-\(musicOn)-\(crowd.rawValue)", content: .buttons(.init(
                prompt: "You're the leader. Pick a game:",
                options: options
            )), showsScoreboard: true)

        case .setup(let info):
            if player.isVIP {
                let others = session.players.filter { !$0.isVIP && $0.isConnected }
                let notReady = playersNotReady
                let everyoneReady = notReady.isEmpty
                if canStart(info), confirmingStartAnyway, !everyoneReady {
                    return ControllerLayout(id: "setup-confirm-\(notReady.map(\.id.rawValue).sorted().joined())", content: .buttons(.init(
                        prompt: "Start without waiting for \(notReadyNames)? They'll still play.",
                        options: [
                            .init(id: "confirmStart", label: "Yes, start now", color: .orange),
                            .init(id: "cancelStart", label: "Wait for them"),
                        ]
                    )))
                }
                let prompt: String
                if !canStart(info) {
                    prompt = problem(for: info) ?? "\(info.name) needs at least \(info.minPlayers) players."
                } else if others.isEmpty {
                    prompt = "\(info.name)\nStart when you're ready."
                } else if everyoneReady {
                    prompt = "\(info.name)\nEveryone's ready!"
                } else {
                    prompt = "\(info.name)\n\(others.count - notReady.count) of \(others.count) ready. Waiting for \(notReadyNames)."
                }
                let choices = setupChoices(for: info)
                let startOption: ControllerLayout.Option = everyoneReady
                    ? .init(id: "start", label: "Start \(info.name)", color: .green)
                    : .init(id: "startAnyway", label: "Start anyway", color: .orange)
                let options: [ControllerLayout.Option] = [startOption]
                    + choices.map { ControllerLayout.Option(id: $0.id, label: $0.label, color: $0.color) }
                    + [.init(id: "lobby", label: "Back to games")]
                return ControllerLayout(
                    id: "setup-leader-\(everyoneReady)-\(choices.map(\.label).joined())",
                    content: .buttons(.init(prompt: prompt, options: options))
                )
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

        case .playing(_, let game):
            if player.isVIP, game.isPaused, !game.isFinished {
                var options: [ControllerLayout.Option] = []
                var prompt = "Paused"
                if game.isManuallyPaused, pausedBy == player.id {
                    prompt = "You paused the game."
                } else if game.isManuallyPaused, let name = pauserName {
                    prompt = "\(name) paused the game."
                }
                if !game.waitingFor.isEmpty {
                    let names = session.players.filter { game.waitingFor.contains($0.id) }.map(\.name)
                    let list = ListFormatter.localizedString(byJoining: names)
                    prompt = "Waiting for \(list) to reconnect…"
                    options.append(.init(id: "skipWaiting", label: "Skip \(list)", color: .orange))
                }
                if canResume(player) {
                    options.append(.init(id: "resume", label: "Resume", color: .green))
                }
                if let skipLabel = game.skipLabel {
                    options.append(.init(id: "skipStep", label: skipLabel))
                }
                options.append(.init(id: "endGame", label: "End game", color: .red))
                let signature = options.map(\.id).joined(separator: "-")
                return ControllerLayout(id: "pause-leader-\(signature)-\(pausedBy?.rawValue ?? "tv")", content: .buttons(.init(prompt: prompt, options: options)))
            }
            if game.isManuallyPaused, !game.isFinished {
                if pausedBy == player.id {
                    return ControllerLayout(id: "pause-mine", content: .buttons(.init(
                        prompt: "You paused the game.\nTap Resume when everyone's ready.",
                        options: [.init(id: "resume", label: "Resume", color: .green)]
                    )))
                }
                let who = pauserName.map { "\($0) paused the game." } ?? "Paused on the TV."
                let resumer = pauserName.map { "\($0) or the TV remote can resume." } ?? "The TV remote can resume."
                return ControllerLayout(id: "pause-other-\(pausedBy?.rawValue ?? "tv")", content: .waiting(.init(message: "\(who)\n\(resumer)")))
            }
            guard game.isFinished else { return withPause(game.layout(for: player), game: game) }
            guard player.isVIP else {
                var layout = game.layout(for: player)
                layout.showsScoreboard = true
                return layout
            }
            var prompt = "Game over!"
            if case .waiting(let waiting) = game.layout(for: player).content, let message = waiting.message {
                prompt = message
            }
            return ControllerLayout(id: "final-leader", content: .buttons(.init(prompt: prompt, options: [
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

    /// Adds the phone's Pause button to a game's layout while the game is running.
    private func withPause(_ layout: ControllerLayout, game: any PausableGame) -> ControllerLayout {
        var layout = layout
        if !game.isFinished, !game.isPaused { layout.canPause = true }
        return layout
    }
}

extension RoomDirector: GameContext {
    var players: [Player] { session.players }

    func showLayout(_ layout: ControllerLayout, to player: PlayerID) {
        // Route through `layout(for:)` so the leader keeps their controls on the results screen,
        // and everyone sees who paused.
        if let game = activeGame,
           let info = session.players.first(where: { $0.id == player }),
           game.isFinished || (game.isPaused && info.isVIP) || game.isManuallyPaused {
            session.showLayout(self.layout(for: info), to: player)
        } else if let game = activeGame {
            session.showLayout(withPause(layout, game: game), to: player)
        } else {
            session.showLayout(layout, to: player)
        }
    }

    func playHaptic(_ style: HapticStyle, for player: PlayerID) {
        session.playHaptic(style, for: player)
    }

    func playHapticPattern(_ pattern: HapticPattern, for player: PlayerID) {
        session.playHapticPattern(pattern, for: player)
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
        if let game = activeGame {
            session.recordFinishedGame(game.scores)
            // Every game: the winner's phone gets a drumroll-and-hit (ties all get it).
            for standing in game.standings where standing.place == 1 && standing.score > 0 && standing.player.isConnected {
                session.playHapticPattern(.victory, for: standing.player.id)
            }
        }
        updateMusic()
        refreshLayouts()
    }
}
