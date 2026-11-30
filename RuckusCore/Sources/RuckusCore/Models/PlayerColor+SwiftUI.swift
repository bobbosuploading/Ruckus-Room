#if canImport(SwiftUI)
import SwiftUI

extension PlayerColor {
    /// The player's color in the current theme.
    public var color: Color {
        RuckusTheme.current.playerColor(self)
    }
}
#endif
