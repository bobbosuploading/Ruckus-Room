import Foundation

/// One piece of confetti. Positions are normalized (0…1 of the view's width and height) so
/// the same burst looks right on a TV and a phone. Plain math, no SwiftUI, so it's testable.
public struct ConfettiParticle: Sendable, Equatable {
    public enum Shape: Sendable, CaseIterable { case dot, square, strip }

    public var x: Double
    public var y: Double
    /// Starting velocity, in screen heights per second (negative `vy` is up).
    public var vx: Double
    public var vy: Double
    /// Size in points on a 1920-wide screen; scaled to the view.
    public var size: Double
    public var spin: Double
    public var speed: Double
    public var phase: Double
    public var colorIndex: Int
    public var shape: Shape

    public struct State: Sendable, Equatable {
        public var x: Double
        public var y: Double
        public var rotation: Double
        public var opacity: Double
    }

    /// Gravity in screen heights per second².
    static let gravity = 1.1
    /// Air drag per second.
    static let drag = 1.4

    /// Where this piece is `t` seconds into a burst; nil once it's gone.
    public func position(at t: Double, duration: Double) -> State? {
        guard t >= 0, t < duration else { return nil }
        // Velocity decays with drag; gravity pulls down toward a terminal fall speed.
        let decay = (1 - exp(-Self.drag * t)) / Self.drag
        let terminal = Self.gravity / Self.drag
        let px = x + vx * decay
        let py = y + vy * decay + terminal * (t - decay)
        guard py < 1.1 else { return nil }
        let fade = min(1, (duration - t) / 0.6)
        return State(x: px, y: py, rotation: spin + t * speed * 120, opacity: max(0, fade))
    }

    /// A burst that shoots up from the bottom corners and the middle, then rains down.
    public static func burst(count: Int, seed: UInt64) -> [ConfettiParticle] {
        var rng = SplitMix(seed: seed)
        return (0..<max(0, count)).map { i in
            let source = i % 3 // left corner, right corner, middle
            let x: Double = source == 0 ? 0.08 : (source == 1 ? 0.92 : rng.next(in: 0.3...0.7))
            let towardCenter: Double = source == 0 ? 1 : (source == 1 ? -1 : rng.next(in: -1...1))
            return ConfettiParticle(
                x: x,
                y: source == 2 ? -0.05 : 1.02,
                vx: towardCenter * rng.next(in: 0.1...0.7),
                vy: source == 2 ? rng.next(in: 0...0.3) : -rng.next(in: 1.3...2.2),
                size: rng.next(in: 12...26),
                spin: rng.next(in: 0...360),
                speed: rng.next(in: 0.6...1.6),
                phase: rng.next(in: 0...(2 * .pi)),
                colorIndex: Int(rng.next(in: 0...1000)),
                shape: Shape.allCases[i % Shape.allCases.count]
            )
        }
    }

    /// Slow background bits placed around the edges, leaving the middle clear for content.
    public static func edgeDecorations(count: Int, seed: UInt64) -> [ConfettiParticle] {
        var rng = SplitMix(seed: seed)
        var result: [ConfettiParticle] = []
        var attempts = 0
        while result.count < count, attempts < count * 50 {
            attempts += 1
            let x = rng.next(in: 0.01...0.99)
            let y = rng.next(in: 0.01...0.99)
            let inMiddle = x > 0.08 && x < 0.92 && y > 0.08 && y < 0.94
            if inMiddle { continue }
            result.append(ConfettiParticle(
                x: x, y: y, vx: 0, vy: 0,
                size: rng.next(in: 10...20),
                spin: rng.next(in: 0...360),
                speed: rng.next(in: 0.2...0.6),
                phase: rng.next(in: 0...(2 * .pi)),
                colorIndex: result.count,
                shape: Shape.allCases[result.count % Shape.allCases.count]
            ))
        }
        return result
    }
}

/// Small seeded generator so bursts are reproducible (and testable).
private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func nextUInt() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func next(in range: ClosedRange<Double>) -> Double {
        let unit = Double(nextUInt() >> 11) / Double(1 << 53)
        return range.lowerBound + unit * (range.upperBound - range.lowerBound)
    }
}
