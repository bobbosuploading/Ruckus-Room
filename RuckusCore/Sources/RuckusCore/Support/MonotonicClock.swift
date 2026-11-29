import Foundation

/// Seconds on a clock that never jumps (unaffected by wall-clock changes).
/// Used for the envelope `t` field and all latency math.
public enum MonotonicClock {
    public static func now() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }
}

/// Thread-safe "only the first caller wins" flag, used to resume a continuation exactly once.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false

    func fire() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if fired { return false }
        fired = true
        return true
    }
}
