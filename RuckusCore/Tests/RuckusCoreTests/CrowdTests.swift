import Foundation
import Testing
@testable import RuckusCore

@Suite("Crowd and age bands")
struct CrowdTests {
    static func question(_ id: String, level: Int = 1) -> TriviaQuestion {
        TriviaQuestion(id: id, prompt: "Q \(id)?", answers: ["Right", "Wrong 1", "Wrong 2", "Wrong 3"], correct: 0, category: "Animals", difficulty: level)
    }

    static let family = TriviaPack(id: "history", title: "History", questions: [question("h1")])
    static let kids = TriviaPack(id: "kids", title: "Kids", inMix: false, rating: .kids, questions: [question("k1")])
    static let afterDark = TriviaPack(id: "ad", title: "After Dark", rating: .afterDark, questions: [question("a1")])
    static let all = [family, kids, afterDark]

    @Test func eachCrowdPlaysItsOwnPacks() {
        #expect(TriviaPack.topics(in: Self.all, crowd: .family) == ["History", "Kids"])
        #expect(TriviaPack.topics(in: Self.all, crowd: .afterDark) == ["After Dark", "History", "Kids"])
        #expect(TriviaPack.topics(in: Self.all, crowd: .kids) == ["Kids"])

        // "Mix of everything"
        #expect(Self.family.isPlayed(for: nil, crowd: .family))
        #expect(!Self.kids.isPlayed(for: nil, crowd: .family), "Kids packs stay out of the grown-up mix")
        #expect(!Self.afterDark.isPlayed(for: nil, crowd: .family))
        #expect(Self.afterDark.isPlayed(for: nil, crowd: .afterDark))
        #expect(Self.kids.isPlayed(for: nil, crowd: .kids), "The Kids crowd's mix is every kids pack")
        #expect(!Self.family.isPlayed(for: nil, crowd: .kids))
        // A topic never sneaks After Dark content into another crowd.
        #expect(!Self.afterDark.isPlayed(for: "After Dark", crowd: .family))
        #expect(!Self.afterDark.isPlayed(for: "After Dark", crowd: .kids))
        #expect(Self.kids.isPlayed(for: "Kids", crowd: .family))
    }

    @Test func ratingIsOptionalInJSON() throws {
        let rated = try JSONDecoder().decode(WordPack.self, from: Data(#"{"id":"x","title":"X","rating":"afterDark","words":[{"word":"wedgie"}]}"#.utf8))
        #expect(rated.rating == .afterDark)
        let plain = try JSONDecoder().decode(WordPack.self, from: Data(#"{"id":"y","title":"Y","words":[{"word":"cat"}]}"#.utf8))
        #expect(plain.rating == nil)
        #expect(plain.isPlayed(for: nil, crowd: .family))
        #expect(!plain.isPlayed(for: nil, crowd: .kids))
    }

    @MainActor @Test func kidsCrowdOnlyOffersKidFriendlyGames() {
        #expect(TriviaGame.info.isOffered(for: .kids))
        #expect(DrawingGame.info.isOffered(for: .kids))
        #expect(EchoGame.info.isOffered(for: .kids))
        #expect(!TriviaGame.buzzInfo.isOffered(for: .kids), "Buzzer races aren't fair on young readers")
        #expect(TriviaGame.buzzInfo.isOffered(for: .family))
        #expect(TriviaGame.buzzInfo.isOffered(for: .afterDark))
        #expect(!GameInfo(id: "new", name: "New", tagline: "").isOffered(for: .kids), "New games opt in")
        #expect(Crowd.family.next == .afterDark && Crowd.afterDark.next == .kids && Crowd.kids.next == .family)
    }

    @Test func bandsFallBackToOldKidMode() {
        var player = Player(id: PlayerID("p"), name: "P", color: .red)
        #expect(player.band == .grownUp && !player.kid)
        player.isKid = true
        #expect(player.band == .sevenToNine, "Kid mode from an older phone plays like 7–9")
        player.ageBand = .fourToSix
        #expect(player.band == .fourToSix && player.kid)
        player.ageBand = .grownUp
        #expect(!player.kid)
    }

    @Test func oldPhonesOptionsStillDecode() throws {
        let options = try JSONDecoder().decode(PlayerOptions.self, from: Data(#"{"isKid":true}"#.utf8))
        #expect(options == PlayerOptions(isKid: true))
        #expect(options.ageBand == nil)
    }

    @Test func kidsLevelsAreOnePerBandYoungestFirst() {
        func player(_ band: AgeBand) -> Player {
            Player(id: .random(), name: "x", color: .red, isKid: band.isKid, ageBand: band)
        }
        #expect(AgeBand.kidsLevels(for: [.grownUp, .fourToSix, .sevenToNine, .sevenToNine].map(player)) == [1, 2, 3])
        #expect(AgeBand.kidsLevels(for: [.grownUp, .tenToTwelve].map(player)) == [3])
        #expect(AgeBand.kidsLevels(for: []) == [3])
        #expect(AgeBand.fourToSix.triviaAnswerCount == 2)
        #expect(AgeBand.tenToTwelve.triviaAnswerCount == 3)
        #expect(AgeBand.grownUp.triviaAnswerCount == nil)
    }

    @Test func kidsQuestionsTakeTurnsBetweenAges() {
        let pack = TriviaPack(
            id: "kids", title: "Kids", inMix: false, rating: .kids,
            questions: (1...5).map { Self.question("e\($0)", level: 1) } + (1...5).map { Self.question("h\($0)", level: 3) }
        )
        var rng = SeededGenerator(seed: 7)
        let picked = PreparedQuestion.pickTakingTurns(levels: [1, 3], from: [pack, Self.family], count: 6, using: &rng)
        #expect(picked.map(\.level) == [1, 3, 1, 3, 1, 3])
        #expect(Set(picked.map(\.key)).count == 6)
        #expect(picked.allSatisfy { $0.key.hasPrefix("kids/") }, "Only kids packs in the Kids crowd")
        #expect(picked[0].category == "Ages 4–6 · Animals")
        #expect(picked[1].category == "Ages 10+ · Animals")

        // A level that runs short fills from the nearest one.
        let short = TriviaPack(id: "s", title: "Kids", rating: .kids, questions: [Self.question("x", level: 3), Self.question("y", level: 2), Self.question("z", level: 2)])
        let filled = PreparedQuestion.pickTakingTurns(levels: [3], from: [short], count: 3, using: &rng)
        #expect(filled.count == 3)
        #expect(filled.first?.level == 3)
    }

    /// The bundled packs: kids packs are rated kids and cover every age, After Dark stays After Dark.
    @Test func bundledContentCoversEveryAge() {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Content")
        let trivia = TriviaPack.loadAll(from: folder.appendingPathComponent("trivia"))
        let words = WordPack.loadAll(from: folder.appendingPathComponent("words"))
        for pack in trivia where pack.topicName == "Kids" { #expect(pack.rating == .kids, "\(pack.id)") }
        for pack in words where pack.topicName == "Kids" { #expect(pack.rating == .kids, "\(pack.id)") }
        let kidsQuestions = trivia.filter { $0.rating == .kids }.flatMap(\.questions)
        let kidsWords = words.filter { $0.rating == .kids }.flatMap(\.words)
        for level in 1...3 {
            #expect(kidsQuestions.filter { $0.level == level }.count >= 20, "Kids trivia for level \(level)")
            #expect(kidsWords.filter { $0.level == level }.count >= 30, "Kids words for level \(level)")
        }
        #expect(trivia.contains { $0.rating == .afterDark })
        #expect(words.contains { $0.rating == .afterDark })
        #expect(TriviaPack.topics(in: trivia, crowd: .family).contains("After Dark") == false)
    }
}

@MainActor
@Suite("Games by age band")
struct AgeBandGameTests {
    let context = FakeContext(["Ada", "Bo", "Cy"])

    func send(_ game: some PartyGame, _ name: String, _ value: InputValue, at time: TimeInterval) {
        let id = context.id(name)
        let layoutID = context.layouts[id]?.id ?? "none"
        let envelope = Envelope(message: .input(Input(layoutID: layoutID, value: value)), seq: 1, t: time, from: id)
        game.handle(envelope, from: id, now: time)
    }

    @Test func triviaAnswersShrinkWithAge() {
        context.setBand("Bo", .fourToSix)
        context.setBand("Cy", .tenToTwelve)
        let game = TriviaGame(
            settings: .init(mode: .everyone, questionCount: 1, answerTime: 20, buzzAnswerTime: 8, introTime: 5, revealTime: 7),
            questions: [PreparedQuestion(key: "t/1", prompt: "2 + 2?", category: nil, answers: ["3", "4", "5", "22"], correctIndex: 1)],
            context: context
        )
        game.start(now: 1000)
        game.tick(now: 1005)
        func answers(_ name: String) -> [String] {
            if case .buttons(let buttons) = context.layouts[context.id(name)]?.content { return buttons.options.map(\.label) }
            return []
        }
        #expect(answers("Ada").count == 4)
        #expect(answers("Bo").count == 2)
        #expect(answers("Cy").count == 3)
        #expect(answers("Bo").contains("4") && answers("Cy").contains("4"), "The right answer is always there")
    }

    static let levelWords = [("volcano", 3), ("submarine", 3), ("lighthouse", 3), ("cat", 1), ("sun", 1), ("dog", 1), ("kite", 2)].map {
        PreparedWord(key: "t/\($0.0)", word: $0.0, level: $0.1)
    }

    func drawingChoices(byAge: Bool, everyone band: AgeBand) -> Set<String> {
        for name in ["Ada", "Bo", "Cy"] { context.setBand(name, band) }
        let settings = DrawingGame.Settings(rounds: 1, wordChoices: 3, introTime: 5, chooseTime: 15, drawTime: 80, revealTime: 6, wordsByAge: byAge)
        let game = DrawingGame(settings: settings, words: Self.levelWords, context: context, rng: SeededGenerator(seed: 1))
        game.start(now: 1000)
        game.tick(now: 1005)
        return Set(game.choices.map(\.word))
    }

    @Test func youngDrawersGetEasyWords() {
        #expect(drawingChoices(byAge: false, everyone: .fourToSix) == ["cat", "sun", "dog"])
    }

    @Test func grownUpsGetThePoolInOrder() {
        #expect(drawingChoices(byAge: false, everyone: .grownUp) == ["volcano", "submarine", "lighthouse"])
    }

    @Test func kidsCrowdGivesEachDrawerTheirAgesWords() {
        #expect(drawingChoices(byAge: true, everyone: .tenToTwelve) == ["volcano", "submarine", "lighthouse"])
        let middle = drawingChoices(byAge: true, everyone: .sevenToNine)
        #expect(middle.contains("kite"), "The one 7–9 word first, then the nearest")
    }

    @Test func wordButtonsComeSoonerForYoungerKids() throws {
        context.setBand("Bo", .fourToSix)
        context.setBand("Cy", .tenToTwelve)
        let settings = DrawingGame.Settings(rounds: 1, wordChoices: 3, introTime: 5, chooseTime: 15, drawTime: 80, revealTime: 6)
        let game = DrawingGame(settings: settings, words: DrawingGameTests.words, context: context, rng: SeededGenerator(seed: 1))
        game.start(now: 1000)
        game.tick(now: 1005)
        let drawer = try #require(game.drawer)
        send(game, context.players.first { $0.id == drawer }!.name, .button(id: "word-0"), at: 1006)
        #expect(game.phase == .drawing)
        func picks(_ name: String) -> [String]? {
            if case .textInput(let field) = context.layouts[context.id(name)]?.content { return field.choices?.map(\.label) }
            return nil
        }
        game.tick(now: 1012.5) // 6.5 s in: 4–6 only
        let guessers = ["Bo", "Cy"].filter { context.id($0) != drawer }
        if guessers.contains("Bo") { #expect(picks("Bo")?.isEmpty == false) }
        if guessers.contains("Cy") { #expect(picks("Cy") == nil) }
        game.tick(now: 1030.5) // 24.5 s in: 10–12 too
        if guessers.contains("Cy") { #expect(picks("Cy")?.isEmpty == false) }
    }

    @Test func echoLivesDependOnAge() {
        context.setBand("Bo", .fourToSix)
        context.setBand("Cy", .tenToTwelve)
        let game = EchoGame(settings: .init(lives: 1, kidLives: 3), context: context, rng: SeededGenerator(seed: 1))
        game.start(now: 1000)
        #expect(game.lives[context.id("Ada")] == 1)
        #expect(game.lives[context.id("Bo")] == 4)
        #expect(game.lives[context.id("Cy")] == 2)
    }

    @Test func echoExplainsWhyLivesDiffer() {
        context.setBand("Bo", .fourToSix)
        context.setBand("Cy", .tenToTwelve)
        let game = EchoGame(settings: .init(lives: 1, kidLives: 3), context: context, rng: SeededGenerator(seed: 1))
        game.start(now: 1000)
        #expect(game.hasMixedLives)
        #expect(game.livesRule == "❤️ Grown-ups get 1 life. Kids get extra: 2 for ages 10–12 and 4 for ages 4–6.")
        func intro(_ name: String) -> String? {
            guard case .waiting(let w)? = context.layouts[context.id(name)]?.content else { return nil }
            return w.message
        }
        #expect(intro("Ada")?.hasSuffix("You start with 1 life ❤️. Younger players get extra.") == true)
        #expect(intro("Bo")?.hasSuffix("You start with 4 lives ❤️. Bonus lives for ages 4–6!") == true)
    }

    @Test func echoLivesRuleWhenEveryoneMatches() {
        let game = EchoGame(settings: .init(lives: 1, kidLives: 3), context: context, rng: SeededGenerator(seed: 1))
        game.start(now: 1000)
        #expect(!game.hasMixedLives)
        #expect(game.livesRule == "❤️ Everyone gets 1 life. One slip and you're out!")
    }

    @Test func tapFrenzyBonusDependsOnAge() {
        context.setBand("Bo", .fourToSix)
        context.setBand("Cy", .tenToTwelve)
        let game = TapFrenzyGame(settings: .init(rounds: 1, kidMultiplier: 1.5), context: context)
        game.start(now: 1000)
        game.tick(now: 1005)
        game.tick(now: 1008)
        for name in ["Ada", "Bo", "Cy"] {
            for i in 0..<8 { send(game, name, .tap, at: 1008.1 + Double(i) * 0.1) }
        }
        game.tick(now: 1018)
        #expect(game.scores[context.id("Ada")] == 8)
        #expect(game.scores[context.id("Bo")] == 16)
        #expect(game.scores[context.id("Cy")] == 10)
    }
}
