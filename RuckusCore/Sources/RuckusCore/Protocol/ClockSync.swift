import Foundation

/// Round-trip time and clock-offset estimation for one phone, from ping/pong samples.
///
/// The host sends `ping` at host time `t0`; the phone replies with its own clock `t1`;
/// the host receives the `pong` at `t2`. Assuming symmetric delay:
///   rtt    = t2 - t0
///   offset = t1 - (t0 + rtt / 2)        (phone clock minus host clock)
/// The offset estimate uses the lowest-RTT sample in the window, which has the least
/// queuing noise (the same idea NTP uses).
public struct ClockSync: Sendable, Equatable {
    public struct Sample: Sendable, Equatable {
        public let rtt: TimeInterval
        public let offset: TimeInterval
    }

    public let windowSize: Int
    public private(set) var samples: [Sample] = []

    public init(windowSize: Int = 10) {
        precondition(windowSize > 0)
        self.windowSize = windowSize
    }

    public mutating func record(hostSend t0: TimeInterval, peerTime t1: TimeInterval, hostReceive t2: TimeInterval) {
        let rtt = max(0, t2 - t0)
        let offset = t1 - (t0 + rtt / 2)
        samples.append(Sample(rtt: rtt, offset: offset))
        if samples.count > windowSize {
            samples.removeFirst(samples.count - windowSize)
        }
    }

    public var latestRTT: TimeInterval? { samples.last?.rtt }

    public var averageRTT: TimeInterval? {
        guard !samples.isEmpty else { return nil }
        return samples.map(\.rtt).reduce(0, +) / Double(samples.count)
    }

    /// Phone clock minus host clock, in seconds.
    public var offset: TimeInterval? {
        samples.min(by: { $0.rtt < $1.rtt })?.offset
    }

    /// Converts a phone timestamp (envelope `t`) to host time, for judging buzz-ins fairly.
    public func hostTime(forPeerTime peerTime: TimeInterval) -> TimeInterval? {
        offset.map { peerTime - $0 }
    }
}
