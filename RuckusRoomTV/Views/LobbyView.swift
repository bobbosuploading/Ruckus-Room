import RuckusCore
import SwiftUI
import UIKit

/// M0/M1 lobby: shows who's joined and (optionally) everyone's ping.
struct LobbyView: View {
    let session: HostSession
    let buzzTest: BuzzTest
    @State private var showsPingOverlay = true
    @Environment(\.scenePhase) private var scenePhase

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
                            PlayerTile(
                                player: player,
                                buzz: buzzTest.lastBuzz[player.id],
                                isFlashing: buzzTest.flashing.contains(player.id)
                            )
                        }
                    }
                    Text("Press Buzz! on your phone to test.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 40) {
                    Button(showsPingOverlay ? "Hide ping overlay" : "Show ping overlay") {
                        showsPingOverlay.toggle()
                    }
                    Button(session.isFastPing ? "Fast ping: on" : "Fast ping: off") {
                        session.setFastPing(!session.isFastPing)
                    }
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
        // No screen saver or sleep while anyone is in the room (or being held for a rejoin):
        // sleeping suspends the app and drops every phone.
        .onChange(of: session.players.isEmpty, initial: true) { _, isEmpty in
            UIApplication.shared.isIdleTimerDisabled = !isEmpty
        }
        // If tvOS suspended the app (empty room, screen saver, sleep), listening may have
        // failed: start again on wake so phones can find the TV without quitting the app.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await session.resume() } }
        }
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
    var buzz: BuzzTest.Buzz?
    var isFlashing = false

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
                .scaleEffect(isFlashing ? 1.18 : 1)
                .shadow(color: player.color.color.opacity(isFlashing ? 0.9 : 0), radius: isFlashing ? 40 : 0)
                .animation(.easeOut(duration: 0.15), value: isFlashing)
            Text(player.name).font(.headline)
            if let buzz {
                Text(buzzLabel(buzz))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(isFlashing ? .primary : .secondary)
            }
            if player.isVIP {
                Text("VIP").font(.caption).foregroundStyle(.yellow)
            }
            if !player.isConnected {
                Text("Reconnecting…").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func buzzLabel(_ buzz: BuzzTest.Buzz) -> String {
        guard let latency = buzz.latency else { return "Buzz! ×\(buzz.count)" }
        return "Buzz: \(Int((latency * 1000).rounded())) ms ×\(buzz.count)"
    }
}

/// Debug overlay: each player's round trip in ms. Target < 30 ms; red above 80 ms.
/// Shows typical (p50), worst 5% (p95) and max over the last 60 s, plus how they're connected.
private struct PingOverlay: View {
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
