import Foundation

/// A pretend player that runs inside the TV, for trying 6–8 player games alone.
/// It joins over a `LoopbackHub` and taps randomly on whatever layout it's shown:
/// answers and ready buttons, and sometimes a Buzz! button. It never presses leader controls.
@MainActor
public final class BotPlayer {
    public static let names = ["Robo", "Beep", "Sprocket", "Gizmo", "Widget", "Bolt", "Pixel", "Servo"]

    public let session: ControllerSession
    private var pending: Task<Void, Never>?
    private var rng: SeededGenerator
    /// Seconds a bot waits before tapping: min…max.
    public var reactionTime: ClosedRange<Double> = 1.5...9

    public init(name: String, color: PlayerColor, hub: LoopbackHub, seed: UInt64 = UInt64.random(in: 0...UInt64.max)) {
        rng = SeededGenerator(seed: seed)
        session = ControllerSession(name: name, color: color, appVersion: "bot") { hub.makeClient() }
        session.onLayout = { [weak self] layout in self?.react(to: layout) }
    }

    public func join() async {
        await session.connect()
    }

    public func leave() {
        pending?.cancel()
        session.leave()
    }

    /// What a bot would press on this layout, if anything. Exposed for tests.
    public static func choice(for layout: ControllerLayout, using rng: inout SeededGenerator) -> InputValue? {
        switch layout.content {
        case .buttons(let buttons):
            let answers = buttons.options.filter { $0.id.hasPrefix("answer-") || $0.id == "ready" }
            return answers.randomElement(using: &rng).map { .button(id: $0.id) }
        case .bigButton:
            // Buzz in about half the time, so humans get a chance.
            return Bool.random(using: &rng) ? .tap : nil
        default:
            return nil
        }
    }

    private func react(to layout: ControllerLayout) {
        pending?.cancel()
        guard let value = Self.choice(for: layout, using: &rng) else { return }
        let delay = Double.random(in: reactionTime, using: &rng)
        let layoutID = layout.id
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.session.layout?.id == layoutID else { return }
            self.session.sendInput(value)
        }
    }
}
