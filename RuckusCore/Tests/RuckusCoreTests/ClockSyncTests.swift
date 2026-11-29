import Testing
@testable import RuckusCore

@Suite("Clock offset math")
struct ClockSyncTests {
    @Test func symmetricDelayGivesExactOffset() {
        var sync = ClockSync()
        // Phone clock is 500 s ahead of the host; 10 ms each way.
        sync.record(hostSend: 100.000, peerTime: 600.010, hostReceive: 100.020)
        #expect(isClose(sync.latestRTT, 0.020))
        #expect(isClose(sync.offset, 500.0))
        #expect(isClose(sync.hostTime(forPeerTime: 610.0), 110.0))
    }

    @Test func prefersLowestRTTSample() {
        var sync = ClockSync()
        sync.record(hostSend: 0, peerTime: 50.100, hostReceive: 0.150) // queued, noisy
        sync.record(hostSend: 1, peerTime: 51.010, hostReceive: 1.020) // clean
        sync.record(hostSend: 2, peerTime: 52.090, hostReceive: 2.120)
        #expect(isClose(sync.offset, 50.0))
    }

    @Test func windowDropsOldSamples() {
        var sync = ClockSync(windowSize: 3)
        for i in 0 ..< 10 {
            sync.record(hostSend: Double(i), peerTime: Double(i), hostReceive: Double(i) + 0.01)
        }
        #expect(sync.samples.count == 3)
    }

    @Test func emptyHasNoEstimate() {
        let sync = ClockSync()
        #expect(sync.offset == nil)
        #expect(sync.hostTime(forPeerTime: 1) == nil)
    }

    /// Fairness: a slow phone that tapped first should win even though its tap arrived later.
    @Test func correctsForSlowerConnection() throws {
        var fast = ClockSync()
        fast.record(hostSend: 10, peerTime: 1010.005, hostReceive: 10.010) // 10 ms RTT, +1000 s clock
        var slow = ClockSync()
        slow.record(hostSend: 10, peerTime: 210.040, hostReceive: 10.080)  // 80 ms RTT, +200 s clock

        // Both tapped at host time 20.000 (slow tapped 1 ms earlier), stamped in their own clocks.
        let fastTap = try #require(fast.hostTime(forPeerTime: 1020.000))
        let slowTap = try #require(slow.hostTime(forPeerTime: 219.999))
        #expect(slowTap < fastTap)
    }
}

private func isClose(_ a: Double?, _ b: Double, tolerance: Double = 1e-9) -> Bool {
    guard let a else { return false }
    return abs(a - b) < tolerance
}
