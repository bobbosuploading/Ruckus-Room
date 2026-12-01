import Foundation

/// The rows of the game picker: the TV lobby shows one sideways-scrolling row per category,
/// and the leader's phone lists the games under the same headings. Rows with no games for
/// the current crowd are left out, so new categories can be added before their games exist.
///
/// Planned games by row (see docs/PLAN.md section 1a):
/// - Trivia & Words: Trivia, Buzzer Trivia, Bluff Stuff
/// - Party Prompts: Face Off, Same Brain, Who's Most Likely
/// - Draw & Act: Draw & Guess, Scribble Chain, Charades
/// - Quick Minigames: Tap Frenzy, Echo, Hot Potato, Marble Run, Dead Stop, Hair Trigger, Head Count
/// - Secret Roles: Odd One Out, Murder Mystery, Wolves & Villagers
/// - Board, Dice & Cards: Pachisi, Party Board, Farkle, Pass the Chips, Dominoes, Bingo, Crazy Eights
public enum GameCategory: String, Codable, Sendable, CaseIterable {
    case trivia
    case party
    case drawing
    case minigames
    case secretRoles
    case classics

    /// The row heading.
    public var name: String {
        switch self {
        case .trivia: "Trivia & Words"
        case .party: "Party Prompts"
        case .drawing: "Draw & Act"
        case .minigames: "Quick Minigames"
        case .secretRoles: "Secret Roles"
        case .classics: "Board, Dice & Cards"
        }
    }

    /// An SF Symbol for the row heading on the TV.
    public var symbol: String {
        switch self {
        case .trivia: "questionmark.bubble.fill"
        case .party: "face.smiling.inverse"
        case .drawing: "paintbrush.pointed.fill"
        case .minigames: "bolt.fill"
        case .secretRoles: "theatermasks.fill"
        case .classics: "dice.fill"
        }
    }

    /// `games` grouped into rows, in category order. Games keep their order within a row,
    /// and categories with no games are left out.
    public static func rows(for games: [GameInfo]) -> [GameRow] {
        allCases.compactMap { category in
            let inRow = games.filter { $0.category == category }
            return inRow.isEmpty ? nil : GameRow(category: category, games: inRow)
        }
    }
}

/// One row of the game picker.
public struct GameRow: Sendable, Equatable, Identifiable {
    public var category: GameCategory
    public var games: [GameInfo]
    public var id: GameCategory { category }

    public init(category: GameCategory, games: [GameInfo]) {
        self.category = category
        self.games = games
    }
}
