import Foundation
import Testing
@testable import RuckusCore

@MainActor
@Suite("Pachisi")
struct PachisiGameTests {
    func makeGame(_ context: FakeContext, pieces: Int = 2, teams: Int? = nil, surprises: Bool = false) -> PachisiGame {
        let settings = PachisiGame.Settings(piecesPerSide: pieces, teamCount: teams, introTime: 5, surprises: surprises)
        return PachisiGame(settings: settings, context: context, rng: SeededGenerator(seed: 7))
    }

    func tapRoll(_ game: PachisiGame, _ context: FakeContext, at time: TimeInterval) {
        guard let roller = game.roller else { return }
        let layoutID = context.layouts[roller]?.id ?? "none"
        let envelope = Envelope(message: .input(Input(layoutID: layoutID, value: .tap)), seq: 1, t: time, from: roller)
        game.handle(envelope, from: roller, now: time)
    }

    func press(_ game: PachisiGame, _ context: FakeContext, _ name: String, _ button: String, at time: TimeInterval) {
        let id = context.id(name)
        let layoutID = context.layouts[id]?.id ?? "none"
        let envelope = Envelope(message: .input(Input(layoutID: layoutID, value: .button(id: button))), seq: 1, t: time, from: id)
        game.handle(envelope, from: id, now: time)
    }

    /// Ticks in small steps until `done`, tapping Roll! for whoever's rolling. Returns the time reached.
    @discardableResult
    func run(_ game: PachisiGame, _ context: FakeContext, from start: TimeInterval, until done: () -> Bool) -> TimeInterval {
        var t = start
        var steps = 0
        while !done(), steps < 20_000 {
            steps += 1
            t += 0.1
            if game.phase == .rolling, game.roller != nil { tapRoll(game, context, at: t) }
            game.tick(now: t)
        }
        return t
    }

    static func side(_ id: Int, board: Int, _ pieces: [Int?]) -> PachisiGame.Side {
        PachisiGame.Side(id: id, boardSide: board, members: [PlayerID("p\(id)")], color: PlayerColor.allCases[id], name: "P\(id)", pieces: pieces)
    }

    // MARK: Board

    @Test func trackIsOneUnbrokenLoop() {
        let track = PachisiBoard.track
        #expect(track.count == 52)
        #expect(Set(track).count == 52)
        for (index, cell) in track.enumerated() {
            let next = track[(index + 1) % track.count]
            // Next door, or a diagonal hop round one of the four inner corners.
            #expect(max(abs(cell.x - next.x), abs(cell.y - next.y)) == 1, "Square \(index) isn't next to square \(index + 1)")
        }
    }

    @Test func homeLanesTurnOffTheLoopIntoTheMiddle() {
        for side in 0..<4 {
            let turn = PachisiBoard.cell(side: side, progress: PachisiBoard.lastLoopProgress)!
            let first = PachisiBoard.cell(side: side, progress: PachisiBoard.lastLoopProgress + 1)!
            #expect(abs(turn.x - first.x) + abs(turn.y - first.y) == 1)
            let last = PachisiBoard.cell(side: side, progress: PachisiBoard.home - 1)!
            #expect(abs(last.x - 7) + abs(last.y - 7) == 2, "Lane ends next to the center")
            #expect(!PachisiBoard.track.contains(first))
            #expect(PachisiBoard.cell(side: side, progress: PachisiBoard.home) == nil)
        }
        // Each side starts just outside its own yard.
        #expect(PachisiBoard.track[PachisiBoard.startIndex(side: 1)] == GridPoint(8, 1))
        #expect(PachisiBoard.track[PachisiBoard.startIndex(side: 2)] == GridPoint(13, 8))
        #expect(PachisiBoard.track[PachisiBoard.startIndex(side: 3)] == GridPoint(6, 13))
    }

    // MARK: Teams

    @Test func upToFourPlayEachForThemselves() {
        let context = FakeContext(["Ada", "Bo", "Cy"])
        let teams = PachisiGame.makeTeams(context.players, teamCount: nil)
        #expect(teams.map { $0.map(\.name) } == [["Ada"], ["Bo"], ["Cy"]])
    }

    @Test func bigGroupsMakeFourTeams() {
        let context = FakeContext(["Ada", "Bo", "Cy", "Di", "Eve", "Flo"])
        let teams = PachisiGame.makeTeams(context.players, teamCount: nil)
        #expect(teams.map { $0.map(\.name) } == [["Ada", "Eve"], ["Bo", "Flo"], ["Cy"], ["Di"]])
        let two = PachisiGame.makeTeams(context.players, teamCount: 2)
        #expect(two.map { $0.map(\.name) } == [["Ada", "Cy", "Eve"], ["Bo", "Di", "Flo"]])
    }

    @Test func twoSidesSitAcrossFromEachOther() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context)
        game.start(now: 1000)
        #expect(game.sides.map(\.boardSide) == [0, 2])
        #expect(game.sides.map(\.name) == ["Ada", "Bo"])
    }

    // MARK: Rules

    @Test func piecesComeOutOnOneOrSix() {
        let sides = [Self.side(0, board: 0, [nil, nil]), Self.side(1, board: 2, [nil, nil])]
        for roll in 1...6 {
            let moves = PachisiGame.moves(for: 0, roll: roll, sides: sides, enterRolls: [1, 6])
            #expect(moves.isEmpty == !(roll == 1 || roll == 6))
        }
        let moves = PachisiGame.moves(for: 0, roll: 6, sides: sides, enterRolls: [1, 6])
        #expect(moves.allSatisfy { $0.enters && $0.to == 0 })
        #expect(PachisiGame.distinct(moves).count == 1, "Both yard pieces are the same choice")
    }

    @Test func noExactRollNeededToGetHome() {
        let sides = [Self.side(0, board: 0, [54, PachisiBoard.home])]
        let moves = PachisiGame.moves(for: 0, roll: 6, sides: sides, enterRolls: [6])
        #expect(moves.count == 1, "Pieces already home can't move")
        #expect(moves[0].to == PachisiBoard.home)
        #expect(moves[0].reachesHome)
    }

    @Test func landingOnSomeoneBumpsThem() {
        // Side 2 starts at loop square 26; its piece 1 square along sits on loop square 27,
        // which is side 0's progress 27.
        let sides = [Self.side(0, board: 0, [24, nil]), Self.side(1, board: 2, [1, nil])]
        let moves = PachisiGame.moves(for: 0, roll: 3, sides: sides, enterRolls: [6])
        #expect(moves.first?.bumps == [.init(side: 1, piece: 0)])
    }

    @Test func nobodyGetsBumpedOnStarsOrStarts() {
        // Loop square 26 is side 2's start; 34 is a star.
        let onStart = [Self.side(0, board: 0, [23, nil]), Self.side(1, board: 2, [0, nil])]
        #expect(PachisiGame.moves(for: 0, roll: 3, sides: onStart, enterRolls: [6]).first?.bumps == [])
        let onStar = [Self.side(0, board: 0, [31, nil]), Self.side(1, board: 2, [8, nil])]
        #expect(PachisiBoard.safeIndices.contains(34))
        #expect(PachisiGame.moves(for: 0, roll: 3, sides: onStar, enterRolls: [6]).first?.bumps == [])
    }

    @Test func theTVPrefersBumpsThenHomeThenComingOut() {
        let sides = [Self.side(0, board: 0, [24, 53, nil]), Self.side(1, board: 2, [1, nil])]
        let moves = PachisiGame.moves(for: 0, roll: 3, sides: sides, enterRolls: [3])
        #expect(PachisiGame.bestMove(moves)?.piece == 0)
        let noBump = PachisiGame.moves(for: 0, roll: 3, sides: [Self.side(0, board: 0, [10, 53, nil])], enterRolls: [3])
        #expect(PachisiGame.bestMove(noBump)?.piece == 1)
    }

    // MARK: Turns

    @Test func rollerGetsTheRollButtonAndOthersWatch() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context)
        game.start(now: 1000)
        #expect(game.phase == .intro)
        game.tick(now: 1005)
        #expect(game.phase == .rolling)
        #expect(game.roller == context.id("Ada"))
        guard case .bigButton(let button) = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Roller should get the big Roll! button")
            return
        }
        #expect(button.label == "Roll!")
        #expect(button.color == .red)
        #expect(button.shape == .die, "Drawn like the TV's die")
        #expect(context.layouts[context.id("Bo")].map { if case .waiting = $0.content { true } else { false } } == true)
        // Bo can't roll for Ada.
        let envelope = Envelope(message: .input(Input(layoutID: context.layouts[context.id("Ada")]!.id, value: .tap)), seq: 1, t: 1006, from: context.id("Bo"))
        game.handle(envelope, from: context.id("Bo"), now: 1006)
        #expect(game.die == nil)
    }

    @Test func aSixBringsAPieceOutAndRollsAgain() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context)
        game.riggedRoll = { _ in 6 }
        game.start(now: 1000)
        game.tick(now: 1005)
        tapRoll(game, context, at: 1006)
        #expect(game.die == 6)
        #expect(game.phase == .rolled, "Only one choice: the TV moves it")
        game.tick(now: 1007.3)
        #expect(game.phase == .moving)
        #expect(game.sides[0].pieces[0] == 0)
        game.tick(now: 1007.6)
        #expect(game.phase == .landed)
        game.tick(now: 1008.7)
        #expect(game.phase == .rolling)
        #expect(game.turnSide == 0, "A 6 rolls again")
        guard case .bigButton(let button) = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Ada should roll again")
            return
        }
        #expect(button.label == "Roll again!")
    }

    @Test func rollerPicksWhenThereIsAChoice() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context)
        var rolls = [6, 1]
        game.riggedRoll = { _ in rolls.isEmpty ? 2 : rolls.removeFirst() }
        game.start(now: 1000)
        game.tick(now: 1005)
        tapRoll(game, context, at: 1006)
        run(game, context, from: 1006) { game.phase == .choosing }
        #expect(game.die == 1)
        guard case .buttons(let buttons) = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Ada should pick a piece")
            return
        }
        #expect(buttons.options.map(\.id) == ["piece-0", "piece-1"])
        #expect(buttons.options.map(\.label) == ["Piece 1", "Piece 2: come out"])
        #expect(buttons.options.map(\.badge) == ["1", "2"], "Numbered like the pieces on the TV")
        #expect(buttons.options.allSatisfy { $0.badgeStyle == .piece && $0.color == .red })
        #expect(game.movablePieces == [0, 1])
        press(game, context, "Ada", "piece-1", at: game.gameTime + 1000 + 0.1)
        #expect(game.phase == .moving)
        #expect(game.sides[0].pieces == [0, 0])
    }

    @Test func choosingTimesOutToTheTVsPick() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context)
        var rolls = [6, 1]
        game.riggedRoll = { _ in rolls.isEmpty ? 2 : rolls.removeFirst() }
        game.start(now: 1000)
        let t = run(game, context, from: 1000) { game.phase == .choosing }
        game.tick(now: t + 26)
        #expect(game.phase == .moving)
        #expect(game.sides[0].pieces[1] == 0, "Coming out beats a one-square hop")
    }

    @Test func teammatesTakeTurnsRolling() {
        let context = FakeContext(["Ada", "Bo", "Cy", "Di", "Eve", "Flo"])
        let game = makeGame(context)
        game.riggedRoll = { _ in 2 } // nothing can come out, so turns go by quickly
        game.start(now: 1000)
        #expect(game.sides.count == 4)
        var rollers: [String] = []
        var t: TimeInterval = 1000
        while rollers.count < 6 {
            t = run(game, context, from: t) { game.phase == .rolling }
            rollers.append(context.players.first { $0.id == game.roller }?.name ?? "?")
            tapRoll(game, context, at: t)
        }
        #expect(rollers == ["Ada", "Bo", "Cy", "Di", "Eve", "Flo"])
        #expect(game.sides[0].name == "Ada & Eve")
    }

    @Test func aTeammateTakesOverWhenTheRollerDrops() {
        let context = FakeContext(["Ada", "Bo", "Cy", "Di", "Eve"])
        let game = makeGame(context)
        game.start(now: 1000)
        game.tick(now: 1005)
        #expect(game.roller == context.id("Ada"))
        context.setConnected("Ada", false)
        game.tick(now: 1006)
        #expect(game.roller == context.id("Eve"))
        #expect(!game.isPaused)
        guard case .bigButton = context.layouts[context.id("Eve")]?.content else {
            Issue.record("Eve should get the Roll! button")
            return
        }
    }

    @Test func aDroppedSoloPlayerPausesThenTheTVRollsForThem() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context)
        game.riggedRoll = { _ in 2 }
        game.start(now: 1000)
        game.tick(now: 1005)
        context.setConnected("Ada", false)
        game.tick(now: 1006)
        #expect(game.waitingFor == [context.id("Ada")])
        #expect(game.isPaused)
        game.skipWaiting(now: 1010)
        #expect(!game.isPaused)
        #expect(game.roller == nil, "The TV rolls for Ada")
        game.tick(now: 1012)
        #expect(game.die == 2)
        // Back again: Ada rolls for herself next time.
        context.setConnected("Ada", true)
        let t = run(game, context, from: 1012) { game.phase == .rolling && game.turnSide == 0 }
        #expect(game.roller == context.id("Ada"))
        #expect(t > 1012)
    }

    @Test func firstSideHomeWins() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context, pieces: 1)
        game.riggedRoll = { side in side == 0 ? 6 : 2 }
        game.start(now: 1000)
        run(game, context, from: 1000) { game.isFinished }
        #expect(game.isFinished)
        #expect(game.winner == 0)
        #expect(context.finished)
        #expect(context.scores[context.id("Ada")] == PachisiBoard.home + 1 + 100)
        #expect(context.scores[context.id("Bo")] == 0)
        #expect(game.standings.first?.player.name == "Ada")
        #expect(game.resultsTitle == nil)
        if case .waiting(let waiting) = context.layouts[context.id("Ada")]?.content {
            #expect(waiting.message == "You won! 🎉")
        } else {
            Issue.record("Ada should see the result")
        }
    }

    @Test func teamWinsGetATeamHeadline() {
        let context = FakeContext(["Ada", "Bo", "Cy", "Di"])
        let game = makeGame(context, pieces: 1, teams: 2)
        game.riggedRoll = { side in side == 0 ? 6 : 2 }
        game.start(now: 1000)
        run(game, context, from: 1000) { game.isFinished }
        #expect(game.winner == 0)
        #expect(game.resultsTitle == "Ada & Cy win!")
        #expect(context.scores[context.id("Cy")] == context.scores[context.id("Ada")])
    }

    @Test func pauseFreezesTheRollClock() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context)
        game.start(now: 1000)
        game.tick(now: 1005)
        game.setPaused(true, now: 1006)
        game.tick(now: 1100)
        #expect(game.die == nil, "No auto-roll while paused")
        game.setPaused(false, now: 1100)
        game.tick(now: 1140)
        #expect(game.die != nil, "Rolls for you after 40 s of play time")
    }

    // MARK: Knockouts and surprises

    @Test func surpriseSquaresAreOnTheLoopAndNeverSafe() {
        #expect(PachisiBoard.surpriseIndices.count == 8)
        #expect(PachisiBoard.surpriseIndices.isDisjoint(with: PachisiBoard.safeIndices))
        #expect(PachisiBoard.surpriseIndices.allSatisfy { (0..<PachisiBoard.trackLength).contains($0) })
        let context = FakeContext(["Ada", "Bo"])
        let off = makeGame(context, surprises: false)
        off.start(now: 1000)
        #expect(off.surpriseSquares.isEmpty)
        let on = makeGame(context, surprises: true)
        on.start(now: 1000)
        #expect(on.surpriseSquares == PachisiBoard.surpriseIndices)
    }

    @Test func aKnockoutIsABigMoment() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context, pieces: 1)
        game.riggedRoll = { _ in 3 }
        game.start(now: 1000)
        // Bo's piece is 1 along from loop square 26, on square 27: Ada's progress 27.
        game.placePieces([24], forSide: 0)
        game.placePieces([1], forSide: 1)
        run(game, context, from: 1000) { game.phase == .landed }
        #expect(game.sides[1].pieces == [nil])
        #expect(game.sides[0].pieces == [27])
        #expect(game.knockoutCount == 1)
        #expect(game.timesKnockedOut[1] == [1])
        #expect(game.lastEvent == .bumped(by: 0, sides: [1]))
        #expect(context.sounds.contains(.knockout))
        #expect(context.sounds.contains(.diceRoll))
        #expect(game.timeLeft > 2, "The knockout holds the screen a little longer")
    }

    @Test func zoomAheadHopsThreeMore() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context, pieces: 1, surprises: true)
        game.riggedRoll = { _ in 4 }
        game.riggedSurprise = .zoomAhead
        game.start(now: 1000)
        game.placePieces([0], forSide: 0)
        run(game, context, from: 1000) { game.phase == .surprise }
        #expect(game.sides[0].pieces == [4])
        #expect(game.surprise == .zoomAhead)
        #expect(game.surpriseRevealed)
        #expect(context.sounds.contains(.surprise))
        run(game, context, from: 1000 + game.gameTime) { game.phase == .landed }
        #expect(game.sides[0].pieces == [7])
    }

    @Test func rollAgainSurpriseGivesAnotherRoll() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context, pieces: 1, surprises: true)
        game.riggedRoll = { _ in 4 }
        game.riggedSurprise = .rollAgain
        game.start(now: 1000)
        game.placePieces([0], forSide: 0)
        let t = run(game, context, from: 1000) { game.phase == .surprise }
        game.tick(now: t + 3)
        game.tick(now: t + 4)
        #expect(game.phase == .rolling)
        #expect(game.turnSide == 0, "Ada rolls again even though she didn't roll a 6")
        guard case .bigButton(let button) = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Ada should roll again")
            return
        }
        #expect(button.label == "Roll again!")
    }

    @Test func swapTradesPlacesWithSomeoneAhead() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context, pieces: 1, surprises: true)
        game.riggedRoll = { _ in 2 }
        game.riggedSurprise = .swap
        game.start(now: 1000)
        // Bo's piece 10 along from square 26 is on square 36: Ada's progress 36.
        game.placePieces([2], forSide: 0)
        game.placePieces([10], forSide: 1)
        let t = run(game, context, from: 1000) { game.phase == .surprise }
        #expect(game.swapTarget(for: 0) == .init(side: 1, piece: 0))
        game.tick(now: t + 3)
        #expect(game.sides[0].pieces == [36])
        // Ada was on square 4, which is Bo's progress 30.
        #expect(game.sides[1].pieces == [30])
        #expect(game.lastEvent == .swapped(side: 0, with: 1))
    }

    @Test func noSwapWhenNobodyIsAhead() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context, pieces: 1, surprises: true)
        game.start(now: 1000)
        game.placePieces([30], forSide: 0)
        game.placePieces([nil], forSide: 1)
        #expect(game.swapTarget(for: 0) == nil)
        // Bo behind Ada (square 27, Ada's 27 < 30) isn't worth swapping with either.
        game.placePieces([1], forSide: 1)
        #expect(game.swapTarget(for: 0) == nil)
    }

    @Test func aKnockoutOnASurpriseSquareGoesFirst() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context, pieces: 1, surprises: true)
        game.riggedRoll = { _ in 4 }
        game.riggedSurprise = .rollAgain
        game.start(now: 1000)
        // Bo on square 4 (his progress 30); Ada lands there from her start.
        game.placePieces([0], forSide: 0)
        game.placePieces([30], forSide: 1)
        let t = run(game, context, from: 1000) { game.phase == .surprise }
        #expect(game.sides[1].pieces == [nil])
        #expect(game.lastEvent == .bumped(by: 0, sides: [1]))
        #expect(!game.surpriseRevealed, "The knockout has its moment first")
        #expect(!context.sounds.contains(.surprise))
        game.tick(now: t + 1.3)
        #expect(game.surpriseRevealed)
        #expect(context.sounds.contains(.surprise))
    }

    // MARK: Hold to roll

    @Test func rollButtonIsHoldToRollWithShake() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context)
        game.start(now: 1000)
        game.tick(now: 1005)
        guard case .bigButton(let button) = context.layouts[context.id("Ada")]?.content else {
            Issue.record("Ada should get the Roll! die")
            return
        }
        #expect(button.pressID == "shake")
        #expect(button.shakeToTap == true)
        #expect(button.heldLabel == "Let go!")
    }

    @Test func holdingShakesTheDiceUntilLetGo() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context)
        game.riggedRoll = { _ in 2 }
        game.start(now: 1000)
        game.tick(now: 1005)
        press(game, context, "Ada", "shake", at: 1005.5)
        #expect(game.isShakingDice)
        #expect(game.die == nil)
        game.tick(now: 1006)
        game.tick(now: 1006.5)
        #expect(context.sounds.filter { $0 == .diceShake }.count >= 3, "Rattles every \(PachisiGame.rattleInterval) s")
        // Bo can't shake Ada's dice.
        press(game, context, "Bo", "shake", at: 1006.6)
        tapRoll(game, context, at: 1007)
        #expect(!game.isShakingDice)
        #expect(game.die == 2)
        #expect(context.sounds.contains(.diceRoll))
    }

    @Test func diceRollThemselvesIfHeldTooLong() {
        let context = FakeContext(["Ada", "Bo"])
        let game = makeGame(context)
        game.start(now: 1000)
        game.tick(now: 1005)
        press(game, context, "Ada", "shake", at: 1005)
        game.tick(now: 1010)
        #expect(game.die == nil)
        game.tick(now: 1011.1)
        #expect(game.die != nil, "Held for 6 s: the dice roll")
        #expect(!game.isShakingDice)
    }
}

