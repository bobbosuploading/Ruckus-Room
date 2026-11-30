import Testing
@testable import RuckusCore

@Suite("Game clock")
struct GameClockTests {
    @Test func freezesWhilePaused() {
        var clock = GameClock(startingAt: 100)
        #expect(clock.time(at: 105) == 5)
        clock.pause(at: 105)
        #expect(clock.time(at: 130) == 5)
        // A press just before the pause still maps to its real moment.
        #expect(clock.time(at: 104) == 4)
        clock.resume(at: 130)
        #expect(clock.time(at: 131) == 6)
    }

    @Test func standingsShareTiedPlaces() {
        let a = Player(id: PlayerID("a"), name: "A", color: .red)
        let b = Player(id: PlayerID("b"), name: "B", color: .blue)
        let c = Player(id: PlayerID("c"), name: "C", color: .green)
        let ranked = Standing.rank([a, b, c], scores: [a.id: 500, b.id: 900, c.id: 500])
        #expect(ranked.map(\.player.name) == ["B", "A", "C"])
        #expect(ranked.map(\.place) == [1, 2, 2])
        #expect(Standing.ordinal(1) == "1st")
        #expect(Standing.ordinal(12) == "12th")
        #expect(Standing.ordinal(23) == "23rd")
    }

    @Test func seededGeneratorRepeats() {
        var a = SeededGenerator(seed: 42), b = SeededGenerator(seed: 42)
        #expect((0..<5).map { _ in a.next() } == (0..<5).map { _ in b.next() })
    }
}
