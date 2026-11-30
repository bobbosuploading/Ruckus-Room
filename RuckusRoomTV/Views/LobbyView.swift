import RuckusCore
import SwiftUI

/// Who's here, a buzzer warm-up, and the game picker (Siri Remote).
struct LobbyView: View {
    let director: RoomDirector
    private var session: HostSession { director.session }

    var body: some View {
        VStack(spacing: hasScores ? 28 : 44) {
            Text("Ruckus Room")
                .font(.system(size: hasScores ? 64 : 96, weight: .black, design: .rounded))

            statusLine

            if session.players.isEmpty {
                Text("Open Ruckus Room on your iPhone to join.")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            } else if hasScores {
                // After a match: everyone's places, last match and overall.
                ScoreboardTable(players: session.players)
                    .frame(width: 1300)
                Text("\(director.leader?.name ?? "The leader") picks the next game on their phone, or use the remote.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 32) {
                    ForEach(session.players) { player in
                        PlayerTile(
                            player: player,
                            buzz: director.debugMode ? director.buzzTest.lastBuzz[player.id] : nil,
                            isFlashing: director.buzzTest.flashing.contains(player.id)
                        )
                    }
                }
                Text(director.debugMode
                     ? "Press Buzz! on your phone to test the buzzers."
                     : "\(director.leader?.name ?? "The leader") picks a game on their phone, or use the remote.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 20) {
                Text("Pick a game").font(.headline).foregroundStyle(.secondary)
                HStack(spacing: 40) {
                    ForEach(RoomDirector.games) { info in
                        Button {
                            director.choose(info)
                        } label: {
                            VStack(spacing: 8) {
                                Text(info.name).font(.title2.bold())
                                Text(info.tagline)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(width: 520, height: 170)
                        }
                    }
                }
            }

            HStack(spacing: 32) {
                if director.debugMode {
                    Button("Add bot") { director.addBot() }
                        .disabled(session.players.count >= HostSession.maxPlayers)
                    if !director.bots.isEmpty {
                        Button("Remove bots") { director.removeBots() }
                    }
                    Button(director.showsPingOverlay ? "Hide ping" : "Show ping") {
                        director.showsPingOverlay.toggle()
                    }
                    Button(session.isFastPing ? "Fast ping: on" : "Fast ping: off") {
                        session.setFastPing(!session.isFastPing)
                    }
                }
                Button(director.debugMode ? "Debug tools: on" : "Debug tools: off") {
                    director.debugMode.toggle()
                }
            }
            .font(.callout)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var hasScores: Bool {
        session.players.contains { $0.totalScore != nil }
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
            PlayerAvatar(player: player)
                .scaleEffect(isFlashing ? 1.18 : 1)
                .shadow(color: player.color.color.opacity(isFlashing ? 0.9 : 0), radius: isFlashing ? 40 : 0)
                .animation(.easeOut(duration: 0.15), value: isFlashing)
            Text(player.name).font(.headline)
            if let total = player.totalScore {
                Text("Total \(total)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let buzz {
                Text(buzzLabel(buzz))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(isFlashing ? .primary : .secondary)
            }
            if player.isVIP {
                Label("Leader", systemImage: "crown.fill").font(.caption).foregroundStyle(.yellow)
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
