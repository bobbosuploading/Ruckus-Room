#if canImport(SwiftUI)
import SwiftUI

/// The look shared by the TV and the phones: colors, type, and a few style knobs.
/// Screens read `RuckusTheme.current` (through the helpers in `ThemeViews.swift`), so a new
/// minigame gets the same look by using `ThemeBackground`, `.ruckusCard()`, `Font.ruckus` and
/// `ConfettiBurst` rather than picking its own colors.
///
/// Three looks were mocked up (Neon Party, Candy Pop, Game Show); all three are kept as
/// presets so trying another is a one-line change to `current`.
public struct RuckusTheme: Sendable {
    public enum Style: String, Sendable {
        /// Dark background, glowing accents.
        case neon
        /// Bright background, thick dark outlines and hard drop shadows (sticker look).
        case sticker
        /// Dark background, glossy tiles, gold trim.
        case stage
    }

    public var name: String
    public var style: Style

    // Background
    public var backgroundTop: Color
    public var backgroundBottom: Color
    /// A soft glow at the top of the screen.
    public var backgroundGlow: Color

    // Text
    public var ink: Color
    public var inkSecondary: Color
    /// Text on top of `highlight` (pills, badges).
    public var inkOnHighlight: Color

    // Accents
    /// Main accent: focus rings, title glow, timers.
    public var accent: Color
    /// Second accent: title shadow, secondary highlights.
    public var accent2: Color
    /// Gold/yellow: leader crown, "the answer is", first place.
    public var highlight: Color
    public var success: Color
    public var danger: Color
    public var warning: Color

    // Surfaces
    public var card: Color
    public var cardStroke: Color
    public var cardInk: Color
    public var cardInkSecondary: Color
    /// Empty part of timer bars and rings.
    public var track: Color
    /// Outline and hard-shadow color for the sticker style.
    public var outline: Color

    /// Colors for confetti and floating decorations.
    public var confetti: [Color]
    /// Answer tile colors, in order (A, B, C, D…).
    public var answers: [Color]
    /// Game picker badge colors, in game order.
    public var games: [Color]
    /// One color per `PlayerColor`, tuned to sit well on this background.
    public var players: [PlayerColor: Color]

    public func playerColor(_ color: PlayerColor) -> Color {
        players[color] ?? .gray
    }

    public func answerColor(_ index: Int) -> Color {
        answers[((index % answers.count) + answers.count) % answers.count]
    }

    public func gameColor(_ index: Int) -> Color {
        games[((index % games.count) + games.count) % games.count]
    }
}

extension RuckusTheme {
    /// The look the apps use.
    public static let current: RuckusTheme = .neonParty

    /// Bright player colors shared by every preset.
    static let brightPlayers: [PlayerColor: Color] = [
        .red: Color(hex: "#FF4D6D"),
        .orange: Color(hex: "#FF8A3D"),
        .yellow: Color(hex: "#FFC23D"),
        .green: Color(hex: "#2ED47A"),
        .teal: Color(hex: "#22D3EE"),
        .blue: Color(hex: "#3D8BFF"),
        .purple: Color(hex: "#B45CFF"),
        .pink: Color(hex: "#FF5CC8"),
        // Build 13, for 9 to 12 players. Each is at least as far from every other color as the
        // closest of the first eight (purple and pink) are from each other.
        .lime: Color(hex: "#B5F23A"),
        .brown: Color(hex: "#A86B3C"),
        .navy: Color(hex: "#3A4FD6"),
        .maroon: Color(hex: "#B3264E"),
    ]

    public static let neonParty = RuckusTheme(
        name: "Neon Party",
        style: .neon,
        backgroundTop: Color(hex: "#2A1263"),
        backgroundBottom: Color(hex: "#12072B"),
        backgroundGlow: Color(hex: "#5B21D6"),
        ink: .white,
        inkSecondary: Color(hex: "#C9B8F5"),
        inkOnHighlight: Color(hex: "#1B0B3A"),
        accent: Color(hex: "#FF3EA5"),
        accent2: Color(hex: "#22E1FF"),
        highlight: Color(hex: "#FFE14D"),
        success: Color(hex: "#2ED47A"),
        danger: Color(hex: "#FF4D6D"),
        warning: Color(hex: "#FFB020"),
        card: Color(hex: "#2A1560"),
        cardStroke: Color(hex: "#5B3BB0"),
        cardInk: .white,
        cardInkSecondary: Color(hex: "#C9B8F5"),
        track: .white.opacity(0.14),
        outline: Color(hex: "#12072B"),
        confetti: ["#FF3EA5", "#22E1FF", "#FFE14D", "#8B5CFF", "#2ED47A"].map(Color.init(hex:)),
        answers: ["#FF3EA5", "#22B8FF", "#8B5CFF", "#FF9F1C", "#2ED47A", "#FF5C5C"].map(Color.init(hex:)),
        games: ["#FF3EA5", "#22B8FF", "#FFB020", "#2ED47A", "#8B5CFF"].map(Color.init(hex:)),
        players: brightPlayers
    )

    public static let candyPop = RuckusTheme(
        name: "Candy Pop",
        style: .sticker,
        backgroundTop: Color(hex: "#FFB23F"),
        backgroundBottom: Color(hex: "#FF3D7F"),
        backgroundGlow: Color(hex: "#FF6B4A"),
        ink: Color(hex: "#2B1B3D"),
        inkSecondary: Color(hex: "#5A2A3A"),
        inkOnHighlight: Color(hex: "#2B1B3D"),
        accent: Color(hex: "#2B1B3D"),
        accent2: Color(hex: "#FFD23F"),
        highlight: Color(hex: "#FFD23F"),
        success: Color(hex: "#2EC27E"),
        danger: Color(hex: "#E8384F"),
        warning: Color(hex: "#FFD23F"),
        card: .white,
        cardStroke: Color(hex: "#2B1B3D"),
        cardInk: Color(hex: "#2B1B3D"),
        cardInkSecondary: Color(hex: "#6B5A78"),
        track: .white.opacity(0.4),
        outline: Color(hex: "#2B1B3D"),
        confetti: ["#FFFFFF", "#FFD23F", "#2B1B3D", "#3D8BFF", "#3DDC97"].map(Color.init(hex:)),
        answers: ["#3D8BFF", "#2EC27E", "#B45CFF", "#FF8A1F", "#FF3D7F", "#22D3EE"].map(Color.init(hex:)),
        games: ["#3D8BFF", "#FF3D7F", "#3DDC97", "#B45CFF", "#FF8A1F"].map(Color.init(hex:)),
        players: brightPlayers
    )

    public static let gameShow = RuckusTheme(
        name: "Game Show",
        style: .stage,
        backgroundTop: Color(hex: "#16246A"),
        backgroundBottom: Color(hex: "#0B1640"),
        backgroundGlow: Color(hex: "#1E3A8A"),
        ink: .white,
        inkSecondary: Color(hex: "#A9B6E8"),
        inkOnHighlight: Color(hex: "#0B1640"),
        accent: Color(hex: "#FFC83D"),
        accent2: Color(hex: "#E08A00"),
        highlight: Color(hex: "#FFC83D"),
        success: Color(hex: "#12C48B"),
        danger: Color(hex: "#E8384F"),
        warning: Color(hex: "#F5A623"),
        card: Color(hex: "#1D2D7A"),
        cardStroke: Color(hex: "#3B53B8"),
        cardInk: .white,
        cardInkSecondary: Color(hex: "#A9B6E8"),
        track: .white.opacity(0.12),
        outline: Color(hex: "#0B1640"),
        confetti: ["#FFC83D", "#FFE7A0", "#E8384F", "#1FA2FF", "#12C48B"].map(Color.init(hex:)),
        answers: ["#E8384F", "#1FA2FF", "#F5A623", "#12C48B", "#B45CFF", "#FF5CC8"].map(Color.init(hex:)),
        games: ["#E8384F", "#1FA2FF", "#12C48B", "#F5A623", "#B45CFF"].map(Color.init(hex:)),
        players: brightPlayers
    )

    public static let presets: [RuckusTheme] = [.neonParty, .candyPop, .gameShow]
}

extension Font {
    /// The theme's type: SF Pro Rounded (built into iOS and tvOS), heavy by default.
    public static func ruckus(_ size: CGFloat, weight: Font.Weight = .heavy) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}
#endif
