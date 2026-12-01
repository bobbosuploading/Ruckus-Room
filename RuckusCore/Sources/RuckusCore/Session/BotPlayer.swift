import Foundation

/// A pretend player that runs inside the TV, for trying 6–8 player games alone.
/// It joins over a `LoopbackHub` and taps randomly on whatever layout it's shown:
/// answers and ready buttons, Pachisi's Roll! and pieces, and sometimes a Buzz! button. In the drawing game it picks a
/// word and scribbles, or types (mostly wrong) guesses. In the minigames it mashes Tap Frenzy's
/// button, passes the hot potato after a second or two, and taps a random Echo pad (it can't see
/// the TV, so it usually slips up). It never presses leader controls.
@MainActor
public final class BotPlayer {
    public static let names = ["Robo", "Beep", "Sprocket", "Gizmo", "Widget", "Bolt", "Pixel", "Servo"]
    /// What bots guess in the drawing game.
    public static let guesses = ["cat", "house", "tree", "car", "fish", "sun", "boat", "hat", "dog", "pizza", "rocket", "flower", "robot", "snake"]

    public let session: ControllerSession
    private var pending: Task<Void, Never>?
    private var rng: SeededGenerator
    private var scribblingOn: String?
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
            let answers = buttons.options.filter {
                $0.id.hasPrefix("answer-") || $0.id.hasPrefix("word-") || $0.id.hasPrefix("piece-") || $0.id.hasPrefix("pad-") || $0.id == "ready"
            }
            return answers.randomElement(using: &rng).map { .button(id: $0.id) }
        case .bigButton where layout.id.hasPrefix("pachisi-") || isPotato(layout) || isMash(layout):
            // Pachisi's Roll!, the hot potato's PASS and Tap Frenzy's button: always press.
            return .tap
        case .bigButton:
            // Buzz in about half the time, so humans get a chance.
            return Bool.random(using: &rng) ? .tap : nil
        case .textInput:
            return guesses.randomElement(using: &rng).map { .text($0) }
        default:
            return nil
        }
    }

    /// Hot Potato's PASS button.
    static func isPotato(_ layout: ControllerLayout) -> Bool { layout.id.hasPrefix("potato-") }
    /// Tap Frenzy's button, which wants as many taps as possible.
    static func isMash(_ layout: ControllerLayout) -> Bool { layout.id.hasPrefix("tap-") }

    /// How long to wait before pressing. The potato goes fast (fuses can be 8 s), so a bot
    /// holding it passes within a couple of seconds instead of the usual 1.5–9 s.
    public func delay(for layout: ControllerLayout) -> ClosedRange<Double> {
        Self.isPotato(layout) || Self.isMash(layout) ? 0.5...2.2 : reactionTime
    }

    private func react(to layout: ControllerLayout) {
        if case .drawCanvas = layout.content {
            // Same pad sent again (e.g. a leader change): keep scribbling.
            if session.layout?.id == layout.id, scribblingOn == layout.id { return }
            pending?.cancel()
            scribble(on: layout)
            return
        }
        pending?.cancel()
        scribblingOn = nil
        guard let value = Self.choice(for: layout, using: &rng) else { return }
        let wait = Double.random(in: delay(for: layout), using: &rng)
        let layoutID = layout.id
        let mash = Self.isMash(layout)
        let tapsPerSecond = Double.random(in: 4...8, using: &rng)
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self, self.session.layout?.id == layoutID else { return }
            self.session.sendInput(value)
            // Tap Frenzy: keep tapping until the TV moves on.
            while mash {
                try? await Task.sleep(for: .seconds(1 / tapsPerSecond))
                guard !Task.isCancelled, self.session.layout?.id == layoutID else { return }
                self.session.sendInput(value)
            }
        }
    }

    /// Draws a few wobbly lines, a batch every ~30 ms like a real finger.
    private func scribble(on layout: ControllerLayout) {
        let layoutID = layout.id
        scribblingOn = layoutID
        let seed = rng.next()
        pending = Task { [weak self] in
            var rng = SeededGenerator(seed: seed)
            for strokeID in 1...8 {
                try? await Task.sleep(for: .seconds(Double.random(in: 0.8...2.5, using: &rng)))
                var x = Double.random(in: 0.2...0.8, using: &rng), y = Double.random(in: 0.2...0.8, using: &rng)
                var angle = Double.random(in: 0...(2 * .pi), using: &rng)
                let color = DrawingGame.palette.randomElement(using: &rng) ?? "#1C1C1E"
                for batch in 0..<12 {
                    guard !Task.isCancelled, let self, self.session.layout?.id == layoutID else { return }
                    var points: [StrokePoint] = []
                    for _ in 0..<3 {
                        angle += Double.random(in: -0.5...0.5, using: &rng)
                        x = min(max(x + cos(angle) * 0.012, 0.02), 0.98)
                        y = min(max(y + sin(angle) * 0.012, 0.02), 0.98)
                        points.append(StrokePoint(x: x, y: y))
                    }
                    self.session.sendInput(.strokes([Stroke(id: strokeID, color: color, width: 0.012, points: points, isEnd: batch == 11)]))
                    try? await Task.sleep(for: .milliseconds(30))
                }
            }
        }
    }
}
