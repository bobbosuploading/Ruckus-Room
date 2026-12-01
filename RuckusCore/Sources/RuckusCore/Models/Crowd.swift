import Foundation

/// Who's playing tonight, picked on the TV (lobby, or the leader's phone). Decides which games
/// the lobby offers and which content packs are played. Lives on the TV only.
public enum Crowd: String, Codable, Sendable, CaseIterable {
    /// Everyone together. Family-rated packs (plus the Kids topic when picked).
    case family
    /// Grown-ups: adds the After Dark packs on top of the family ones.
    case afterDark
    /// Kids playing: only kid-friendly games, kids packs only, pitched at each player's age band.
    case kids

    public var name: String {
        switch self {
        case .family: "Family"
        case .afterDark: "After Dark"
        case .kids: "Kids"
        }
    }

    /// One line for the TV lobby.
    public var blurb: String {
        switch self {
        case .family: "Fun for everyone"
        case .afterDark: "Grown-ups only: cheekier questions and words"
        case .kids: "Kid-friendly games, questions matched to each player's age"
        }
    }

    /// Family → After Dark → Kids → Family.
    public var next: Crowd {
        let all = Crowd.allCases
        return all[((all.firstIndex(of: self) ?? 0) + 1) % all.count]
    }

    /// Whether a content pack with `rating` (nil: family) is played for this crowd.
    /// Kids packs can be picked in any crowd (as the Kids topic); After Dark packs only After Dark;
    /// the Kids crowd plays kids packs only.
    public func allows(_ rating: Crowd?) -> Bool {
        switch rating ?? .family {
        case .kids: true
        case .family: self != .kids
        case .afterDark: self == .afterDark
        }
    }
}

/// A player's age group, picked on their own phone ("Who's playing?"). Tunes the games for
/// them: fewer trivia answers, easier words to draw, word buttons, extra lives.
///
/// Privacy: we ask for a band, never a birthday. It travels only from the phone to the TV on
/// the local network, the TV keeps it in memory for the session, and nothing is stored or sent
/// anywhere else. Added in build 12.
public enum AgeBand: String, Codable, Sendable, CaseIterable {
    case grownUp = "grownUp"
    case tenToTwelve = "10-12"
    case sevenToNine = "7-9"
    case fourToSix = "4-6"

    /// For pickers: "Grown-up", "10–12", "7–9", "4–6".
    public var shortName: String {
        switch self {
        case .grownUp: "Grown-up"
        case .tenToTwelve: "10–12"
        case .sevenToNine: "7–9"
        case .fourToSix: "4–6"
        }
    }

    /// For menus: "Grown-up (13+)", "Ages 10–12"…
    public var pickerName: String {
        self == .grownUp ? "Grown-up (13+)" : "Ages \(shortName)"
    }

    /// For the TV: "Grown-up", "Age 10–12"…
    public var label: String {
        self == .grownUp ? "Grown-up" : "Age \(shortName)"
    }

    /// Any band under 13. Kids get forgiving spelling, the first letter, and no wrong-buzz penalty.
    public var isKid: Bool { self != .grownUp }

    /// Trivia answers on this player's phone (the right one always among them). Nil: all of them.
    public var triviaAnswerCount: Int? {
        switch self {
        case .fourToSix, .sevenToNine: 2
        case .tenToTwelve: 3
        case .grownUp: nil
        }
    }

    /// Seconds into a drawing before word buttons appear, relative to the game's setting for
    /// 7–9 year-olds (`DrawingGame.Settings.kidPicksAfter`). Nil: no word buttons.
    public func wordButtonsAfter(base: TimeInterval) -> TimeInterval? {
        switch self {
        case .fourToSix: base / 2
        case .sevenToNine: base
        case .tenToTwelve: base * 2
        case .grownUp: nil
        }
    }

    /// The difficulty that suits this band in a kids pack, where difficulty means age:
    /// 1 is ages 4–6, 2 is 7–9, 3 is 10–12 (grown-ups get the hardest kids questions).
    public var kidsLevel: Int {
        switch self {
        case .fourToSix: 1
        case .sevenToNine: 2
        case .tenToTwelve, .grownUp: 3
        }
    }

    /// The TV's label for a kids-pack question of `level`: "Ages 4–6", "Ages 7–9", "Ages 10+".
    public static func kidsLevelLabel(_ level: Int) -> String {
        switch level {
        case ...1: "Ages 4–6"
        case 2: "Ages 7–9"
        default: "Ages 10+"
        }
    }

    /// The bands present, youngest first, as kids-pack levels without repeats: e.g. a 5-year-old,
    /// two 8-year-olds and a grown-up give [1, 2, 3].
    public static func kidsLevels(for players: [Player]) -> [Int] {
        let levels = Set(players.map(\.band.kidsLevel))
        return levels.isEmpty ? [3] : levels.sorted()
    }
}
