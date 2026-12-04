import Foundation
import Testing
@testable import RuckusCore

/// Stands in for the TV. Phone clocks are assumed in sync unless `clockOffsets` says otherwise.
@MainActor
final class FakeContext: GameContext {
    var players: [Player]
    var layouts: [PlayerID: ControllerLayout] = [:]
    var haptics: [(HapticStyle, PlayerID)] = []
    var patterns: [(HapticPattern, PlayerID)] = []
    var sounds: [GameSound] = []
    var scores: [PlayerID: Int] = [:]
    /// Phone clock minus host clock, per player.
    var clockOffsets: [PlayerID: TimeInterval] = [:]
    var finished = false

    init(_ names: [String]) {
        players = names.enumerated().map { index, name in
            Player(id: PlayerID(name.lowercased()), name: name, color: PlayerColor.allCases[index], isVIP: index == 0)
        }
    }

    func id(_ name: String) -> PlayerID { PlayerID(name.lowercased()) }

    func showLayout(_ layout: ControllerLayout, to player: PlayerID) { layouts[player] = layout }
    func playHaptic(_ style: HapticStyle, for player: PlayerID) { haptics.append((style, player)) }
    func playHapticPattern(_ pattern: HapticPattern, for player: PlayerID) { patterns.append((pattern, player)) }
    func hostTime(of envelope: Envelope, from player: PlayerID) -> TimeInterval? {
        envelope.t - (clockOffsets[player] ?? 0)
    }
    func setScores(_ scores: [PlayerID: Int]) { self.scores = scores }
    func play(_ sound: GameSound) { sounds.append(sound) }
    func gameDidFinish() { finished = true }

    func setKid(_ name: String, _ isKid: Bool = true) {
        if let index = players.firstIndex(where: { $0.id == id(name) }) {
            players[index].isKid = isKid
        }
    }

    /// Sets an age band the way a build 12+ phone does (band and kid flag together).
    func setBand(_ name: String, _ band: AgeBand) {
        if let index = players.firstIndex(where: { $0.id == id(name) }) {
            players[index].ageBand = band
            players[index].isKid = band.isKid
        }
    }

    func setConnected(_ name: String, _ connected: Bool) {
        if let index = players.firstIndex(where: { $0.id == id(name) }) {
            players[index].isConnected = connected
        }
    }
}

@MainActor
@Suite("Trivia")
struct TriviaGameTests {
    static let questions = [
        PreparedQuestion(key: "t/1", prompt: "2 + 2?", category: nil, answers: ["3", "4", "5", "22"], correctIndex: 1),
        PreparedQuestion(key: "t/2", prompt: "Red planet?", category: nil, answers: ["Mars", "Venus"], correctIndex: 0),
    ]

    let context = FakeContext(["Ada", "Bo", "Cy"])

    func makeGame(_ mode: TriviaGame.Mode = .everyone) -> TriviaGame {
        let settings = TriviaGame.Settings(mode: mode, questionCount: 2, answerTime: 20, buzzAnswerTime: 8, introTime: 5, revealTime: 7)
        return TriviaGame(settings: settings, questions: Self.questions, context: context)
    }

    /// A phone press at phone time `pressedAt` (host time when offsets are 0).
    func press(_ game: TriviaGame, _ name: String, _ value: InputValue, at pressedAt: TimeInterval, arrives: TimeInterval? = nil, on screen: String? = nil) {
        let id = context.id(name)
        let layoutID = screen ?? context.layouts[id]?.id ?? "none"
        let envelope = Envelope(message: .input(Input(layoutID: layoutID, value: value)), seq: 1, t: pressedAt + (context.clockOffsets[id] ?? 0), from: id)
        game.handle(envelope, from: id, now: arrives ?? pressedAt)
    }

    /// Starts at host time 1000; the first question opens at 1005.
    func startAndOpenFirstQuestion(_ game: TriviaGame) {
        game.start(now: 1000)
        game.tick(now: 1005)
        #expect(game.phase == .question)
    }

    @Test func fasterCorrectAnswersScoreMore() {
        let game = makeGame()
        startAndOpenFirstQuestion(game)
        if case .buttons(let buttons) = context.layouts[context.id("Ada")]?.content {
            #expect(buttons.options.map(\.label) == ["3", "4", "5", "22"])
            // Same letters, colors and 2 × 2 spots as the TV's answer grid.
            #expect(buttons.options.map(\.badge) == ["A", "B", "C", "D"])
            #expect(buttons.options.map(\.color) == Array(TriviaGame.answerColors.prefix(4)))
            #expect(buttons.columns == 2)
        } else {
            Issue.record("Expected answer buttons")
        }

        press(game, "Ada", .button(id: "answer-1"), at: 1005)        // instant, correct
        press(game, "Bo", .button(id: "answer-1"), at: 1015)         // halfway, correct
        press(game, "Cy", .button(id: "answer-0"), at: 1006)         // fast but wrong
        #expect(game.phase == .reveal, "Reveals as soon as everyone has answered")
        #expect(context.scores[context.id("Ada")] == 1000)
        #expect(context.scores[context.id("Bo")] == 750)
        #expect(context.scores[context.id("Cy")] == 0)
        #expect(game.answerCounts == [1, 2, 0, 0])
        #expect(context.sounds.contains(.correct))
        #expect(context.haptics.contains { $0 == (.fail, context.id("Cy")) })
    }

    @Test func kidsSeeTwoAnswersAndStillScore() {
        context.setKid("Bo")
        let game = makeGame()
        startAndOpenFirstQuestion(game)
        guard case .buttons(let kid) = context.layouts[context.id("Bo")]?.content,
              case .buttons(let grownUp) = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Expected answer buttons")
            return
        }
        #expect(grownUp.options.count == 4)
        #expect(kid.options.count == 2)
        #expect(kid.options.contains { $0.id == "answer-1" && $0.label == "4" }, "The right answer is always there")
        #expect(kid.options.first { $0.id == "answer-1" }?.badge == "B", "Letters match the TV even with two answers")
        press(game, "Bo", .button(id: "answer-1"), at: 1005)
        // Scores land at the reveal, once everyone has answered.
        press(game, "Ada", .button(id: "answer-0"), at: 1006)
        press(game, "Cy", .button(id: "answer-0"), at: 1006)
        #expect(game.phase == .reveal)
        #expect(context.scores[context.id("Bo")] == 1000)
    }

    @Test func kidsLoseNothingForAWrongBuzz() throws {
        context.setKid("Bo")
        let game = makeGame(.buzzIn)
        startAndOpenFirstQuestion(game)
        press(game, "Bo", .tap, at: 1006)
        game.tick(now: 1006.2)
        #expect(game.buzzer == context.id("Bo"))
        guard case .buttons(let kid) = context.layouts[context.id("Bo")]?.content else {
            Issue.record("Kid should pick an answer after buzzing")
            return
        }
        #expect(kid.options.count == 2)
        let wrong = try #require(kid.options.first { $0.id != "answer-1" })
        press(game, "Bo", .button(id: wrong.id), at: 1007)
        #expect(game.lockedOut == [context.id("Bo")])
        #expect(context.scores[context.id("Bo")] == 0)
    }

    @Test func pressTimeCountsNotArrivalTime() {
        let game = makeGame()
        startAndOpenFirstQuestion(game)
        // Bo's phone clock runs 300 s ahead; his press at host 1007 arrives late, at 1010.
        context.clockOffsets[context.id("Bo")] = 300
        press(game, "Bo", .button(id: "answer-1"), at: 1007, arrives: 1010)
        press(game, "Ada", .button(id: "answer-1"), at: 1008)
        press(game, "Cy", .button(id: "answer-1"), at: 1009)
        #expect(context.scores[context.id("Bo")] == 950)   // 2 s of 20
        #expect(context.scores[context.id("Ada")] == 930)
    }

    @Test func timesOutAndMovesThroughToResults() {
        let game = makeGame()
        startAndOpenFirstQuestion(game)
        press(game, "Ada", .button(id: "answer-1"), at: 1006)
        game.tick(now: 1024)
        #expect(game.phase == .question)
        game.tick(now: 1025)
        #expect(game.phase == .reveal)
        #expect(game.results[context.id("Bo")] == .init(choice: nil, points: 0, isCorrect: false))

        game.tick(now: 1032)
        #expect(game.phase == .question)
        #expect(game.questionIndex == 1)
        // A tap on last question's screen is ignored.
        let stale = Envelope(message: .input(Input(layoutID: "trivia-q0", value: .button(id: "answer-0"))), seq: 2, t: 1033)
        game.handle(stale, from: context.id("Bo"), now: 1033)
        #expect(!game.lockedIn.contains(context.id("Bo")))

        game.tick(now: 1052)
        game.tick(now: 1059)
        #expect(game.isFinished)
        #expect(context.finished)
        #expect(game.standings.first?.player.name == "Ada")
        if case .waiting(let waiting) = context.layouts[context.id("Ada")]?.content {
            #expect(waiting.message?.hasPrefix("You won") == true)
        }
    }

    @Test func pausesForADroppedPlayerAndResumesWhenTheyReturn() {
        let game = makeGame()
        startAndOpenFirstQuestion(game)
        press(game, "Ada", .button(id: "answer-1"), at: 1006)
        context.setConnected("Bo", false)
        game.tick(now: 1008)
        #expect(game.waitingFor == [context.id("Bo")])
        #expect(game.isPaused)
        #expect(context.layouts[context.id("Ada")]?.id == "trivia-paused")

        // The clock is frozen: a long wait doesn't run the question out.
        game.tick(now: 1100)
        #expect(game.phase == .question)

        context.setConnected("Bo", true)
        game.tick(now: 1101)
        #expect(!game.isPaused)
        #expect(context.layouts[context.id("Bo")]?.id == "trivia-q0")
        #expect(game.questionTimeLeft == 17, "Picks up where it paused")
    }

    @Test func skippedPlayerSitsOut() {
        let game = makeGame()
        startAndOpenFirstQuestion(game)
        context.setConnected("Cy", false)
        game.tick(now: 1006)
        #expect(game.isPaused)
        game.skipWaiting(now: 1010)
        #expect(!game.isPaused)
        press(game, "Ada", .button(id: "answer-1"), at: 1011)
        press(game, "Bo", .button(id: "answer-1"), at: 1011)
        game.tick(now: 1011.1)
        #expect(game.phase == .reveal, "Doesn't wait for the skipped player")
    }

    @Test func manualPauseFreezesTimerAndIgnoresPressesDuringPause() {
        let game = makeGame()
        startAndOpenFirstQuestion(game)
        game.setPaused(true, now: 1010)
        // Pressed before the pause, arrived after: counts, timed at the press.
        press(game, "Ada", .button(id: "answer-1"), at: 1009, arrives: 1011, on: "trivia-q0")
        #expect(game.lockedIn.contains(context.id("Ada")))
        // Pressed during the pause: ignored.
        let late = Envelope(message: .input(Input(layoutID: "trivia-q0", value: .button(id: "answer-1"))), seq: 3, t: 1012)
        game.handle(late, from: context.id("Bo"), now: 1012)
        #expect(!game.lockedIn.contains(context.id("Bo")))

        game.tick(now: 1500)
        #expect(game.phase == .question)
        game.setPaused(false, now: 1500)
        game.tick(now: 1514)
        #expect(game.phase == .question)
        game.tick(now: 1515.1)
        #expect(game.phase == .reveal)
        #expect(context.scores[context.id("Ada")] == 900) // 4 s of 20
    }

    @Test func buzzGoesToTheEarliestPressNotTheFirstArrival() {
        let game = makeGame(.buzzIn)
        startAndOpenFirstQuestion(game)
        #expect(context.layouts[context.id("Bo")]?.content == .bigButton(.init(label: "Buzz!", color: .orange)))

        // Bo's press arrives first, but Cy pressed 40 ms earlier on a slower link.
        press(game, "Bo", .tap, at: 1008.00, arrives: 1008.01)
        press(game, "Cy", .tap, at: 1007.96, arrives: 1008.05)
        game.tick(now: 1008.10)
        #expect(game.buzzer == nil, "Still collecting presses")
        game.tick(now: 1008.20)
        #expect(game.buzzer == context.id("Cy"))
        #expect(context.sounds.contains(.buzz(.yellow)))
        if case .buttons = context.layouts[context.id("Cy")]?.content {} else {
            Issue.record("The buzzer gets the answers")
        }

        // Wrong: Cy loses points and is locked out; the others can buzz again.
        press(game, "Cy", .button(id: "answer-0"), at: 1010)
        #expect(context.scores[context.id("Cy")] == -250)
        #expect(game.lockedOut == [context.id("Cy")])
        #expect(context.layouts[context.id("Ada")]?.content == .bigButton(.init(label: "Buzz!", color: .red)))

        press(game, "Ada", .tap, at: 1011)
        game.tick(now: 1011.2)
        #expect(game.buzzer == context.id("Ada"))
        press(game, "Ada", .button(id: "answer-1"), at: 1012)
        #expect(game.phase == .reveal)
        #expect(context.scores[context.id("Ada")] == 1000)
    }

    @Test func buzzerWhoRunsOutOfTimeIsLockedOutWithoutPenalty() {
        let game = makeGame(.buzzIn)
        startAndOpenFirstQuestion(game)
        press(game, "Ada", .tap, at: 1006)
        game.tick(now: 1006.2)
        game.tick(now: 1014.3)
        #expect(game.lockedOut == [context.id("Ada")])
        #expect(context.scores[context.id("Ada")] == 0)
        #expect(game.phase == .question)
    }

    @Test func countdownFollowsTheQuestionThenTheBuzzerClock() {
        let game = makeGame(.buzzIn)
        game.start(now: 1000)
        #expect(game.countdownTimeLeft == nil, "No countdown during the intro")
        game.tick(now: 1005)
        game.tick(now: 1010)
        #expect(game.countdownTimeLeft == 15)
        press(game, "Ada", .tap, at: 1010)
        game.tick(now: 1010.2)
        game.tick(now: 1013)
        #expect(game.countdownTimeLeft.map { abs($0 - 5.2) < 0.001 } == true, "The buzzer's 8 s")
        press(game, "Ada", .button(id: "answer-1"), at: 1014)
        #expect(game.phase == .reveal)
        #expect(game.countdownTimeLeft == nil)
    }

    @Test func pointsScale() {
        #expect(TriviaGame.points(elapsed: 0, limit: 20) == 1000)
        #expect(TriviaGame.points(elapsed: 20, limit: 20) == 500)
        #expect(TriviaGame.points(elapsed: 99, limit: 20) == 500)
        #expect(TriviaGame.points(elapsed: 3, limit: 20) == 930)
    }

    @Test func botsOnlyPressAnswersAndReady() {
        var rng = SeededGenerator(seed: 7)
        let leaderControls = ControllerLayout(content: .buttons(.init(options: [
            .init(id: "start", label: "Start"), .init(id: "lobby", label: "Back"),
        ])))
        #expect(BotPlayer.choice(for: leaderControls, using: &rng) == nil)
        let ready = ControllerLayout(content: .buttons(.init(options: [.init(id: "ready", label: "I'm ready")])))
        #expect(BotPlayer.choice(for: ready, using: &rng) == .button(id: "ready"))
    }
}

@Suite("Trivia content")
struct TriviaContentTests {
    static let contentDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Content/trivia")

    @Test func everyBundledPackIsValid() throws {
        let files = try FileManager.default.contentsOfDirectory(at: Self.contentDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        #expect(!files.isEmpty)
        var ids: Set<String> = []
        for file in files {
            let pack = try JSONDecoder().decode(TriviaPack.self, from: Data(contentsOf: file))
            #expect(pack.problems.isEmpty, "\(file.lastPathComponent): \(pack.problems)")
            #expect(ids.insert(pack.id).inserted, "Duplicate pack id \(pack.id)")
        }
        #expect(TriviaPack.loadAll(from: Self.contentDirectory).count == files.count)
    }

    @Test func pickingHonorsTopicAndDifficulty() {
        let history = TriviaPack(id: "h", title: "History 1", topic: "History", questions: (0..<9).map {
            TriviaQuestion(id: "q\($0)", prompt: "H\($0)", answers: ["a", "b"], correct: 0, difficulty: $0 % 3 + 1)
        })
        let parks = TriviaPack(id: "p", title: "Parks", questions: (0..<5).map {
            TriviaQuestion(id: "q\($0)", prompt: "P\($0)", answers: ["a", "b"], correct: 0)
        })
        #expect(TriviaPack.topics(in: [parks, history]) == ["History", "Parks"])

        var rng = SeededGenerator(seed: 5)
        let hard = PreparedQuestion.pick(from: [history, parks], count: 3, topic: "History", difficulty: .hard, using: &rng)
        #expect(hard.count == 3)
        #expect(hard.allSatisfy { $0.key.hasPrefix("h/") })
        let hardKeys = Set(["h/q2", "h/q5", "h/q8"])
        #expect(Set(hard.map(\.key)) == hardKeys)

        // Not enough hard ones: fills with the nearest difficulty (medium) before easy.
        let more = PreparedQuestion.pick(from: [history], count: 6, topic: "History", difficulty: .hard, using: &rng)
        #expect(Set(more.map(\.key)) == hardKeys.union(["h/q1", "h/q4", "h/q7"]))
    }

    @Test func pickingShufflesAnswersAndAvoidsRecentQuestions() {
        let pack = TriviaPack(id: "p", title: "P", questions: (0..<6).map {
            TriviaQuestion(id: "q\($0)", prompt: "Q\($0)", answers: ["a\($0)", "b", "c", "d"], correct: 0)
        })
        var rng = SeededGenerator(seed: 3)
        let picked = PreparedQuestion.pick(from: [pack], count: 4, avoiding: ["p/q0", "p/q1"], using: &rng)
        #expect(picked.count == 4)
        #expect(!picked.contains { $0.key == "p/q0" || $0.key == "p/q1" })
        for question in picked {
            #expect(question.correctAnswer.hasPrefix("a"))
        }
    }
}

/// Read aloud: the TV speaks the question before the answer clock starts.
extension TriviaGameTests {

    func makeReadAloudGame(_ mode: TriviaGame.Mode = .everyone) -> TriviaGame {
        let settings = TriviaGame.Settings(mode: mode, questionCount: 2, answerTime: 20, introTime: 5, revealTime: 7, readAloud: true)
        return TriviaGame(settings: settings, questions: Self.questions, context: context)
    }

    @Test func readAloudHoldsTheClockUntilTheQuestionIsRead() {
        let game = makeReadAloudGame()
        startAndOpenFirstQuestion(game)
        #expect(game.isReading)
        #expect(game.countdownTimeLeft == nil, "No ticks while the question is read")
        #expect(game.questionTimeLeft == 20)
        guard case .waiting = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Phones should say Listen while the question is read")
            return
        }
        // A press during the reading doesn't count.
        press(game, "Ada", .button(id: "answer-1"), at: 1006, on: "trivia-q0")
        #expect(game.lockedIn.isEmpty)

        game.finishReading(now: 1009)
        #expect(!game.isReading)
        #expect(game.questionTimeLeft == 20, "The full answer time starts after the reading")
        guard case .buttons = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Answers open once the question is read")
            return
        }
        press(game, "Ada", .button(id: "answer-1"), at: 1009)
        press(game, "Bo", .button(id: "answer-1"), at: 1019)
        press(game, "Cy", .button(id: "answer-0"), at: 1010)
        #expect(context.scores[context.id("Ada")] == 1000, "Speed counts from when the answers opened")
        #expect(context.scores[context.id("Bo")] == 750)
    }

    @Test func readAloudOpensAnywayIfTheNarratorNeverFinishes() {
        let game = makeReadAloudGame()
        startAndOpenFirstQuestion(game)
        let estimate = TriviaGame.readingEstimate(for: Self.questions[0])
        game.tick(now: 1005 + estimate - 0.1)
        #expect(game.isReading)
        game.tick(now: 1005 + estimate)
        #expect(!game.isReading)
    }

    @Test func readingFinishedWhilePausedOpensOnResume() {
        let game = makeReadAloudGame(.buzzIn)
        startAndOpenFirstQuestion(game)
        game.setPaused(true, now: 1006)
        game.finishReading(now: 1007)
        #expect(game.isReading)
        game.setPaused(false, now: 1050)
        game.tick(now: 1050)
        #expect(!game.isReading)
        #expect(game.countdownTimeLeft == 20)
    }

    @Test func spokenTextReadsTheAnswersByName() {
        #expect(TriviaGame.spokenText(for: Self.questions[0]) == "2 + 2? Is it 3, 4, 5, or 22?")
        let noMark = PreparedQuestion(key: "t/3", prompt: "Capital of France", category: nil, answers: ["Paris", "Rome"], correctIndex: 0)
        #expect(TriviaGame.spokenText(for: noMark) == "Capital of France. Is it Paris, or Rome?")
        #expect(TriviaGame.spokenAnswer(for: noMark) == "It's Paris!")
        #expect(TriviaGame.spokenParts(for: noMark) == ["Capital of France.", "Is it Paris, or Rome?"])
    }
}
