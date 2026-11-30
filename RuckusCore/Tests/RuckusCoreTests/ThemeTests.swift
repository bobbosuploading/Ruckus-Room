import Testing
@testable import RuckusCore

struct ThemeTests {
    @Test func burstIsReproducible() {
        #expect(ConfettiParticle.burst(count: 50, seed: 3) == ConfettiParticle.burst(count: 50, seed: 3))
        #expect(ConfettiParticle.burst(count: 50, seed: 3) != ConfettiParticle.burst(count: 50, seed: 4))
        #expect(ConfettiParticle.burst(count: 0, seed: 1).isEmpty)
    }

    @Test func burstPiecesRiseThenFallAndDisappear() throws {
        let duration = 3.2
        for piece in ConfettiParticle.burst(count: 60, seed: 9) where piece.vy < 0 {
            let start = try #require(piece.position(at: 0, duration: duration))
            let early = try #require(piece.position(at: 0.2, duration: duration))
            #expect(early.y < start.y) // shot upward
            #expect(piece.position(at: duration, duration: duration) == nil)
        }
    }

    @Test func positionsStayFinite() {
        for piece in ConfettiParticle.burst(count: 30, seed: 2) {
            for step in 0..<32 {
                if let state = piece.position(at: Double(step) * 0.1, duration: 3.2) {
                    #expect(state.x.isFinite && state.y.isFinite)
                    #expect(state.opacity >= 0 && state.opacity <= 1)
                }
            }
        }
    }

    @Test func edgeDecorationsKeepTheMiddleClear() {
        let bits = ConfettiParticle.edgeDecorations(count: 36, seed: 7)
        #expect(bits.count == 36)
        for bit in bits {
            let inMiddle = bit.x > 0.08 && bit.x < 0.92 && bit.y > 0.08 && bit.y < 0.94
            #expect(!inMiddle)
        }
    }

    #if canImport(SwiftUI)
    @Test func everyPresetColorsEveryPlayer() {
        for theme in RuckusTheme.presets {
            for color in PlayerColor.allCases {
                #expect(theme.players[color] != nil, "\(theme.name) has no \(color)")
            }
            #expect(theme.answers.count >= 4)
            #expect(!theme.confetti.isEmpty)
        }
    }
    #endif
}
