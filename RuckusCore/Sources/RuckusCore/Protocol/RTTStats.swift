import Foundation

/// Summary of round-trip times: typical (p50), worst 5% (p95), and maximum.
public struct RTTStats: Sendable, Equatable {
    public let count: Int
    public let p50: TimeInterval
    public let p95: TimeInterval
    public let maximum: TimeInterval

    public init?(samples: [TimeInterval]) {
        guard !samples.isEmpty else { return nil }
        let sorted = samples.sorted()
        count = sorted.count
        p50 = Self.percentile(sorted, 0.50)
        p95 = Self.percentile(sorted, 0.95)
        maximum = sorted[sorted.count - 1]
    }

    /// Nearest-rank percentile of an already-sorted, non-empty array.
    static func percentile(_ sorted: [TimeInterval], _ fraction: Double) -> TimeInterval {
        let rank = Int((fraction * Double(sorted.count)).rounded(.up)) - 1
        return sorted[Swift.max(0, Swift.min(sorted.count - 1, rank))]
    }
}

/// Round-trip samples from the last `window` seconds, for the debug overlay.
public struct RTTHistory: Sendable {
    private struct Sample: Sendable {
        let time: TimeInterval
        let rtt: TimeInterval
    }

    public let window: TimeInterval
    private var samples: [Sample] = []

    public init(window: TimeInterval = 60) {
        self.window = window
    }

    public mutating func add(_ rtt: TimeInterval, at time: TimeInterval = MonotonicClock.now()) {
        samples.append(Sample(time: time, rtt: rtt))
        let cutoff = time - window
        if let firstKept = samples.firstIndex(where: { $0.time >= cutoff }), firstKept > 0 {
            samples.removeFirst(firstKept)
        }
    }

    public var stats: RTTStats? {
        RTTStats(samples: samples.map(\.rtt))
    }
}
