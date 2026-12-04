import Foundation

/// What a phone should show right now. The host sends one of these in a `layout` message
/// and the controller renders it generically, so new games rarely need a controller update.
///
/// Wire format is flat, discriminated by `kind`, so the future browser controller can
/// render it with a simple switch:
/// `{ "id": "q3", "kind": "buttons", "prompt": "Pick one", "options": [...] }`
public struct ControllerLayout: Codable, Sendable, Equatable, Identifiable {
    /// Unique per layout instance. Inputs echo it back so the host can ignore stale taps.
    public var id: String
    public var content: Content
    /// Optional haptic to play the moment this layout appears.
    public var hapticOnShow: HapticStyle?
    /// Also show everyone's scores (last game and total, from the lobby state) under the
    /// layout. Added in build 5; older phones ignore it.
    public var showsScoreboard: Bool?
    /// Show a small Pause button with the layout (any player can pause a game from their
    /// phone). Tapping it sends a `.button(id: ControllerLayout.pauseButtonID)` input. Added for
    /// build 14; older phones don't show the button.
    public var canPause: Bool?

    /// The button id a phone's Pause button sends. The TV handles it before the game sees it.
    public static let pauseButtonID = "room.pause"

    public init(id: String = UUID().uuidString, content: Content, hapticOnShow: HapticStyle? = nil, showsScoreboard: Bool? = nil, canPause: Bool? = nil) {
        self.id = id
        self.content = content
        self.hapticOnShow = hapticOnShow
        self.showsScoreboard = showsScoreboard
        self.canPause = canPause
    }

    public enum Kind: String, Codable, Sendable, CaseIterable {
        case buttons, bigButton, textInput, drawCanvas, tilt, vote, secretCard, waiting
    }

    public enum Content: Sendable, Equatable {
        case buttons(Buttons)
        case bigButton(BigButton)
        case textInput(TextInput)
        case drawCanvas(DrawCanvas)
        case tilt(Tilt)
        case vote(Vote)
        case secretCard(SecretCard)
        case waiting(Waiting)

        public var kind: Kind {
            switch self {
            case .buttons: .buttons
            case .bigButton: .bigButton
            case .textInput: .textInput
            case .drawCanvas: .drawCanvas
            case .tilt: .tilt
            case .vote: .vote
            case .secretCard: .secretCard
            case .waiting: .waiting
            }
        }
    }

    // MARK: Layout payloads

    public struct Option: Codable, Sendable, Equatable, Identifiable {
        public var id: String
        public var label: String
        public var color: PlayerColor?
        /// A short mark drawn in a circle on the button, matching the TV: "A" for an answer,
        /// "2" for a game piece. Added after build 11; older phones ignore it.
        public var badge: String?
        /// How the badge looks. Nil means `.letter`. Added after build 11.
        public var badgeStyle: BadgeStyle?
        /// A heading this option sits under, e.g. "Quick Minigames" on the leader's game list.
        /// The phone draws the heading above the first option of each run with the same
        /// section. Added for build 13; older phones show the options without headings.
        public var section: String?
        /// Drawn faded, but still tappable (a game that doesn't fit the player count: the TV
        /// explains why). Added for build 13; older phones draw it normally.
        public var dimmed: Bool?

        public init(id: String, label: String, color: PlayerColor? = nil, badge: String? = nil, badgeStyle: BadgeStyle? = nil, section: String? = nil, dimmed: Bool? = nil) {
            self.id = id
            self.label = label
            self.color = color
            self.badge = badge
            self.badgeStyle = badgeStyle
            self.section = section
            self.dimmed = dimmed
        }
    }

    public enum BadgeStyle: String, Codable, Sendable, CaseIterable {
        /// A dark see-through circle, like the A/B/C/D on the TV's trivia answers.
        case letter
        /// A game piece: a circle in the button's color with a white ring, like the TV's board pieces.
        case piece
    }

    /// How a `Buttons` layout draws its options.
    public enum ButtonsStyle: String, Codable, Sendable, CaseIterable {
        /// Colored tiles with their labels (the default).
        case tiles
        /// Square color pads with no text (Echo). The label is still read out by VoiceOver.
        case pads
    }

    /// 1–6 labeled buttons (answers, actions).
    public struct Buttons: Codable, Sendable, Equatable {
        public var prompt: String?
        public var options: [Option]
        /// Lay the options out in a grid this many columns wide, in reading order, so they sit
        /// where they do on the TV (trivia's 2 × 2 answers, Echo's pads). Nil or 1 is one
        /// stacked column. Added after build 11; older phones show a stacked column.
        public var columns: Int?
        /// Nil means `.tiles`. Added after build 11.
        public var style: ButtonsStyle?

        public init(prompt: String? = nil, options: [Option], columns: Int? = nil, style: ButtonsStyle? = nil) {
            self.prompt = prompt
            self.options = options
            self.columns = columns
            self.style = style
        }
    }

    /// The shape of a `BigButton`.
    public enum BigButtonShape: String, Codable, Sendable, CaseIterable {
        /// A round glowing button (the default).
        case circle
        /// A white die with a colored rim, like the die on the TV (Pachisi's Roll!).
        case die
    }

    /// One large tap target (tap races, buzz-in).
    public struct BigButton: Codable, Sendable, Equatable {
        public var label: String
        public var color: PlayerColor?
        /// Nil means `.circle`. Added after build 11; older phones show a circle.
        public var shape: BigButtonShape?
        /// Hold-to-act (Pachisi's Roll!): when set, the phone sends `.button(id: pressID)` the
        /// moment a finger goes down and `.tap` when it lifts, instead of `.tap` on touch-down.
        /// Older phones send `.tap` alone, which still works. Added after build 11.
        public var pressID: String?
        /// The iPhone app also treats shaking the phone like holding the button: `pressID` when
        /// the shaking starts, `.tap` when it stops. Browsers ignore it (motion needs a
        /// permission prompt). Added after build 11.
        public var shakeToTap: Bool?
        /// Shown while the button is held or the phone is shaking, e.g. "Let go!".
        public var heldLabel: String?

        public init(label: String, color: PlayerColor? = nil, shape: BigButtonShape? = nil, pressID: String? = nil, shakeToTap: Bool? = nil, heldLabel: String? = nil) {
            self.label = label
            self.color = color
            self.shape = shape
            self.pressID = pressID
            self.shakeToTap = shakeToTap
            self.heldLabel = heldLabel
        }
    }

    /// A text field with a send button. Sends `.text`. The field clears when the layout
    /// `id` changes, so the host gives each new attempt a new id.
    public struct TextInput: Codable, Sendable, Equatable {
        public var prompt: String
        public var placeholder: String?
        public var maxLength: Int
        /// Shown large in a monospaced font above the field, e.g. "_ _ _ _ _" for a word's blanks.
        public var hint: String?
        /// A line about the last attempt, e.g. "So close!". Added in build 6.
        public var feedback: String?
        /// Buttons under the field (kid mode's word picks). Tapping one sends its `label` as
        /// `.text`, exactly as if it was typed. While there are choices the keyboard doesn't
        /// pop up on its own, so it can't cover them. Added in build 10; older phones ignore it.
        public var choices: [Option]?
        /// Seconds until `choices` can be tapped again (kid mode locks them after a wrong tap).
        /// The phone shows them greyed out with a countdown, then turns them back on by itself;
        /// typing still works. The host also ignores early taps, since older phones ignore this.
        public var choicesLockedFor: Int?

        public init(prompt: String, placeholder: String? = nil, maxLength: Int = 40, hint: String? = nil, feedback: String? = nil, choices: [Option]? = nil, choicesLockedFor: Int? = nil) {
            self.prompt = prompt
            self.placeholder = placeholder
            self.maxLength = maxLength
            self.hint = hint
            self.feedback = feedback
            self.choices = choices
            self.choicesLockedFor = choicesLockedFor
        }
    }

    /// A square drawing pad. While a finger moves, the phone sends `.strokes` batches about
    /// every 30 ms: points normalized 0...1 (x right, y down), widths as a fraction of the
    /// pad's width. Tapping one of `actions` sends `.button(id:)`; the ids "undo" and "clear"
    /// also undo the last stroke or clear the pad on the phone.
    public struct DrawCanvas: Codable, Sendable, Equatable {
        public var prompt: String?
        /// Hex colors, e.g. "#FF3B30".
        public var palette: [String]
        /// Buttons under the pad, e.g. Undo and Clear. Added in build 6.
        public var actions: [Option]?
        /// What's already drawn, so a phone that rejoins (or comes back from a pause) picks
        /// up where it left off. Added in build 6.
        public var strokes: [Stroke]?

        public init(prompt: String? = nil, palette: [String] = ["#000000"], actions: [Option]? = nil, strokes: [Stroke]? = nil) {
            self.prompt = prompt
            self.palette = palette
            self.actions = actions
            self.strokes = strokes
        }
    }

    public struct Tilt: Codable, Sendable, Equatable {
        public var prompt: String?
        /// Requested motion sample rate.
        public var hz: Int

        public init(prompt: String? = nil, hz: Int = 30) {
            self.prompt = prompt
            self.hz = hz
        }
    }

    public struct Vote: Codable, Sendable, Equatable {
        public var prompt: String
        public var options: [Option]

        public init(prompt: String, options: [Option]) {
            self.prompt = prompt
            self.options = options
        }
    }

    /// Private text (role, clue). Tap to hide.
    public struct SecretCard: Codable, Sendable, Equatable {
        public var title: String
        public var body: String
        public var imageName: String?

        public init(title: String, body: String, imageName: String? = nil) {
            self.title = title
            self.body = body
            self.imageName = imageName
        }
    }

    /// "Look at the TV" plus an optional message.
    public struct Waiting: Codable, Sendable, Equatable {
        public var message: String?

        public init(message: String? = nil) {
            self.message = message
        }
    }

    // MARK: Codable (flat, `kind`-discriminated)

    private enum CodingKeys: String, CodingKey {
        case id, kind, hapticOnShow, showsScoreboard, canPause
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        hapticOnShow = try container.decodeIfPresent(HapticStyle.self, forKey: .hapticOnShow)
        showsScoreboard = try container.decodeIfPresent(Bool.self, forKey: .showsScoreboard)
        canPause = try container.decodeIfPresent(Bool.self, forKey: .canPause)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .buttons: content = .buttons(try Buttons(from: decoder))
        case .bigButton: content = .bigButton(try BigButton(from: decoder))
        case .textInput: content = .textInput(try TextInput(from: decoder))
        case .drawCanvas: content = .drawCanvas(try DrawCanvas(from: decoder))
        case .tilt: content = .tilt(try Tilt(from: decoder))
        case .vote: content = .vote(try Vote(from: decoder))
        case .secretCard: content = .secretCard(try SecretCard(from: decoder))
        case .waiting: content = .waiting(try Waiting(from: decoder))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(content.kind, forKey: .kind)
        try container.encodeIfPresent(hapticOnShow, forKey: .hapticOnShow)
        try container.encodeIfPresent(showsScoreboard, forKey: .showsScoreboard)
        try container.encodeIfPresent(canPause, forKey: .canPause)
        // Payload fields are written into the same JSON object.
        switch content {
        case .buttons(let value): try value.encode(to: encoder)
        case .bigButton(let value): try value.encode(to: encoder)
        case .textInput(let value): try value.encode(to: encoder)
        case .drawCanvas(let value): try value.encode(to: encoder)
        case .tilt(let value): try value.encode(to: encoder)
        case .vote(let value): try value.encode(to: encoder)
        case .secretCard(let value): try value.encode(to: encoder)
        case .waiting(let value): try value.encode(to: encoder)
        }
    }
}
