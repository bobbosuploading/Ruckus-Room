import Foundation
import Testing
@testable import RuckusCore

@MainActor
@Suite("Drawing game")
struct DrawingGameTests {
    static let words = ["lighthouse", "cat", "traffic jam", "volcano", "bicycle", "snowman"].map {
        PreparedWord(key: "t/\($0)", word: $0)
    }

    let context = FakeContext(["Ada", "Bo", "Cy"])

    func makeGame(rounds: Int = 1) -> DrawingGame {
        let settings = DrawingGame.Settings(rounds: rounds, wordChoices: 3, introTime: 5, chooseTime: 15, drawTime: 80, revealTime: 6)
        return DrawingGame(settings: settings, words: Self.words, context: context, rng: SeededGenerator(seed: 1))
    }

    func input(_ game: DrawingGame, _ name: String, _ value: InputValue, at time: TimeInterval) {
        let id = context.id(name)
        let layoutID = context.layouts[id]?.id ?? "none"
        let envelope = Envelope(message: .input(Input(layoutID: layoutID, value: value)), seq: 1, t: time, from: id)
        game.handle(envelope, from: id, now: time)
    }

    /// Starts at 1000; Ada picks "lighthouse" at 1006, so drawing runs 1006–1086.
    func startDrawing(_ game: DrawingGame) {
        game.start(now: 1000)
        game.tick(now: 1005)
        #expect(game.phase == .choosing)
        #expect(game.drawer == context.id("Ada"))
        input(game, "Ada", .button(id: "word-0"), at: 1006)
        #expect(game.phase == .drawing)
        #expect(game.word?.word == "lighthouse")
    }

    @Test func drawerChoosesAndOthersGuess() {
        let game = makeGame()
        game.start(now: 1000)
        game.tick(now: 1005)
        guard case .buttons(let buttons) = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Drawer should pick from buttons")
            return
        }
        #expect(buttons.options.map(\.label) == ["Lighthouse", "Cat", "Traffic Jam"])
        #expect(context.layouts[context.id("Bo")].map { if case .waiting = $0.content { true } else { false } } == true)

        input(game, "Ada", .button(id: "word-0"), at: 1006)
        guard case .drawCanvas(let pad) = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Drawer should get the pad")
            return
        }
        #expect(pad.prompt == "Draw: LIGHTHOUSE")
        guard case .textInput(let guess) = context.layouts[context.id("Bo")]?.content else {
            Issue.record("Guessers should get a text field")
            return
        }
        #expect(guess.hint == "_ _ _ _ _ _ _ _ _ _")
    }

    @Test func mixedTopicsShowTheWordsTopicToGuessers() {
        let words = Self.words.map { PreparedWord(key: $0.key, word: $0.word, topic: "Places") }
        let settings = DrawingGame.Settings(rounds: 1, wordChoices: 3, introTime: 5, chooseTime: 15, drawTime: 80, revealTime: 6, showsWordTopic: true)
        let game = DrawingGame(settings: settings, words: words, context: context, rng: SeededGenerator(seed: 1))
        startDrawing(game)
        #expect(game.wordTopic == "Places")
        guard case .textInput(let guess) = context.layouts[context.id("Bo")]?.content else {
            Issue.record("Guessers should get a text field")
            return
        }
        #expect(guess.prompt.hasSuffix("Topic: Places"))

        // One picked topic: nothing extra to show.
        let picked = DrawingGame(settings: .init(), words: words, context: FakeContext(["Ada", "Bo"]), rng: SeededGenerator(seed: 1))
        #expect(picked.wordTopic == nil)
    }

    @Test func countdownOnlyRunsWhileDrawing() {
        let game = makeGame()
        game.start(now: 1000)
        game.tick(now: 1005)
        #expect(game.countdownTimeLeft == nil, "Not while choosing a word")
        input(game, "Ada", .button(id: "word-0"), at: 1006)
        game.tick(now: 1080)
        #expect(game.countdownTimeLeft == 6)
        game.tick(now: 1087)
        #expect(game.phase == .reveal)
        #expect(game.countdownTimeLeft == nil)
    }

    @Test func choosingTimesOutToTheFirstWord() {
        let game = makeGame()
        game.start(now: 1000)
        game.tick(now: 1005)
        game.tick(now: 1020)
        #expect(game.phase == .drawing)
        #expect(game.word?.word == "lighthouse")
    }

    @Test func strokesBuildUpTheDrawingAndUndoClearWork() {
        let game = makeGame()
        startDrawing(game)
        let a = StrokePoint(x: 0.1, y: 0.1), b = StrokePoint(x: 0.2, y: 0.2), c = StrokePoint(x: 1.5, y: -1)
        input(game, "Ada", .strokes([Stroke(id: 1, color: "#000000", width: 0.01, points: [a], isEnd: false)]), at: 1007)
        input(game, "Ada", .strokes([Stroke(id: 1, color: "#000000", width: 0.01, points: [b, c], isEnd: true)]), at: 1007.03)
        input(game, "Ada", .strokes([Stroke(id: 2, color: "#FF3B30", width: 0.02, points: [a], isEnd: true)]), at: 1008)
        #expect(game.strokes.count == 2)
        #expect(game.strokes[0].points == [a, b, StrokePoint(x: 1, y: 0)]) // clamped onto the pad
        #expect(game.strokes[0].isEnd)

        // Only the drawer draws.
        input(game, "Bo", .strokes([Stroke(id: 9, color: "#000000", width: 0.01, points: [a], isEnd: true)]), at: 1009)
        #expect(game.strokes.count == 2)

        input(game, "Ada", .button(id: "undo"), at: 1010)
        #expect(game.strokes.map(\.id) == [1])
        input(game, "Ada", .button(id: "clear"), at: 1011)
        #expect(game.strokes.isEmpty)
    }

    @Test func fasterGuessesScoreMoreAndTheDrawerScoresForEach() {
        let game = makeGame()
        startDrawing(game)
        input(game, "Bo", .text("light house"), at: 1006)    // instant: spaces don't matter
        input(game, "Cy", .text("Lighthoose"), at: 1046)     // halfway, one typo
        #expect(game.solvedBy == [context.id("Bo"), context.id("Cy")])
        #expect(game.scores[context.id("Bo")] == 1000)
        #expect(game.scores[context.id("Cy")] == 700)
        #expect(game.scores[context.id("Ada")] == 400)
        // Everyone got it: straight to the reveal.
        #expect(game.phase == .reveal)
        #expect(context.sounds.contains(.correct))
    }

    @Test func kidsGetTheFirstLetterAndSoundsLikeSpelling() {
        context.setKid("Bo")
        let game = makeGame()
        startDrawing(game)
        guard case .textInput(let kid) = context.layouts[context.id("Bo")]?.content,
              case .textInput(let grownUp) = context.layouts[context.id("Cy")]?.content else {
            Issue.record("Guessers should get a text field")
            return
        }
        #expect(kid.hint == "L _ _ _ _ _ _ _ _ _")
        #expect(grownUp.hint == "_ _ _ _ _ _ _ _ _ _")
        #expect(kid.choices == nil, "No word buttons right away")
        #expect(grownUp.choices == nil)

        input(game, "Cy", .text("lite house"), at: 1008)
        #expect(!game.solvedBy.contains(context.id("Cy")), "Grown-ups still spell it")
        input(game, "Bo", .text("lite house"), at: 1008)
        #expect(game.solvedBy == [context.id("Bo")])
    }

    @Test func kidsGetWordButtonsAndWrongOnesDisappear() throws {
        context.setKid("Bo")
        let game = makeGame()
        startDrawing(game)
        game.tick(now: 1017)
        if case .textInput(let early) = context.layouts[context.id("Bo")]?.content { #expect(early.choices == nil) }
        game.tick(now: 1018.5) // 12 s into the drawing
        guard case .textInput(let kid) = context.layouts[context.id("Bo")]?.content,
              case .textInput(let grownUp) = context.layouts[context.id("Cy")]?.content else {
            Issue.record("Guessers should get a text field")
            return
        }
        #expect(grownUp.choices == nil)
        let picks = try #require(kid.choices).map(\.label)
        #expect(picks.count == 4)
        #expect(Set(picks).count == 4)
        #expect(picks.contains("Lighthouse"))
        // The drawer's other choices make the best decoys.
        #expect(picks.contains("Cat") && picks.contains("Traffic Jam"))

        input(game, "Bo", .text("Cat"), at: 1019)
        guard case .textInput(let after) = context.layouts[context.id("Bo")]?.content else {
            Issue.record("Still guessing")
            return
        }
        #expect(try #require(after.choices).map(\.label).contains("Cat") == false)
        #expect(after.choices?.count == 3)
        #expect(after.choicesLockedFor == 5, "A wrong tap locks the buttons for a bit")

        game.tick(now: 1024.5)
        input(game, "Bo", .text("Lighthouse"), at: 1024.5)
        #expect(game.solvedBy == [context.id("Bo")])
    }

    @Test func wrongTapsLockKidButtonsButTypingStillWorks() throws {
        context.setKid("Bo")
        let game = makeGame()
        startDrawing(game)
        game.tick(now: 1018.5)
        input(game, "Bo", .text("Cat"), at: 1019) // wrong tap: locked until 1024
        #expect(game.guesses.count == 1)

        // Tapping again during the lock is ignored (the phone greys them out; this is an older phone).
        input(game, "Bo", .text("Traffic Jam"), at: 1020)
        input(game, "Bo", .text("Lighthouse"), at: 1021)
        #expect(game.guesses.count == 1)
        #expect(game.solvedBy.isEmpty)
        guard case .textInput(let locked) = context.layouts[context.id("Bo")]?.content else {
            Issue.record("Still guessing")
            return
        }
        #expect(locked.feedback?.contains("timer") == true)
        #expect(locked.choicesLockedFor == 3)

        // When the lock ends, the TV sends live buttons.
        game.tick(now: 1024.2)
        guard case .textInput(let unlocked) = context.layouts[context.id("Bo")]?.content else {
            Issue.record("Still guessing")
            return
        }
        #expect(unlocked.choicesLockedFor == nil)
        #expect(unlocked.choices?.count == 3)

        // Another wrong tap locks them again, but a typed guess goes straight through.
        input(game, "Bo", .text("Traffic Jam"), at: 1025)
        input(game, "Bo", .text("lighthouse"), at: 1026)
        #expect(game.solvedBy == [context.id("Bo")])
    }

    @Test func grownUpsTypingAButtonWordAreNeverLocked() {
        context.setKid("Bo")
        let game = makeGame()
        startDrawing(game)
        game.tick(now: 1018.5)
        input(game, "Cy", .text("Cat"), at: 1019)
        input(game, "Cy", .text("Lighthouse"), at: 1020)
        #expect(game.solvedBy == [context.id("Cy")])
    }

    @Test func wrongAndCloseGuessesKeepGuessingWithFeedback() {
        let game = makeGame()
        startDrawing(game)
        let firstID = context.layouts[context.id("Bo")]?.id
        input(game, "Bo", .text("tower"), at: 1010)
        guard case .textInput(let after) = context.layouts[context.id("Bo")]?.content else {
            Issue.record("Still guessing")
            return
        }
        #expect(context.layouts[context.id("Bo")]?.id != firstID) // so the field clears
        #expect(after.feedback?.contains("tower") == true)
        input(game, "Bo", .text("light"), at: 1011)
        #expect(game.guesses.map(\.verdict) == [.wrong, .close])
        #expect(game.scores[context.id("Bo")] == 0)
        // A guess on an old screen is ignored.
        game.handle(Envelope(message: .input(Input(layoutID: firstID ?? "", value: .text("lighthouse"))), seq: 2, t: 1012, from: context.id("Bo")), from: context.id("Bo"), now: 1012)
        #expect(game.solvedBy.isEmpty)
        // The drawer can't guess.
        input(game, "Ada", .text("lighthouse"), at: 1013)
        #expect(game.solvedBy.isEmpty)
    }

    @Test func hintsRevealLettersOverTime() {
        let game = makeGame()
        startDrawing(game)
        game.tick(now: 1006 + 39)
        #expect(game.revealedLetters.isEmpty)
        game.tick(now: 1006 + 40)
        #expect(game.revealedLetters.count == 1)
        game.tick(now: 1006 + 60)
        #expect(game.revealedLetters.count == 2)
        game.tick(now: 1006 + 79)
        #expect(game.revealedLetters.count == 2)
        #expect(game.hint.filter { $0 != " " && $0 != "_" }.count == 2)
    }

    @Test func turnsRotateAndTheGameEnds() {
        let game = makeGame()
        startDrawing(game)
        game.tick(now: 1086)                      // time's up
        #expect(game.phase == .reveal)
        #expect(context.sounds.contains(.timeUp))
        game.tick(now: 1092)
        #expect(game.phase == .choosing)
        #expect(game.drawer == context.id("Bo"))
        #expect(game.choices.map(\.word) == ["volcano", "bicycle", "snowman"])
        game.skip(now: 1093)                      // leader skips Bo's turn
        #expect(game.drawer == context.id("Cy"))
        game.skip(now: 1094)                      // and Cy's: no drawers left
        game.skip(now: 1095)                      // nothing left to skip
        game.tick(now: 1101)
        #expect(game.phase == .finished)
        #expect(context.finished)
        #expect(game.turnCount == 3)
    }

    @Test func roundsRepeatTheOrder() {
        let game = makeGame(rounds: 2)
        game.start(now: 1000)
        #expect(game.turnCount == 6)
    }

    @Test func droppedDrawerPausesUntilBackOrSkipped() {
        let game = makeGame()
        startDrawing(game)
        context.setConnected("Ada", false)
        game.tick(now: 1010)
        #expect(game.isPaused)
        #expect(game.waitingFor == [context.id("Ada")])
        game.tick(now: 1200)                      // paused: the clock doesn't run out
        #expect(game.phase == .drawing)

        context.setConnected("Ada", true)
        game.tick(now: 1201)
        #expect(!game.isPaused)
        #expect(game.timeLeft > 70)
        // The pad comes back with the drawing so far.
        guard case .drawCanvas = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Drawer gets the pad back")
            return
        }

        context.setConnected("Ada", false)
        game.tick(now: 1202)
        game.skipWaiting(now: 1203)
        #expect(game.phase == .reveal)
        #expect(!game.isPaused)
    }

    @Test func offlineDrawersAreSkipped() {
        let game = makeGame()
        game.start(now: 1000)
        context.setConnected("Ada", false)
        game.tick(now: 1005)
        #expect(game.drawer == context.id("Bo"))
    }

    @Test func points() {
        #expect(DrawingGame.points(elapsed: 0, limit: 80, max: 1000, min: 400) == 1000)
        #expect(DrawingGame.points(elapsed: 80, limit: 80, max: 1000, min: 400) == 400)
        #expect(DrawingGame.points(elapsed: 200, limit: 80, max: 1000, min: 400) == 400)
    }

    @Test func botsPickWordsAndGuess() {
        var rng = SeededGenerator(seed: 3)
        let choose = ControllerLayout(id: "c", content: .buttons(.init(options: [.init(id: "word-0", label: "Cat")])))
        #expect(BotPlayer.choice(for: choose, using: &rng) == .button(id: "word-0"))
        let guess = ControllerLayout(id: "g", content: .textInput(.init(prompt: "?")))
        if case .text(let text) = BotPlayer.choice(for: guess, using: &rng) {
            #expect(BotPlayer.guesses.contains(text))
        } else {
            Issue.record("Bots should guess")
        }
    }
}

@Suite("Guess matching")
struct GuessMatcherTests {
    @Test func ignoresCaseAccentsSpacesAndPunctuation() {
        #expect(GuessMatcher.normalize("  Traffic-Jam! ") == "trafficjam")
        #expect(GuessMatcher.normalize("Crème Brûlée") == "cremebrulee")
        #expect(GuessMatcher.judge("TRAFFIC JAM", against: "traffic jam") == .correct)
        #expect(GuessMatcher.judge("trafficjam", against: "traffic jam") == .correct)
        #expect(GuessMatcher.judge("créme", against: "creme") == .correct)
    }

    @Test func forgivesOneTypoInLongerWords() {
        #expect(GuessMatcher.judge("volcanoe", against: "volcano") == .correct)
        #expect(GuessMatcher.judge("bycicle", against: "bicycle") == .close)  // two edits
        #expect(GuessMatcher.judge("bicycl", against: "bicycle") == .correct)
        // Short words must be exact; one letter off is only close.
        #expect(GuessMatcher.judge("cot", against: "cat") == .close)
    }

    @Test func kidModeForgivesSpellingButNotDifferentWords() {
        func kid(_ guess: String, _ word: String) -> GuessMatcher.Verdict {
            GuessMatcher.judge(guess, against: word, forgiving: true)
        }
        // Spelled how it sounds, swapped letters, plurals.
        for (guess, word) in [
            ("elefant", "elephant"), ("jiraf", "giraffe"), ("kat", "cat"), ("cats", "cat"), ("foxes", "fox"),
            ("frgo", "frog"), ("dinasor", "dinosaur"), ("fone", "phone"), ("bisikle", "bicycle"),
            ("skool", "school"), ("lite house", "lighthouse"), ("trafik jam", "traffic jam"),
        ] {
            #expect(kid(guess, word) == .correct, "\(guess) → \(word)")
        }
        // A different first sound is a different word, even if it's close.
        #expect(kid("fish", "dish") == .close)
        #expect(kid("boat", "goat") == .close)
        #expect(kid("dog", "cat") == .wrong)
        #expect(kid("star", "car") == .wrong)
        #expect(kid("peetsa", "pizza") == .close)
        // Grown-ups are unchanged.
        #expect(GuessMatcher.judge("jiraf", against: "giraffe") == .wrong)
        #expect(GuessMatcher.judge("kat", against: "cat") == .close)
    }

    @Test func soundKeys() {
        #expect(GuessMatcher.soundKey("elephant") == "elfnt")
        #expect(GuessMatcher.soundKey("Elefent") == "elfnt")
        #expect(GuessMatcher.soundKey("knight") == GuessMatcher.soundKey("nigt"))
        #expect(GuessMatcher.transpositionDistance("frgo", "frog") == 1)
        #expect(GuessMatcher.levenshtein("frgo", "frog") == 2)
        #expect(GuessMatcher.judge("dog", against: "cat") == .wrong)
        #expect(GuessMatcher.judge("cats", against: "cat") == .close)
    }

    @Test func alternatesCount() {
        #expect(GuessMatcher.judge("doughnut", against: "donut", alternates: ["doughnut"]) == .correct)
        #expect(GuessMatcher.judge("doughnut", against: "donut") == .wrong)
    }

    @Test func partOfAPhraseIsClose() {
        #expect(GuessMatcher.judge("light", against: "lighthouse") == .close)
        #expect(GuessMatcher.judge("", against: "lighthouse") == .wrong)
        #expect(GuessMatcher.judge("!!!", against: "lighthouse") == .wrong)
    }

    @Test func levenshtein() {
        #expect(GuessMatcher.levenshtein("kitten", "sitting") == 3)
        #expect(GuessMatcher.levenshtein("", "abc") == 3)
        #expect(GuessMatcher.levenshtein("abcdefgh", "a", limit: 2) == 3)
    }

    @Test func hints() {
        #expect(GuessMatcher.hint(for: "traffic jam", revealed: []) == "_ _ _ _ _ _ _   _ _ _")
        #expect(GuessMatcher.hint(for: "cat", revealed: [0, 2]) == "C _ T")
        #expect(GuessMatcher.hint(for: "jack-in-the-box", revealed: []).contains("-"))
        #expect(GuessMatcher.letterCount("traffic jam") == 10)
    }
}

@Suite("Word content")
struct WordContentTests {
    static let contentDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Content/words")

    @MainActor @Test func everyBundledPackIsValid() throws {
        let files = try FileManager.default.contentsOfDirectory(at: Self.contentDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        #expect(!files.isEmpty)
        var ids: Set<String> = []
        var levels: [Int: Int] = [:]
        for file in files {
            let pack = try JSONDecoder().decode(WordPack.self, from: Data(contentsOf: file))
            #expect(pack.problems.isEmpty, "\(file.lastPathComponent): \(pack.problems)")
            #expect(ids.insert(pack.id).inserted, "Duplicate pack id \(pack.id)")
            for word in pack.words { levels[word.level, default: 0] += 1 }
        }
        #expect(WordPack.loadAll(from: Self.contentDirectory).count == files.count)
        // Every difficulty has enough words for a full room (12 players × 3 choices).
        for level in 1...3 { #expect((levels[level] ?? 0) >= HostSession.maxPlayers * 3) }
    }

    @Test func problemsAreCaught() {
        let pack = WordPack(id: "bad", title: "Bad", words: [
            DrawingWord(word: "Cat"), DrawingWord(word: "cat "), DrawingWord(word: "dog", difficulty: 4), DrawingWord(word: " "),
        ])
        #expect(pack.problems.count == 3)
    }

    @Test func pickingHonorsTopicDifficultyAndHistory() {
        let animals = WordPack(id: "a", title: "Animals", words: (0..<9).map { DrawingWord(word: "animal\($0)", difficulty: $0 % 3 + 1) })
        let food = WordPack(id: "f", title: "Food", words: [DrawingWord(word: "pie"), DrawingWord(word: "animal0")])
        #expect(WordPack.topics(in: [food, animals]) == ["Animals", "Food"])

        var rng = SeededGenerator(seed: 2)
        let hard = PreparedWord.pick(from: [animals, food], count: 3, topic: "Animals", difficulty: .hard, using: &rng)
        #expect(hard.allSatisfy { $0.level == 3 })
        let fresh = PreparedWord.pick(from: [animals], count: 6, avoiding: Set(hard.map(\.key)), using: &rng)
        #expect(Set(fresh.map(\.key)).isDisjoint(with: hard.map(\.key)))
        // The same word in two packs is offered once.
        let all = PreparedWord.pick(from: [animals, food], count: 50, using: &rng)
        #expect(all.count == 10)
    }
}
