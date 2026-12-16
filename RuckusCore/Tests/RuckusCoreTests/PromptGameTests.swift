import Foundation
import Testing
@testable import RuckusCore

@MainActor
@Suite("Party prompts")
struct PromptGameTests {
    static let contentDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Content/prompts")

    static func prompts(_ count: Int, prefix: String = "p") -> [PreparedPrompt] {
        (0..<count).map { PreparedPrompt(key: "t/\($0)", text: "\(prefix) prompt \($0)") }
    }

    func send(_ game: some PartyGame, _ context: FakeContext, _ name: String, _ value: InputValue, at time: TimeInterval) {
        let id = context.id(name)
        let layoutID = context.layouts[id]?.id ?? "none"
        let envelope = Envelope(message: .input(Input(layoutID: layoutID, value: value)), seq: 1, t: time, from: id)
        game.handle(envelope, from: id, now: time)
    }

    // MARK: Content

    @Test func everyPromptPackLoadsAndEachGameHasFamilyAndAfterDark() throws {
        let files = try FileManager.default.contentsOfDirectory(at: Self.contentDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        for file in files {
            let pack = try JSONDecoder().decode(PromptPack.self, from: Data(contentsOf: file))
            #expect(pack.problems.isEmpty, "\(file.lastPathComponent): \(pack.problems)")
        }
        let packs = PromptPack.loadAll(from: Self.contentDirectory)
        #expect(packs.count == files.count)
        #expect(Set(packs.map(\.id)).count == packs.count, "Pack ids are unique")
        for kind in PromptGameKind.allCases {
            let family = packs.filter { $0.game == kind && ($0.rating ?? .family) == .family }.flatMap(\.prompts)
            let afterDark = packs.filter { $0.game == kind && $0.rating == .afterDark }.flatMap(\.prompts)
            #expect(family.count >= 50, "\(kind): \(family.count) family prompts")
            #expect(afterDark.count >= 40, "\(kind): \(afterDark.count) After Dark prompts")
        }
    }

    @Test func afterDarkMixesInFamilyPromptsAndFamilyNeverSeesAfterDark() {
        let packs = [
            PromptPack(id: "fam", title: "F", game: .mostLikely, prompts: (0..<20).map { "family \($0)" }),
            PromptPack(id: "ad", title: "A", game: .mostLikely, rating: .afterDark, prompts: (0..<20).map { "spicy \($0)" }),
            PromptPack(id: "other", title: "O", game: .faceOff, prompts: ["not this game"]),
        ]
        var rng = SeededGenerator(seed: 3)
        let family = PreparedPrompt.pick(from: packs, game: .mostLikely, count: 15, crowd: .family, using: &rng)
        #expect(family.count == 15)
        #expect(family.allSatisfy { $0.text.hasPrefix("family") })

        let night = PreparedPrompt.pick(from: packs, game: .mostLikely, count: 12, crowd: .afterDark, using: &rng)
        #expect(night.filter(\.isAfterDark).count == 8, "Two After Dark prompts to every family one")
        #expect(Set(night.map(\.key)).count == 12)

        // Recently used prompts go last.
        let recent = Set((0..<18).map { "fam/\($0)" })
        let fresh = PreparedPrompt.pick(from: packs, game: .mostLikely, count: 2, crowd: .family, avoiding: recent, using: &rng)
        #expect(Set(fresh.map(\.key)) == ["fam/18", "fam/19"])
    }

    // MARK: Answer matching

    @Test func sameBrainGroupsMatchingAnswers() {
        #expect(AnswerGrouper.same("Pancakes", "the pancake"))
        #expect(AnswerGrouper.same("berries", "Berry"))
        #expect(AnswerGrouper.same("spaghetti", "spagetti"), "One typo in a long word")
        #expect(!AnswerGrouper.same("cat", "car"))
        #expect(!AnswerGrouper.same("", "anything"))

        let groups = AnswerGrouper.group([
            ("a", "Pancakes"), ("b", "waffles"), ("c", "pancake"), ("d", "The pancakes"), ("e", "Waffle"), ("f", "toast"), ("g", "  "),
        ])
        #expect(groups.count == 3, "Blank answers are dropped")
        #expect(groups[0].members == ["a", "c", "d"])
        #expect(groups[0].label == "Pancakes")
        #expect(groups[1].members == ["b", "e"])
        #expect(groups[2].members == ["f"])
    }

    // MARK: Face Off

    /// Answers every prompt a player has, as long as their phone shows a text field.
    func answerAll(_ game: FaceOffGame, _ context: FakeContext, _ name: String, at time: TimeInterval) {
        var guardCount = 0
        while case .textInput = context.layouts[context.id(name)]?.content, guardCount < 4 {
            send(game, context, name, .text("\(name) says hi \(guardCount)"), at: time)
            guardCount += 1
        }
    }

    @Test func faceOffPairsVotesAndSweeps() throws {
        let context = FakeContext(["Ada", "Bo", "Cy", "Di"])
        let game = FaceOffGame(settings: .init(rounds: 1), prompts: Self.prompts(4), context: context, rng: SeededGenerator(seed: 7))
        game.start(now: 1000)
        #expect(game.phase == .intro)
        game.tick(now: 1007)
        #expect(game.phase == .answering)
        #expect(game.matchups.count == 2)
        #expect(Set(game.matchups.flatMap(\.players)).count == 4, "Everyone answers once with an even count")
        guard case .textInput(let input) = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Ada should get a text field")
            return
        }
        #expect(game.matchups.contains { $0.prompt.text == input.prompt })

        for name in ["Ada", "Bo", "Cy"] { answerAll(game, context, name, at: 1010) }
        #expect(game.phase == .answering)
        answerAll(game, context, "Di", at: 1011)
        #expect(game.phase == .voting, "Everyone answered: straight to the vote")

        // Authors wait; the other two vote.
        let first = try #require(game.current)
        let voters = game.voters.map(\.name)
        #expect(voters.count == 2)
        for author in first.players {
            let name = context.players.first { $0.id == author }!.name
            if case .waiting = context.layouts[author]?.content {} else { Issue.record("\(name) can't vote on their own answer") }
        }
        guard case .buttons(let ballot) = context.layouts[context.id(voters[0])]?.content else {
            Issue.record("Voters get the two answers")
            return
        }
        #expect(ballot.options.map(\.id) == ["answer-a", "answer-b"])
        #expect(ballot.options[0].label == first.answers[first.players[0]])

        for voter in voters { send(game, context, voter, .button(id: "answer-a"), at: 1015) }
        #expect(game.phase == .reveal)
        let revealed = try #require(game.current)
        #expect(revealed.isSweep)
        #expect(revealed.points[first.players[0]] == 2 * 100 + 250)
        #expect(revealed.points[first.players[1]] == 0)
        #expect(game.scores[first.players[0]] == 450)

        // Next pair: split vote, no sweep.
        game.tick(now: 1015 + 7)
        #expect(game.phase == .voting)
        #expect(game.currentIndex == 1)
        let second = game.voters.map(\.name)
        send(game, context, second[0], .button(id: "answer-a"), at: 1023)
        send(game, context, second[1], .button(id: "answer-b"), at: 1023)
        #expect(game.phase == .reveal)
        #expect(game.current?.isSweep == false)
        #expect(game.current?.winners.count == 2)

        game.tick(now: 1023 + 7)
        #expect(game.isFinished)
        #expect(context.finished)
    }

    @Test func faceOffOddCountDoublesUpAndMissingAnswersForfeit() throws {
        let context = FakeContext(["Ada", "Bo", "Cy"])
        let game = FaceOffGame(settings: .init(rounds: 2), prompts: Self.prompts(4), context: context, rng: SeededGenerator(seed: 1))
        game.start(now: 1000)
        game.tick(now: 1007)
        #expect(game.matchups.count == 2)
        let counts = Dictionary(grouping: game.matchups.flatMap(\.players), by: { $0 }).mapValues(\.count)
        #expect(counts.values.sorted() == [1, 1, 2], "One player answers twice")
        let doubled = try #require(counts.first { $0.value == 2 }?.key)
        let doubledName = context.players.first { $0.id == doubled }!.name
        guard case .textInput(let input) = context.layouts[doubled]?.content else {
            Issue.record("Text field")
            return
        }
        #expect(input.feedback == "You have 2 prompts this round.")
        #expect(game.multiplier == 1)

        // Only the double-up player answers; time runs out.
        answerAll(game, context, doubledName, at: 1010)
        game.tick(now: 1007 + 75)
        // Each matchup has a lone answer: it wins without a vote.
        #expect(game.phase == .reveal)
        #expect(game.current?.points[doubled] == 100)

        game.tick(now: 1082 + 7)
        #expect(game.phase == .reveal)
        game.tick(now: 1089 + 7)
        #expect(game.phase == .intro)
        #expect(game.round == 2)
        #expect(game.multiplier == 2, "Last round counts double")
        game.tick(now: 1096 + 4)
        #expect(game.phase == .answering)
        let again = Dictionary(grouping: game.matchups.flatMap(\.players), by: { $0 }).mapValues(\.count)
        #expect(again[doubled] == 1, "The extra prompt moves to someone else")
    }

    // MARK: Same Brain

    @Test func sameBrainScoresMatches() {
        let context = FakeContext(["Ada", "Bo", "Cy", "Di"])
        let game = SameBrainGame(settings: .init(promptCount: 2), prompts: Self.prompts(5), context: context)
        #expect(game.prompts.count == 2)
        game.start(now: 1000)
        game.tick(now: 1007)
        #expect(game.phase == .answering)
        send(game, context, "Ada", .text("Pancakes"), at: 1010)
        send(game, context, "Ada", .text("Changed my mind"), at: 1010)
        #expect(game.answers[context.id("Ada")] == "Pancakes", "First answer sticks")
        if case .waiting(let w) = context.layouts[context.id("Ada")]?.content {
            #expect(w.message?.contains("Pancakes") == true)
        } else {
            Issue.record("Locked in screen")
        }
        send(game, context, "Bo", .text("pancake"), at: 1011)
        send(game, context, "Cy", .text("the pancakes!"), at: 1012)
        send(game, context, "Di", .text("waffles"), at: 1013)
        #expect(game.phase == .reveal, "Everyone answered")
        #expect(game.groups.count == 2)
        // Two others matched each pancake: 200, plus 100 for the biggest group.
        #expect(game.roundPoints[context.id("Ada")] == 300)
        #expect(game.roundPoints[context.id("Di")] == 0)

        game.tick(now: 1013 + 9)
        #expect(game.phase == .answering)
        #expect(game.promptIndex == 1)
        send(game, context, "Ada", .text("red"), at: 1025)
        send(game, context, "Bo", .text("red"), at: 1025)
        send(game, context, "Cy", .text("blue"), at: 1025)
        send(game, context, "Di", .text("blue"), at: 1025)
        #expect(game.roundPoints[context.id("Cy")] == 100, "Tied biggest groups get no bonus")
        game.tick(now: 1025 + 9)
        #expect(game.isFinished)
        #expect(game.scores[context.id("Ada")] == 400)
    }

    // MARK: Who's Most Likely

    @Test func mostLikelyScoresVotingWithTheRoom() throws {
        let context = FakeContext(["Ada", "Bo", "Cy"])
        let game = MostLikelyGame(settings: .init(promptCount: 1), prompts: Self.prompts(3), context: context)
        game.start(now: 1000)
        game.tick(now: 1007)
        #expect(game.phase == .voting)
        guard case .buttons(let ballot) = context.layouts[context.id("Bo")]?.content else {
            Issue.record("Everyone gets the players to vote for")
            return
        }
        #expect(ballot.options.count == 3, "You can vote for yourself")
        #expect(ballot.options.allSatisfy { $0.id.hasPrefix("answer-") })
        #expect(ballot.options.first?.color == context.players[0].color, "Buttons in each player's color")

        let ada = MostLikelyGame.optionID(for: context.id("Ada"))
        send(game, context, "Ada", .button(id: MostLikelyGame.optionID(for: context.id("Bo"))), at: 1010)
        send(game, context, "Bo", .button(id: ada), at: 1010)
        #expect(game.phase == .voting)
        send(game, context, "Cy", .button(id: ada), at: 1011)
        #expect(game.phase == .reveal)
        #expect(game.picked == [context.id("Ada")])
        #expect(game.scores[context.id("Bo")] == 100)
        #expect(game.scores[context.id("Cy")] == 100)
        #expect(game.scores[context.id("Ada")] == 0, "Being picked scores nothing")
        #expect(game.mostPicked?.player == context.id("Ada"))
        game.tick(now: 1011 + 7)
        #expect(game.isFinished)
    }

    @Test func botsVoteAndAnswerInPromptGames() throws {
        let context = FakeContext(["Ada", "Bo", "Cy"])
        let game = MostLikelyGame(settings: .init(promptCount: 1), prompts: Self.prompts(1), context: context)
        game.start(now: 1000)
        game.tick(now: 1007)
        var rng = SeededGenerator(seed: 2)
        let layout = try #require(context.layouts[context.id("Bo")])
        guard case .button(let id) = BotPlayer.choice(for: layout, using: &rng) else {
            Issue.record("Bots vote")
            return
        }
        #expect(id.hasPrefix("answer-"))
    }
}
