import Foundation
import Observation
import RuckusCore

/// Lobby warm-up: every phone shows a big "Buzz!" button in its player's color. A press
/// flashes that player's tile on the TV, plays that color's tone, shows how long the press
/// took to reach the TV, and buzzes the phone back. The TV decides all of it; phones just send `.tap`.
/// `RoomDirector` routes lobby input here.
@MainActor
@Observable
final class BuzzTest {
    struct Buzz: Equatable {
        /// Phone press → TV receipt, offset-corrected via `hostTime(of:from:)`.
        /// Nil until that phone's clock has synced.
        let latency: TimeInterval?
        let count: Int
    }

    private(set) var lastBuzz: [PlayerID: Buzz] = [:]
    private(set) var flashing: Set<PlayerID> = []

    @ObservationIgnored private let session: HostSession
    @ObservationIgnored private let tones: TonePlayer
    @ObservationIgnored private var flashTasks: [PlayerID: Task<Void, Never>] = [:]

    init(session: HostSession, tones: TonePlayer) {
        self.session = session
        self.tones = tones
    }

    static func layout(for player: Player) -> ControllerLayout {
        ControllerLayout(id: "lobby-buzz", content: .bigButton(.init(label: "Buzz!", color: player.color)), showsScoreboard: true)
    }

    func handle(_ envelope: Envelope, from player: PlayerID) {
        // The leader's lobby screen has a "Test my buzzer" button instead of the big button.
        guard case .input(let input) = envelope.message,
              input.value == .tap || input.value == .button(id: "buzz") else { return }
        let received = MonotonicClock.now()
        let latency = session.hostTime(of: envelope, from: player).map { max(0, received - $0) }
        lastBuzz[player] = Buzz(latency: latency, count: (lastBuzz[player]?.count ?? 0) + 1)
        session.playHaptic(.medium, for: player)
        if let color = session.players.first(where: { $0.id == player })?.color {
            tones.playBuzz(for: color)
        }

        flashing.insert(player)
        flashTasks[player]?.cancel()
        flashTasks[player] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.flashing.remove(player)
        }
    }
}
