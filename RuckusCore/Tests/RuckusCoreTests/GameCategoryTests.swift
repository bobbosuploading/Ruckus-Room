import Testing
@testable import RuckusCore

@MainActor
@Suite("Game picker rows")
struct GameCategoryTests {
    @Test func rowsFollowCategoryOrderAndSkipEmptyOnes() {
        let games = [TriviaGame.info, PachisiGame.info, EchoGame.info, TriviaGame.buzzInfo, DrawingGame.info, TapFrenzyGame.info]
        let rows = GameCategory.rows(for: games)
        #expect(rows.map(\.category) == [.trivia, .drawing, .minigames, .classics])
        #expect(rows[0].games.map(\.id) == [TriviaGame.info.id, TriviaGame.buzzInfo.id], "Games keep their order in a row")
        #expect(rows[2].games.map(\.id) == [EchoGame.info.id, TapFrenzyGame.info.id])
        #expect(rows.flatMap(\.games).count == games.count, "Every game lands in exactly one row")
        #expect(GameCategory.rows(for: []).isEmpty)
    }

    @Test func builtGamesSitInTheirRows() {
        #expect(TriviaGame.info.category == .trivia)
        #expect(TriviaGame.buzzInfo.category == .trivia)
        #expect(DrawingGame.info.category == .drawing)
        #expect(TapFrenzyGame.info.category == .minigames)
        #expect(EchoGame.info.category == .minigames)
        #expect(HotPotatoGame.info.category == .minigames)
        #expect(PachisiGame.info.category == .classics)
    }

    @Test func everyCategoryHasAHeading() {
        for category in GameCategory.allCases {
            #expect(!category.name.isEmpty && !category.symbol.isEmpty)
        }
        #expect(Set(GameCategory.allCases.map(\.name)).count == GameCategory.allCases.count)
    }

    @Test func playerLimits() {
        let game = GameInfo(id: "g", name: "G", tagline: "", minPlayers: 3, maxPlayers: 12)
        #expect(!game.fits(playerCount: 2))
        #expect(game.fits(playerCount: 3) && game.fits(playerCount: 12))
        #expect(!game.fits(playerCount: 13))
        #expect(game.playerRange == "3–12 players")
        #expect(GameInfo(id: "d", name: "D", tagline: "", minPlayers: 4, maxPlayers: 4).playerRange == "4 players")
    }
}
