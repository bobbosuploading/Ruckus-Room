public enum HapticStyle: String, Codable, Sendable, CaseIterable {
    case light, medium, heavy, success, fail
}

/// Longer, bigger buzzes for the big moments. Phones play them with Core Haptics (iPhone) or
/// `navigator.vibrate` (Android browsers). Sent next to a `HapticStyle` fallback, so a phone
/// from before patterns existed still feels something.
public enum HapticPattern: String, Codable, Sendable, CaseIterable {
    /// The potato blew up in your hands: a long, violent rumble (about 1.5 s) that fades out.
    case explosion
    /// The potato just landed on you: two hard thumps.
    case incoming
    /// You won: a rising drumroll that ends in a big hit.
    case victory
    /// You're out of the game: a heavy, falling buzz.
    case knockedOut

    /// What a phone that doesn't know patterns plays instead.
    public var fallbackStyle: HapticStyle {
        switch self {
        case .explosion, .knockedOut: .fail
        case .incoming: .heavy
        case .victory: .success
        }
    }
}
