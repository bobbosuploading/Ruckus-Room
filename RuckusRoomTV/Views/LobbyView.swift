import RuckusCore
import SwiftUI

/// Who's here, a buzzer warm-up, and the game picker (Siri Remote).
struct LobbyView: View {
    let director: RoomDirector
    private var session: HostSession { director.session }

    var body: some View {
        VStack(spacing: hasScores ? 28 : 44) {
            RuckusTitle("Ruckus Room", size: hasScores ? 80 : 124)
                .popIn()

            statusLine

            if session.players.isEmpty {
                VStack(spacing: 18) {
                    Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                        .font(.system(size: 90))
                        .foregroundStyle(theme.accent2)
                        .shadow(color: theme.accent2.opacity(0.7), radius: 20)
                        .pulse(amount: 0.08, period: 1.4)
                    Text("Open Ruckus Room on your iPhone to join.")
                        .font(.ruckus(38, weight: .bold))
                        .foregroundStyle(theme.inkSecondary)
                }
            } else if hasScores {
                // After a match: everyone's places, last match and overall.
                ScoreboardTable(players: session.players)
                    .frame(width: 1300)
                Text("\(director.leader?.name ?? "The leader") picks the next game on their phone, or use the remote.")
                    .font(.ruckus(30, weight: .semibold))
                    .foregroundStyle(theme.inkSecondary)
            } else {
                HStack(spacing: 44) {
                    ForEach(session.players) { player in
                        PlayerTile(
                            player: player,
                            buzz: director.debugMode ? director.buzzTest.lastBuzz[player.id] : nil,
                            isFlashing: director.buzzTest.flashing.contains(player.id)
                        )
                        .popIn()
                        .transition(.scale.combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.45, dampingFraction: 0.6), value: session.players.map(\.id))
                Text(director.debugMode
                     ? "Press Buzz! on your phone to test the buzzers."
                     : "\(director.leader?.name ?? "The leader") picks a game on their phone, or use the remote.")
                    .font(.ruckus(30, weight: .semibold))
                    .foregroundStyle(theme.inkSecondary)
            }

            HStack(spacing: 44) {
                ForEach(Array(RoomDirector.games.enumerated()), id: \.element.id) { index, info in
                    Button {
                        director.choose(info)
                    } label: {
                        GameCardLabel(info: info, color: theme.gameColor(index))
                    }
                    .buttonStyle(.themedCard)
                    .popIn(delay: 0.2 + Double(index) * 0.1)
                }
            }
            .padding(.top, 10)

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
            .buttonStyle(.themedPill(size: 22))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var theme: RuckusTheme { .current }

    private var hasScores: Bool {
        session.players.contains { $0.totalScore != nil }
    }

    @ViewBuilder private var statusLine: some View {
        switch session.status {
        case .idle, .starting:
            RuckusPill("Starting…", systemImage: "antenna.radiowaves.left.and.right")
        case .listening:
            RuckusPill("Ready for players: \(session.roomName)", systemImage: "antenna.radiowaves.left.and.right")
        case .failed(let reason):
            RuckusPill(reason, systemImage: "exclamationmark.triangle", color: theme.danger)
        }
    }
}

private struct PlayerTile: View {
    let player: Player
    var buzz: BuzzTest.Buzz?
    var isFlashing = false

    var body: some View {
        let theme = RuckusTheme.current
        VStack(spacing: 12) {
            PlayerAvatar(player: player, size: 150, glowing: isFlashing)
                .overlay(alignment: .top) {
                    if player.isVIP {
                        Image(systemName: "crown.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(theme.highlight)
                            .shadow(color: theme.highlight.opacity(0.7), radius: 12)
                            .rotationEffect(.degrees(-14))
                            .offset(x: -44, y: -30)
                    }
                }
                .scaleEffect(isFlashing ? 1.18 : 1)
                .animation(.spring(response: 0.2, dampingFraction: 0.4), value: isFlashing)
            Text(player.name).font(.ruckus(36, weight: .heavy))
            if let total = player.totalScore {
                Text("Total \(total)")
                    .font(.ruckus(24, weight: .bold).monospacedDigit())
                    .foregroundStyle(theme.inkSecondary)
            }
            if let buzz {
                Text(buzzLabel(buzz))
                    .font(.ruckus(22, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(isFlashing ? theme.ink : theme.inkSecondary)
            }
            if player.isVIP {
                Text("Leader").font(.ruckus(22, weight: .heavy)).foregroundStyle(theme.highlight)
            }
            if !player.isConnected {
                Text("Reconnecting…").font(.ruckus(22, weight: .semibold)).foregroundStyle(theme.inkSecondary)
            }
        }
    }

    private func buzzLabel(_ buzz: BuzzTest.Buzz) -> String {
        guard let latency = buzz.latency else { return "Buzz! ×\(buzz.count)" }
        return "Buzz: \(Int((latency * 1000).rounded())) ms ×\(buzz.count)"
    }
}

/// A game on the lobby picker: name, tagline, and a tilted badge in the game's color.
struct GameCardLabel: View {
    let info: GameInfo
    let color: Color

    var body: some View {
        let theme = RuckusTheme.current
        VStack(alignment: .leading, spacing: 10) {
            Text(info.name)
                .font(.ruckus(44, weight: .black))
                .foregroundStyle(theme.cardInk)
            Text(info.tagline)
                .font(.ruckus(24, weight: .medium))
                .foregroundStyle(theme.cardInkSecondary)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
                .padding(.trailing, 70)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 26)
        .frame(width: 520, height: 210, alignment: .topLeading)
        .overlay(alignment: .topTrailing) {
            Image(systemName: Self.symbol(for: info))
                .font(.system(size: 36, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 72, height: 72)
                .ruckusTile(color, cornerRadius: 20)
                .rotationEffect(.degrees(8))
                .padding(20)
        }
    }

    /// A symbol per game; new games fall back to a sparkle.
    static func symbol(for info: GameInfo) -> String {
        switch info.id {
        case TriviaGame.info.id: "questionmark"
        case TriviaGame.buzzInfo.id: "bolt.fill"
        case DrawingGame.info.id: "pencil.tip"
        default: "sparkles"
        }
    }
}
