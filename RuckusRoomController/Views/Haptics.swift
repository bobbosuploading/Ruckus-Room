import RuckusCore
import UIKit

@MainActor
enum Haptics {
    static func play(_ style: HapticStyle) {
        switch style {
        case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .heavy: UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .fail: UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }
}
