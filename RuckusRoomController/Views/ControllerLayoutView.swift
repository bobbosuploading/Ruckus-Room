import RuckusCore
import SwiftUI

/// Renders any `ControllerLayout` the host sends. New layout kinds get added here
/// (and in the future web controller) as milestones need them.
struct ControllerLayoutView: View {
    let layout: ControllerLayout
    let send: (InputValue) -> Void

    var body: some View {
        switch layout.content {
        case .waiting(let waiting):
            VStack(spacing: 16) {
                Image(systemName: "tv")
                    .font(.system(size: 72))
                Text(waiting.message ?? "Look at the TV")
                    .font(.title2)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)

        case .buttons(let buttons):
            VStack(spacing: 16) {
                if let prompt = buttons.prompt {
                    Text(prompt).font(.title3).multilineTextAlignment(.center)
                }
                ForEach(buttons.options) { option in
                    Button {
                        send(.button(id: option.id))
                    } label: {
                        Text(option.label)
                            .font(.title2.bold())
                            .frame(maxWidth: .infinity, minHeight: 72)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(option.color?.color ?? .accentColor)
                }
            }

        case .bigButton(let big):
            Button {
                send(.tap)
            } label: {
                Text(big.label)
                    .font(.system(size: 48, weight: .black))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(big.color?.color ?? .red)

        default:
            // drawCanvas (M2), textInput (M2), tilt (M3), vote / secretCard (M5).
            ContentUnavailableView(
                "Not supported yet",
                systemImage: "hammer",
                description: Text("This controller doesn't know the \"\(layout.content.kind.rawValue)\" layout yet.")
            )
        }
    }
}
