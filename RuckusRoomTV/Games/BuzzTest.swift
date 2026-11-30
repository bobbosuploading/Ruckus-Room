import Foundation
import Observation
import RuckusCore

/// Lobby warm-up: every phone shows a big "Buzz!" button in its player's color. A press
/// flashes that player's tile on the TV, shows how long the press took to reach the TV,
/// and buzzes the phone back. The TV decides all of it; phones just send `.tap`.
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
    @ObservationIgnored private var flashTasks: [PlayerID: Task<Void, Never>] = [:]

    init(session: HostSession) {
        self.session = session
        // New and returning players get the button too.
        session.layoutForJoiningPlayer = { player in Self.layout(for: player) }
        session.onInput = { [weak self] envelope, player in
            self?.handle(envelope, from: player)
        }
        for player in session.players where player.isConnected {
            session.showLayout(Self.layout(for: player), to: player.id)
        }
    }

    static func layout(for player: Player) -> ControllerLayout {
        ControllerLayout(content: .bigButton(.init(label: "Buzz!", color: player.color)))
    }

    private func handle(_ envelope: Envelope, from player: PlayerID) {
        guard case .input(let input) = envelope.message, input.value == .tap else { return }
        let received = MonotonicClock.now()
        let latency = session.hostTime(of: envelope, from: player).map { max(0, received - $0) }
        lastBuzz[player] = Buzz(latency: latency, count: (lastBuzz[player]?.count ?? 0) + 1)
        session.playHaptic(.medium, for: player)

        flashing.insert(player)
        flashTasks[player]?.cancel()
        flashTasks[player] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.flashing.remove(player)
        }
    }
}
