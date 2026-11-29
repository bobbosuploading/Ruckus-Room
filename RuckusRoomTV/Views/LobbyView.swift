import RuckusCore
import SwiftUI

/// M0/M1 lobby: shows who's joined and (optionally) everyone's ping.
struct LobbyView: View {
    let session: HostSession
    @State private var showsPingOverlay = true

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 48) {
                Text("Ruckus Room")
                    .font(.system(size: 96, weight: .black, design: .rounded))

                statusLine

                if session.players.isEmpty {
                    Text("Open Ruckus Room on your iPhone to join.")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 32) {
                        ForEach(session.players) { player in
                            PlayerTile(player: player)
                        }
                    }
                }

                Button(showsPingOverlay ? "Hide ping overlay" : "Show ping overlay") {
                    showsPingOverlay.toggle()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showsPingOverlay {
                PingOverlay(session: session)
                    .padding(48)
            }
        }
        // Play/Pause on the Siri Remote also toggles the debug overlay.
        .onPlayPauseCommand { showsPingOverlay.toggle() }
    }

    @ViewBuilder private var statusLine: some View {
        switch session.status {
        case .idle, .starting:
            Label("Starting…", systemImage: "antenna.radiowaves.left.and.right")
        case .listening:
            Label("Ready for players: \(session.roomName)", systemImage: "antenna.radiowaves.left.and.right")
                .foregroundStyle(.green)
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red)
        }
    }
}

private struct PlayerTile: View {
    let player: Player

    var body: some View {
        VStack(spacing: 12) {
            Circle()
                .fill(player.color.color)
                .frame(width: 140, height: 140)
                .overlay {
                    Text(String(player.name.prefix(1)).uppercased())
                        .font(.system(size: 64, weight: .bold))
                        .foregroundStyle(.white)
                }
                .opacity(player.isConnected ? 1 : 0.35)
            Text(player.name).font(.headline)
            if player.isVIP {
                Text("VIP").font(.caption).foregroundStyle(.yellow)
            }
            if !player.isConnected {
                Text("Reconnecting…").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Debug overlay: each player's round trip in ms. Target < 30 ms; red above 80 ms.
private struct PingOverlay: View {
    let session: HostSession

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            Text("Ping").font(.caption.bold())
            ForEach(session.players) { player in
                HStack {
                    Text(player.name)
                    Spacer(minLength: 24)
                    Text(label(for: player))
                        .monospacedDigit()
                        .foregroundStyle(color(for: player))
                }
                .font(.caption)
            }
        }
        .padding(24)
        .frame(width: 420)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private func label(for player: Player) -> String {
        guard let rtt = session.rtt[player.id] else { return "–" }
        return "\(Int((rtt * 1000).rounded())) ms"
    }

    private func color(for player: Player) -> Color {
        guard let rtt = session.rtt[player.id] else { return .secondary }
        if rtt > HostSession.slowRTT { return .red }
        if rtt > 0.030 { return .yellow }
        return .green
    }
}
