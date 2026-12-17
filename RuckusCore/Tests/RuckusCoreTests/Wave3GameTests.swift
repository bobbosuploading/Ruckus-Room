import Foundation
import Testing
@testable import RuckusCore

@MainActor
@Suite("Bluff Stuff, Scribble Chain, Odd One Out")
struct Wave3GameTests {
    static let content = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Content")

    func send(_ game: some PartyGame, _ context: FakeContext, _ name: String, _ value: InputValue, at time: TimeInterval) {
        let id = context.id(name)
        let layoutID = context.layouts[id]?.id ?? "none"
        let envelope = Envelope(message: .input(Input(layoutID: layoutID, value: value)), seq: 1, t: time, from: id)
        game.handle(envelope, from: id, now: time)
    }

    func options(_ context: FakeContext, _ name: String) -> [ControllerLayout.Option] {
        if case .buttons(let buttons) = context.layouts[context.id(name)]?.content { return buttons.options }
        return []
    }

    // MARK: Content

    @Test func bluffAndPlacePacksLoad() throws {
        let bluffFolder = Self.content.appendingPathComponent("bluff")
        let bluffFiles = try FileManager.default.contentsOfDirectory(at: bluffFolder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
        for file in bluffFiles {
            let pack = try JSONDecoder().decode(BluffPack.self, from: Data(contentsOf: file))
            #expect(pack.problems.isEmpty, "\(file.lastPathComponent): \(pack.problems)")
        }
        let bluffs = BluffPack.loadAll(from: bluffFolder)
        #expect(bluffs.count == bluffFiles.count)
        #expect(bluffs.filter { ($0.rating ?? .family) == .family }.flatMap(\.questions).count >= 50)
        #expect(bluffs.filter { $0.rating == .afterDark }.flatMap(\.questions).count >= 35)

        let placeFolder = Self.content.appendingPathComponent("places")
        let placeFiles = try FileManager.default.contentsOfDirectory(at: placeFolder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
        let places = PlacePack.loadAll(from: placeFolder)
        #expect(places.count == placeFiles.count)
        let family = PlacePack.pools(in: places, crowd: .family)
        #expect(family.spicy.isEmpty)
        #expect(family.tame.count >= 40)
        let night = PlacePack.pools(in: places, crowd: .afterDark)
        #expect(night.spicy.count >= 20)
        #expect(Set(night.spicy).isDisjoint(with: night.tame))
    }

    // MARK: Bluff Stuff

    static let question = BluffQuestion(prompt: "A group of crows is called a ____.", answer: "murder")

    @Test func bluffCatchesTheTruthMergesFakesAndScores() throws {
        let context = FakeContext(["Ada", "Bo", "Cy", "Di"])
        let game = BluffGame(settings: .init(questionCount: 1), questions: [PreparedBluff(key: "t/0", question: Self.question)], context: context, rng: SeededGenerator(seed: 5))
        game.start(now: 1000)
        game.tick(now: 1008)
        #expect(game.phase == .writing)

        // The real answer is refused with a note, and the field is cleared.
        send(game, context, "Ada", .text("Murders"), at: 1010)
        #expect(game.fakes[context.id("Ada")] == nil)
        guard case .textInput(let retry) = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Ada should get the field back")
            return
        }
        #expect(retry.feedback == "That's the real answer! Write a fake one.")

        send(game, context, "Ada", .text("flock"), at: 1011)
        send(game, context, "Bo", .text("Flocks"), at: 1011)
        send(game, context, "Cy", .text("caw-caw"), at: 1011)
        send(game, context, "Di", .text("gang"), at: 1012)
        #expect(game.phase == .picking)
        #expect(game.choices.count == 4, "Truth + 3 fakes (Ada's and Bo's matched)")
        let flock = try #require(game.choices.first { $0.authors.contains(context.id("Ada")) })
        #expect(Set(flock.authors) == [context.id("Ada"), context.id("Bo")])
        let truth = try #require(game.choices.first { $0.isTruth })

        // Nobody can pick their own fake.
        #expect(!options(context, "Ada").map(\.id).contains(BluffGame.optionID(flock.id)))
        #expect(options(context, "Cy").count == 3)
        #expect(options(context, "Cy").allSatisfy { $0.id.hasPrefix("answer-") })

        send(game, context, "Ada", .button(id: BluffGame.optionID(truth.id)), at: 1015)
        send(game, context, "Cy", .button(id: BluffGame.optionID(flock.id)), at: 1015)
        let gang = try #require(game.choices.first { $0.authors == [context.id("Di")] })
        send(game, context, "Bo", .button(id: BluffGame.optionID(gang.id)), at: 1015)
        send(game, context, "Di", .button(id: BluffGame.optionID(flock.id)), at: 1016)
        #expect(game.phase == .reveal)
        // Ada: truth 200 + fooled Cy and Di 200. Bo: fooled Cy and Di 200. Di: fooled Bo 100.
        #expect(game.scores[context.id("Ada")] == 400)
        #expect(game.scores[context.id("Bo")] == 200)
        #expect(game.scores[context.id("Di")] == 100)
        #expect(game.scores[context.id("Cy")] == 0)
        game.tick(now: 1016 + 10)
        #expect(game.isFinished)
    }

    @Test func afterDarkBluffsLeanSpicy() {
        let packs = [
            BluffPack(id: "f", title: "F", questions: (0..<10).map { BluffQuestion(prompt: "Family \($0) ____", answer: "a\($0)") }),
            BluffPack(id: "a", title: "A", rating: .afterDark, questions: (0..<10).map { BluffQuestion(prompt: "Spicy \($0) ____", answer: "b\($0)") }),
        ]
        var rng = SeededGenerator(seed: 1)
        let family = PreparedBluff.pick(from: packs, count: 6, crowd: .family, using: &rng)
        #expect(family.allSatisfy { $0.key.hasPrefix("f/") })
        let night = PreparedBluff.pick(from: packs, count: 6, crowd: .afterDark, using: &rng)
        #expect(night.filter { $0.key.hasPrefix("a/") }.count == 4)
    }

    // MARK: Scribble Chain

    @Test func scribbleChainPassesDrawingsAndGuessesAlong() throws {
        let context = FakeContext(["Ada", "Bo", "Cy", "Di"])
        let words = ["cat", "house", "rocket", "pizza"].enumerated().map { PreparedWord(key: "w/\($0.offset)", word: $0.element) }
        let game = ScribbleChainGame(words: words, context: context)
        game.start(now: 1000)
        #expect(game.stepCount == 4)
        game.tick(now: 1008)
        #expect(game.phase == .drawing)

        // Everyone draws their own word.
        guard case .drawCanvas(let pad) = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Ada draws")
            return
        }
        #expect(pad.prompt == "Draw: CAT")
        #expect(pad.actions?.map(\.id).contains("done") == true)
        let line = Stroke(id: 1, color: "#000000", width: 0.01, points: [StrokePoint(x: 0.1, y: 0.1), StrokePoint(x: 0.5, y: 0.5)], isEnd: true)
        send(game, context, "Ada", .strokes([line]), at: 1010)
        for name in ["Ada", "Bo", "Cy", "Di"] { send(game, context, name, .button(id: "done"), at: 1011) }
        #expect(game.phase == .guessing, "Everyone tapped Done")

        // Bo guesses Ada's cat (seats shift by one).
        #expect(game.handler(of: 0, at: 1) == context.id("Bo"))
        #expect(game.drawingToGuess(in: 0) == [line])
        send(game, context, "Bo", .text("Cat"), at: 1013)
        send(game, context, "Cy", .text("barn"), at: 1013)
        send(game, context, "Di", .text("spaceship"), at: 1013)
        game.tick(now: 1011 + 30)
        #expect(game.phase == .drawing, "Ada ran out of time")
        #expect(game.scores[context.id("Bo")] == 100)
        #expect(game.scores[context.id("Ada")] == 100, "The artist scores too")

        // Cy draws Bo's guess of chain 0; Bo draws chain 3 from the original word (Ada never guessed).
        guard case .drawCanvas(let next) = context.layouts[context.id("Cy")]?.content else {
            Issue.record("Cy draws")
            return
        }
        #expect(next.prompt == "Draw: CAT")
        guard case .drawCanvas(let fallback) = context.layouts[context.id("Bo")]?.content else {
            Issue.record("Bo draws")
            return
        }
        #expect(fallback.prompt == "Draw: PIZZA")

        game.tick(now: 1041 + 60)
        #expect(game.phase == .guessing)
        game.tick(now: 1101 + 30)
        #expect(game.phase == .reveal)
        #expect(game.chains.allSatisfy { $0.entries.count == 4 })

        // Playback: one link at a time, then the next chain.
        var t = 1131.0
        for _ in 0..<40 where !game.isFinished {
            t += 6
            game.tick(now: t)
        }
        #expect(game.isFinished)
        #expect(context.finished)
    }

    // MARK: Odd One Out

    @Test func oddOneOutCatchAndLastGuess() throws {
        let context = FakeContext(["Ada", "Bo", "Cy", "Di"])
        let places = ["Beach", "Zoo", "Bank", "Castle", "Farm", "Jungle"]
        let game = OddOneOutGame(settings: .init(rounds: 2, candidateCount: 4), places: places, context: context, rng: SeededGenerator(seed: 9))
        game.start(now: 1000)
        game.tick(now: 1010)
        #expect(game.phase == .questions)
        let odd = try #require(game.oddOne)
        let oddName = context.players.first { $0.id == odd }!.name
        let others = context.players.filter { $0.id != odd }.map(\.name)
        #expect(game.candidates.count == 4)
        #expect(game.candidates.contains(game.place))

        // Insiders see the place; the odd one out sees the list.
        guard case .buttons(let insider) = context.layouts[context.id(others[0])]?.content else {
            Issue.record("Insider card")
            return
        }
        #expect(insider.prompt?.contains(game.place.uppercased()) == true)
        #expect(insider.options.map(\.id) == ["ready"])
        #expect(options(context, oddName).filter { $0.id.hasPrefix("place-") }.count == 4)
        #expect(!options(context, oddName).contains { $0.id.hasPrefix("answer-") }, "Bots never guess the place")

        for name in context.players.map(\.name) { send(game, context, name, .button(id: "ready"), at: 1020) }
        #expect(game.phase == .voting)
        #expect(!options(context, oddName).map(\.id).contains(OddOneOutGame.voteID(for: odd)), "No voting for yourself")
        for name in others { send(game, context, name, .button(id: OddOneOutGame.voteID(for: odd)), at: 1025) }
        send(game, context, oddName, .button(id: OddOneOutGame.voteID(for: context.id(others[0]))), at: 1025)
        #expect(game.phase == .lastGuess)
        #expect(game.accused == odd)

        // A wrong last guess: everyone else scores.
        let wrong = try #require(game.candidates.firstIndex { $0 != game.place })
        send(game, context, oddName, .button(id: OddOneOutGame.placeID(wrong)), at: 1030)
        #expect(game.phase == .reveal)
        #expect(game.outcome == .caught)
        for name in others { #expect(game.scores[context.id(name)] == 200) }
        #expect(game.scores[odd] == 0)

        // Round 2: a new odd one out, who names the place early.
        game.tick(now: 1030 + 10)
        #expect(game.round == 2)
        let second = try #require(game.oddOne)
        #expect(second != odd, "Everyone takes a turn")
        let secondName = context.players.first { $0.id == second }!.name
        let right = try #require(game.candidates.firstIndex(of: game.place))
        send(game, context, secondName, .button(id: OddOneOutGame.placeID(right)), at: 1045)
        #expect(game.outcome == .guessedEarly)
        #expect(game.roundPoints == [second: 300])
        game.tick(now: 1045 + 10)
        #expect(game.isFinished)
    }

    @Test func oddOneOutEscapesOnATie() throws {
        let context = FakeContext(["Ada", "Bo", "Cy", "Di"])
        let game = OddOneOutGame(settings: .init(rounds: 1), places: ["Beach", "Zoo"], context: context, rng: SeededGenerator(seed: 2))
        game.start(now: 1000)
        game.tick(now: 1010)
        let odd = try #require(game.oddOne)
        game.skip(now: 1011)
        #expect(game.phase == .voting)
        let names = context.players.map(\.name)
        // Two votes each for two different players: a tie.
        send(game, context, names[0], .button(id: OddOneOutGame.voteID(for: context.id(names[1]))), at: 1012)
        send(game, context, names[1], .button(id: OddOneOutGame.voteID(for: context.id(names[0]))), at: 1012)
        send(game, context, names[2], .button(id: OddOneOutGame.voteID(for: context.id(names[0]))), at: 1012)
        send(game, context, names[3], .button(id: OddOneOutGame.voteID(for: context.id(names[1]))), at: 1012)
        #expect(game.phase == .reveal)
        #expect(game.accused == nil)
        #expect(game.outcome == .escaped)
        #expect(game.scores[odd] == 300)
    }
}
