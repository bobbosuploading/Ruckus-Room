import Foundation

/// Game time: seconds that only advance while the game isn't paused. Timers and deadlines
/// are kept in game time so a pause (remote's Play/Pause, or waiting for a dropped player)
/// freezes them. Real time is the host's `MonotonicClock`.
public struct GameClock: Sendable, Equatable {
    /// Game time at `anchor` (running) or at `pausedAt` (paused).
    private var base: TimeInterval = 0
    private var anchor: TimeInterval
    public private(set) var pausedAt: TimeInterval?

    public init(startingAt now: TimeInterval) {
        anchor = now
    }

    public var isPaused: Bool { pausedAt != nil }

    /// Game time at real time `real`. Works for moments slightly in the past too (a button
    /// pressed just before a pause), which is how answers are timed fairly.
    public func time(at real: TimeInterval) -> TimeInterval {
        if let pausedAt {
            return base - max(0, pausedAt - real)
        }
        return base + (real - anchor)
    }

    public mutating func pause(at now: TimeInterval) {
        guard pausedAt == nil else { return }
        base = time(at: now)
        pausedAt = now
    }

    public mutating func resume(at now: TimeInterval) {
        guard pausedAt != nil else { return }
        pausedAt = nil
        anchor = now
    }
}
