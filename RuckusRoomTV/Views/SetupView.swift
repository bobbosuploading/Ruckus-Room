import RuckusCore
import SwiftUI

/// Before a game: everyone readies up on their phone; the leader starts (phone or remote).
struct SetupView: View {
    let director: RoomDirector
    let info: GameInfo
    @State private var confirmingStartAnyway = false

    var body: some View {
        let theme = RuckusTheme.current
        VStack(spacing: 48) {
            RuckusTitle(info.name, size: 110)
                .popIn()
            Text(info.tagline)
                .font(.ruckus(36, weight: .semibold))
                .foregroundStyle(theme.inkSecondary)
                .multilineTextAlignment(.center)

            // 9 to 12 players: smaller, evenly spaced slots so everyone fits on one row.
            let compact = director.session.players.count > 8
            HStack(spacing: compact ? 12 : 44) {
                ForEach(director.session.players) { player in
                    let ready = player.isReady || player.isVIP
                    VStack(spacing: 12) {
                        PlayerAvatar(player: player, size: compact ? 92 : 124, glowing: ready)
                            .overlay(alignment: .bottomTrailing) {
                                if ready {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: compact ? 38 : 48))
                                        .foregroundStyle(.white, theme.success)
                                        .transition(.scale(scale: 0.2).combined(with: .opacity))
                                }
                            }
                            .scaleEffect(ready ? 1.06 : 1)
                            .animation(.spring(response: 0.35, dampingFraction: 0.45), value: ready)
                        Text(player.name)
                            .font(.ruckus(compact ? 28 : 34, weight: .heavy))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text(player.isVIP ? "Leader" : (player.isReady ? "Ready!" : "Not ready"))
                            .font(.ruckus(compact ? 21 : 24, weight: .bold))
                            .foregroundStyle(player.isVIP ? theme.highlight : (player.isReady ? theme.success : theme.inkSecondary))
                        if player.kid {
                            Text(player.band.label)
                                .font(.ruckus(22, weight: .heavy))
                                .foregroundStyle(theme.accent2)
                        }
                    }
                    .frame(maxWidth: compact ? 132 : nil)
                    .popIn()
                }
            }

            // One row per group (game settings, then read-aloud settings for trivia).
            let choices = director.setupChoices(for: info)
            VStack(spacing: 24) {
                ForEach(Array(Set(choices.map(\.group))).sorted(), id: \.self) { group in
                    HStack(spacing: 40) {
                        ForEach(choices.filter { $0.group == group }) { choice in
                            if choice.menu.isEmpty {
                                // On/off switches stay one press.
                                Button(choice.label) { director.applySetupChoice(choice.id) }
                            } else {
                                // Settings with more values open a dropdown to pick from.
                                PillMenu(label: choice.label) {
                                    ForEach(choice.menu) { item in
                                        PillMenuItem(label: item.label, isSelected: item.isSelected) {
                                            director.applySetupChoice(item.id)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .buttonStyle(.themedPill(size: 28))

            if let note = director.ageNote(for: info) {
                Text(note)
                    .font(.ruckus(28, weight: .semibold))
                    .foregroundStyle(theme.accent2)
                    .multilineTextAlignment(.center)
            }

            if let tip = director.voiceTip(for: info) {
                Text(tip)
                    .font(.ruckus(24, weight: .medium))
                    .foregroundStyle(theme.accent2)
                    .multilineTextAlignment(.center)
            }

            Group {
                if let problem = director.problem(for: info) {
                    Text(problem).foregroundStyle(theme.danger)
                } else if !director.canStart(info) {
                    Text("\(info.name) needs at least \(info.minPlayers) players. Turn on debug tools in the lobby to add bots.")
                        .foregroundStyle(theme.inkSecondary)
                } else if director.playersNotReady.isEmpty {
                    Text("Everyone's ready! \(director.leader?.name ?? "The leader") starts from their phone, or press Start.")
                        .foregroundStyle(theme.success)
                } else {
                    VStack(spacing: 8) {
                        Text("Everyone else: tap \"I'm ready!\" on your phone.")
                        Text("Waiting for \(director.notReadyNames). The game starts once everyone's ready.")
                    }
                    .foregroundStyle(theme.inkSecondary)
                }
            }
            .font(.ruckus(28, weight: .semibold))
            .multilineTextAlignment(.center)

            if info.isFastReaction {
                Label("Fast-reaction game: the iPhone app is a bit quicker than playing in the browser.", systemImage: "bolt.fill")
                    .font(.ruckus(24, weight: .semibold))
                    .foregroundStyle(theme.warning)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 40) {
                if director.playersNotReady.isEmpty {
                    Button("Start") { director.startGame() }
                        .disabled(!director.canStart(info))
                } else {
                    Button("Start anyway") { confirmingStartAnyway = true }
                        .disabled(!director.canStart(info))
                }
                if director.debugMode {
                    Button("Add bot") { director.addBot() }
                        .disabled(director.session.players.count >= HostSession.maxPlayers)
                }
                Button("Back") { director.backToLobby() }
            }
            .buttonStyle(.themedPill)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert("Start without waiting?", isPresented: $confirmingStartAnyway) {
            Button("Start now") { director.startAnyway() }
            Button("Wait for them", role: .cancel) {}
        } message: {
            Text("\(director.notReadyNames) \(director.playersNotReady.count == 1 ? "hasn't" : "haven't") tapped ready. They'll still play.")
        }
        // Keep the leader's "needs N players" message current as people come and go.
        .onChange(of: director.connectedCount) { director.refreshLayouts() }
    }
}
