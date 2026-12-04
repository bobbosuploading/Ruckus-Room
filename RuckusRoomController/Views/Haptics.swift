@preconcurrency import CoreHaptics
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

    // MARK: Big moments (Core Haptics)

    private static var engine: CHHapticEngine?
    /// Kept alive until it finishes playing.
    private static var current: (any CHHapticPatternPlayer)?

    /// Long, strong buzzes: the potato blowing up in your hand, winning, being knocked out.
    /// Falls back to a few heavy taps on a phone without Core Haptics.
    static func play(_ pattern: HapticPattern) {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return fallback(pattern) }
        do {
            let engine = try startedEngine()
            let player = try engine.makePlayer(with: Self.pattern(for: pattern))
            current = player
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            // The engine may have been reset by the system (app in the background, audio
            // interruption): make a fresh one next time and still give some feedback now.
            engine = nil
            fallback(pattern)
        }
    }

    private static func startedEngine() throws -> CHHapticEngine {
        let engine = try self.engine ?? CHHapticEngine()
        engine.playsHapticsOnly = true
        engine.isAutoShutdownEnabled = true
        try engine.start()
        self.engine = engine
        return engine
    }

    private static func fallback(_ pattern: HapticPattern) {
        let taps: Int = switch pattern {
        case .explosion: 8
        case .victory: 4
        case .knockedOut: 3
        case .incoming: 2
        }
        Task { @MainActor in
            let generator = UIImpactFeedbackGenerator(style: .heavy)
            for _ in 0..<taps {
                generator.impactOccurred(intensity: 1)
                try? await Task.sleep(for: .milliseconds(90))
            }
        }
    }

    private static func tap(_ time: TimeInterval, intensity: Float, sharpness: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
        ], relativeTime: time)
    }

    private static func rumble(_ time: TimeInterval, duration: TimeInterval, intensity: Float, sharpness: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
        ], relativeTime: time, duration: duration)
    }

    private static func curve(_ id: CHHapticDynamicParameter.ID, _ points: [(TimeInterval, Float)]) -> CHHapticParameterCurve {
        CHHapticParameterCurve(
            parameterID: id,
            controlPoints: points.map { CHHapticParameterCurve.ControlPoint(relativeTime: $0.0, value: $0.1) },
            relativeTime: 0
        )
    }

    static func pattern(for pattern: HapticPattern) throws -> CHHapticPattern {
        switch pattern {
        case .explosion:
            // BANG, then a full-strength rumble that shakes for about a second and a half and
            // dies away, with debris thumps scattered through it.
            var events = [
                tap(0, intensity: 1, sharpness: 1),
                tap(0.03, intensity: 1, sharpness: 0.4),
                rumble(0, duration: 1.8, intensity: 1, sharpness: 0.35),
            ]
            let debris: [(TimeInterval, Float)] = [
                (0.12, 1), (0.21, 0.95), (0.33, 0.9), (0.42, 1), (0.55, 0.8), (0.68, 0.85),
                (0.8, 0.7), (0.95, 0.65), (1.1, 0.55), (1.28, 0.45), (1.45, 0.35),
            ]
            events += debris.map { tap($0.0, intensity: $0.1, sharpness: 0.7) }
            return try CHHapticPattern(events: events, parameterCurves: [
                curve(.hapticIntensityControl, [(0, 1), (0.7, 1), (1.3, 0.55), (1.8, 0)]),
                curve(.hapticSharpnessControl, [(0, 0.3), (0.5, 0), (1.8, -0.3)]),
            ])
        case .incoming:
            // Thump-thump: the potato landed on you.
            return try CHHapticPattern(events: [
                tap(0, intensity: 1, sharpness: 0.6),
                rumble(0, duration: 0.1, intensity: 0.8, sharpness: 0.3),
                tap(0.14, intensity: 1, sharpness: 0.8),
            ], parameters: [])
        case .victory:
            // A drumroll that speeds up and grows, then a big hit that rings out.
            var events: [CHHapticEvent] = []
            var t: TimeInterval = 0
            var gap: TimeInterval = 0.11
            for i in 0..<12 {
                events.append(tap(t, intensity: 0.35 + Float(i) * 0.05, sharpness: 0.5))
                t += gap
                gap = max(0.04, gap * 0.85)
            }
            events.append(tap(t + 0.05, intensity: 1, sharpness: 1))
            events.append(rumble(t + 0.05, duration: 0.5, intensity: 0.9, sharpness: 0.5))
            return try CHHapticPattern(events: events, parameterCurves: [
                curve(.hapticIntensityControl, [(0, 1), (t + 0.15, 1), (t + 0.55, 0)]),
            ])
        case .knockedOut:
            // A buzz that sags and falls away, then a thud.
            return try CHHapticPattern(events: [
                rumble(0, duration: 0.9, intensity: 1, sharpness: 0.7),
                tap(0.95, intensity: 1, sharpness: 0.2),
            ], parameterCurves: [
                curve(.hapticIntensityControl, [(0, 1), (0.5, 0.7), (0.9, 0.15)]),
                curve(.hapticSharpnessControl, [(0, 0), (0.9, -0.6)]),
            ])
        }
    }
}
