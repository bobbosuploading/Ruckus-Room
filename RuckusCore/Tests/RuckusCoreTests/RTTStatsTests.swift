import Testing
@testable import RuckusCore

@Suite("Ping statistics")
struct RTTStatsTests {
    @Test func emptyHasNoStats() {
        #expect(RTTStats(samples: []) == nil)
        #expect(RTTHistory().stats == nil)
    }

    @Test func percentilesUseNearestRank() throws {
        // 1...100 ms
        let samples = (1 ... 100).map { Double($0) / 1000 }
        let stats = try #require(RTTStats(samples: samples.shuffled()))
        #expect(stats.count == 100)
        #expect(stats.p50 == 0.050)
        #expect(stats.p95 == 0.095)
        #expect(stats.maximum == 0.100)
    }

    @Test func singleSample() throws {
        let stats = try #require(RTTStats(samples: [0.042]))
        #expect(stats.p50 == 0.042)
        #expect(stats.p95 == 0.042)
        #expect(stats.maximum == 0.042)
    }

    @Test func historyDropsSamplesOutsideWindow() throws {
        var history = RTTHistory(window: 10)
        history.add(0.200, at: 0)   // old spike
        history.add(0.020, at: 5)
        history.add(0.030, at: 12)  // drops the sample at t=0
        let stats = try #require(history.stats)
        #expect(stats.count == 2)
        #expect(stats.maximum == 0.030)
    }
}
