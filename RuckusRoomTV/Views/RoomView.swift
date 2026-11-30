import RuckusCore
import SwiftUI
import UIKit

/// The TV's root: shows the lobby, a game's setup, or the game, plus the ping overlay.
struct RoomView: View {
    let director: RoomDirector
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack(alignment: .topTrailing) {
            switch director.screen {
            case .lobby:
                LobbyView(director: director)
            case .setup(let info):
                SetupView(director: director, info: info)
            case .trivia(let game):
                TriviaView(director: director, game: game)
            }

            if director.showsPingOverlay {
                PingOverlay(session: director.session)
                    .padding(48)
                    .allowsHitTesting(false)
            }
        }
        // Play/Pause on the Siri Remote pauses a game.
        .onPlayPauseCommand { director.togglePause() }
        // Menu/Back: in a game it opens the pause menu, in setup it goes back. In the lobby
        // it's left alone so tvOS can leave the app as usual.
        .onExitCommand(perform: exitAction)
        // No screen saver or sleep while anyone is in the room (or being held for a rejoin):
        // sleeping suspends the app and drops every phone.
        .onChange(of: director.session.players.isEmpty, initial: true) { _, isEmpty in
            UIApplication.shared.isIdleTimerDisabled = !isEmpty
        }
        // If tvOS suspended the app (empty room, screen saver, sleep), listening may have
        // failed: start again on wake so phones can find the TV without quitting the app.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await director.session.resume() } }
        }
    }

    private var exitAction: (() -> Void)? {
        switch director.screen {
        case .lobby:
            return nil
        case .setup:
            return { director.backToLobby() }
        case .trivia(let game):
            if game.isFinished { return { director.backToLobby() } }
            return { director.pause() }
        }
    }
}

/// A player's colored circle with their initial.
struct PlayerAvatar: View {
    let player: Player
    var size: CGFloat = 140

    var body: some View {
        Circle()
            .fill(player.color.color)
            .frame(width: size, height: size)
            .overlay {
                Text(String(player.name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .opacity(player.isConnected ? 1 : 0.35)
    }
}

/// Debug overlay: each player's round trip in ms. Target < 30 ms; red above 80 ms.
/// Shows typical (p50), worst 5% (p95) and max over the last 60 s, plus how they're connected.
struct PingOverlay: View {
    let session: HostSession

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Ping").font(.caption.bold())
                Spacer()
                Text(session.isFastPing ? "10×/s" : "every 2 s")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            ForEach(session.players) { player in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(player.name)
                        Spacer(minLength: 24)
                        Text(statsLabel(for: player))
                            .monospacedDigit()
                            .foregroundStyle(color(for: player))
                    }
                    .font(.caption)
                    Text(session.connectionPaths[player.id] ?? "connection: unknown")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if !session.players.isEmpty {
                Text("now / typical / worst 5% / max, last 60 s")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .frame(width: 720)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private func ms(_ seconds: TimeInterval) -> String {
        "\(Int((seconds * 1000).rounded()))"
    }

    private func statsLabel(for player: Player) -> String {
        guard let latest = session.rtt[player.id] else { return "–" }
        guard let stats = session.rttStats[player.id] else { return "\(ms(latest)) ms" }
        return "\(ms(latest)) / \(ms(stats.p50)) / \(ms(stats.p95)) / \(ms(stats.maximum)) ms"
    }

    private func color(for player: Player) -> Color {
        guard let typical = session.rttStats[player.id]?.p50 ?? session.rtt[player.id] else { return .secondary }
        if typical > HostSession.slowRTT { return .red }
        if typical > 0.030 { return .yellow }
        return .green
    }
}
