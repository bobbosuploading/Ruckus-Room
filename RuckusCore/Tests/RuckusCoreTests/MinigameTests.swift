import Foundation
import Testing
@testable import RuckusCore

@MainActor
@Suite("Minigames")
struct MinigameTests {
    let context = FakeContext(["Ada", "Bo", "Cy"])

    func send(_ game: some PartyGame, _ name: String, _ value: InputValue, at time: TimeInterval) {
        let id = context.id(name)
        let layoutID = context.layouts[id]?.id ?? "none"
        let envelope = Envelope(message: .input(Input(layoutID: layoutID, value: value)), seq: 1, t: time, from: id)
        game.handle(envelope, from: id, now: time)
    }

    // MARK: Tap Frenzy

    /// Intro 1000–1005, ready 1005–1008, tapping 1008–1018.
    func startTapping(_ game: TapFrenzyGame) {
        game.start(now: 1000)
        game.tick(now: 1005)
        #expect(game.phase == .ready)
        game.tick(now: 1008)
        #expect(game.phase == .tapping)
        #expect(context.sounds.last == .go, "Air horn when the tapping starts")
    }

    @Test func tapFrenzyCountsTapsAndKidsGetABonus() {
        context.setKid("Bo")
        let game = TapFrenzyGame(settings: .init(rounds: 1), context: context)
        startTapping(game)
        guard case .bigButton = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Everyone gets the big button")
            return
        }
        for i in 0..<10 { send(game, "Ada", .tap, at: 1008.1 + Double(i) * 0.1) }
        for i in 0..<10 { send(game, "Bo", .tap, at: 1008.1 + Double(i) * 0.1) }
        // Too fast to be a finger: ignored.
        send(game, "Cy", .tap, at: 1009.0)
        send(game, "Cy", .tap, at: 1009.01)
        #expect(game.roundTaps[context.id("Ada")] == 10)
        #expect(game.roundTaps[context.id("Cy")] == 1)

        game.tick(now: 1018)
        #expect(game.phase == .reveal)
        // A tap made just before the buzzer that arrives late still counts.
        let late = Envelope(message: .input(Input(layoutID: "tap-r1", value: .tap)), seq: 2, t: 1017.99, from: context.id("Cy"))
        game.handle(late, from: context.id("Cy"), now: 1018.05)
        #expect(game.roundTaps[context.id("Cy")] == 2)
        #expect(game.scores[context.id("Cy")] == 2)

        #expect(game.scores[context.id("Ada")] == 10)
        #expect(game.scores[context.id("Bo")] == 15)
        game.tick(now: 1023)
        #expect(game.isFinished)
        #expect(context.finished)
    }

    // MARK: Echo

    @Test func echoRoundsGrowAndMistakesCostLives() throws {
        context.setKid("Cy")
        let game = EchoGame(settings: .init(startLength: 3, lives: 1, kidLives: 3), context: context, rng: SeededGenerator(seed: 4))
        game.start(now: 1000)
        game.tick(now: 1005)
        #expect(game.phase == .showing)
        #expect(game.sequence.count == 3)
        #expect(game.lives[context.id("Cy")] == 3)
        if case .waiting = context.layouts[context.id("Ada")]?.content {} else { Issue.record("Watch the TV while it shows") }

        // The TV lights the first pad after a short beat.
        game.tick(now: 1005.7)
        #expect(game.litPad == game.sequence[0])

        game.tick(now: 1009)
        #expect(game.phase == .repeating)
        // The phone shows the same 2 × 2 square pads as the TV, in the same order.
        guard case .buttons(let pads) = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Ada should get the color pads")
            return
        }
        #expect(pads.style == .pads)
        #expect(pads.columns == 2)
        #expect(pads.options.map(\.color) == EchoGame.pads)
        let sequence = game.sequence
        for pad in sequence { send(game, "Ada", .button(id: "pad-\(pad)"), at: 1010) }
        #expect(game.progress[context.id("Ada")] == .done)
        let wrong = (sequence[0] + 1) % EchoGame.pads.count
        send(game, "Bo", .button(id: "pad-\(wrong)"), at: 1010)
        send(game, "Cy", .button(id: "pad-\(wrong)"), at: 1010)
        // Everyone has finished or slipped: the round ends early.
        #expect(game.phase == .roundEnd)
        #expect(game.scores[context.id("Ada")] == 300)
        #expect(game.isOut(context.id("Bo")))
        #expect(!game.isOut(context.id("Cy")), "Kids get extra lives")

        game.tick(now: 1014)
        #expect(game.phase == .showing)
        #expect(game.sequence.count == 4)
        #expect(Array(game.sequence.prefix(3)) == sequence, "The same sequence, one longer")
        #expect(game.progress[context.id("Bo")] == nil, "Bo is out")
    }

    @Test func echoLetsInAPhoneThatWasAsleepAtTheStart() {
        // Cy's phone was locked when the game began, then came back during the intro.
        context.setConnected("Cy", false)
        let game = EchoGame(settings: .init(lives: 1), context: context, rng: SeededGenerator(seed: 2))
        game.start(now: 1000)
        #expect(game.isOut(context.id("Cy")))
        context.setConnected("Cy", true)
        game.tick(now: 1005)
        #expect(game.phase == .showing)
        #expect(game.lives[context.id("Cy")] == 1, "Fresh lives, not out")
        #expect(game.progress[context.id("Cy")] == .working(0))
        #expect(game.players.contains { $0.name == "Cy" })
    }

    @Test func echoEndsWhenEveryoneIsOut() {
        let game = EchoGame(settings: .init(lives: 1), context: context, rng: SeededGenerator(seed: 1))
        game.start(now: 1000)
        game.tick(now: 1005)
        game.tick(now: 1010)
        #expect(game.phase == .repeating)
        game.tick(now: 1030) // nobody answered: everyone runs out of time
        #expect(game.phase == .roundEnd)
        for player in context.players {
            #expect(context.patterns.contains { $0 == (.knockedOut, player.id) }, "Last life gone: the knocked-out buzz")
        }
        #expect(context.sounds.contains(.eliminated))
        game.tick(now: 1034)
        #expect(game.isFinished)
    }

    // MARK: Hot Potato

    @Test func hotPotatoPassesAndPops() throws {
        context.setKid("Cy")
        let game = HotPotatoGame(settings: .init(rounds: 1, shortestFuse: 10, longestFuse: 10), context: context, rng: SeededGenerator(seed: 3))
        game.start(now: 1000)
        game.tick(now: 1005)
        #expect(game.phase == .ready)
        game.tick(now: 1008)
        #expect(game.phase == .passing)
        let first = try #require(game.holder)
        let firstName = context.players.first { $0.id == first }!.name
        guard case .bigButton(let pass) = context.layouts[first]?.content else {
            Issue.record("The holder gets the PASS button")
            return
        }
        #expect(pass.color == context.players.first { $0.id == first }?.color, "In the holder's color, like their glow on the TV")
        // Not-holders can't pass, and holding for a moment is required.
        let other = context.players.first { $0.id != first }!.name
        send(game, other, .tap, at: 1009)
        #expect(game.holder == first)
        send(game, firstName, .tap, at: 1008.1)
        #expect(game.holder == first)
        send(game, firstName, .tap, at: 1009)
        let second = try #require(game.holder)
        #expect(second != first)
        #expect(game.passes == 1)
        #expect(context.patterns.contains { $0 == (.incoming, second) }, "Thump-thump: it landed on you")

        // The fuse ticks on the TV (faster as it heats up) and throbs in the holder's hand.
        for i in 1...40 { game.tick(now: 1009 + Double(i) * 0.2) }
        let fuseTicks = context.sounds.filter { if case .fuseTick = $0 { true } else { false } }
        #expect(fuseTicks.count > 10)
        #expect(context.haptics.contains { $0.1 == second && ($0.0 == .light || $0.0 == .medium) })
        #expect(HotPotatoGame.fuseInterval(heat: 0.9) < HotPotatoGame.fuseInterval(heat: 0.1))

        game.tick(now: 1018)
        #expect(game.phase == .popped)
        #expect(game.lastPopped == second)
        #expect(context.patterns.contains { $0 == (.explosion, second) }, "The big shake goes to whoever was holding it")
        #expect(!context.patterns.contains { $0.0 == .explosion && $0.1 != second })
        #expect(context.sounds.last == .explosion)
        for player in context.players where player.id != second {
            #expect(context.haptics.contains { $0 == (.success, player.id) }, "Survivors get a happy buzz")
        }
        #expect(game.scores[second] == 0)
        for player in context.players where player.id != second {
            #expect(game.scores[player.id] == (player.kid ? 150 : 100))
        }
        game.tick(now: 1023)
        #expect(game.isFinished)
    }

    // MARK: Bots

    @Test func botsPlayTheMinigames() {
        var rng = SeededGenerator(seed: 5)
        let potato = ControllerLayout(id: "potato-r1-p3", content: .bigButton(.init(label: "🥔 PASS!")))
        let mash = ControllerLayout(id: "tap-r2", content: .bigButton(.init(label: "TAP!")))
        let pads = ControllerLayout(id: "echo-r1", content: .buttons(.init(options: (0..<4).map { .init(id: "pad-\($0)", label: "Pad") }, columns: 2, style: .pads)))
        // Always pass and always tap, never "maybe" like a buzzer.
        for _ in 0..<20 {
            #expect(BotPlayer.choice(for: potato, using: &rng) == .tap)
            #expect(BotPlayer.choice(for: mash, using: &rng) == .tap)
        }
        if case .button(let id) = BotPlayer.choice(for: pads, using: &rng) {
            #expect(id.hasPrefix("pad-"))
        } else {
            Issue.record("Bots should tap an Echo pad")
        }
    }
}
