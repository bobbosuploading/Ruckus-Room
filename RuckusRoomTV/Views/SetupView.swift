import RuckusCore
import SwiftUI

/// Before a game: everyone readies up on their phone; the leader starts (phone or remote).
struct SetupView: View {
    let director: RoomDirector
    let info: GameInfo

    var body: some View {
        VStack(spacing: 48) {
            Text(info.name)
                .font(.system(size: 96, weight: .black, design: .rounded))
            Text(info.tagline)
                .font(.title2)
                .foregroundStyle(.secondary)

            HStack(spacing: 40) {
                ForEach(director.session.players) { player in
                    VStack(spacing: 12) {
                        PlayerAvatar(player: player, size: 120)
                            .overlay(alignment: .bottomTrailing) {
                                if player.isReady || player.isVIP {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 44))
                                        .foregroundStyle(.white, .green)
                                }
                            }
                        Text(player.name).font(.headline)
                        Text(player.isVIP ? "Leader" : (player.isReady ? "Ready" : "Not ready"))
                            .font(.caption)
                            .foregroundStyle(player.isVIP ? .yellow : (player.isReady ? .green : .secondary))
                    }
                }
            }

            HStack(spacing: 40) {
                Button("Topic: \(director.topicName)") { director.cycleTopic() }
                Button("Difficulty: \(director.difficulty.name)") { director.cycleDifficulty() }
            }

            if let problem = director.contentProblem {
                Text(problem).foregroundStyle(.red)
            } else if !director.canStart(info) {
                Text("\(info.name) needs at least \(info.minPlayers) players. Turn on debug tools in the lobby to add bots.")
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    Text("Everyone else: tap \"I'm ready!\" on your phone.")
                    Text("\(director.leader?.name ?? "The leader") starts from their phone, or press Start.")
                }
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 40) {
                Button("Start") { director.startGame() }
                    .disabled(!director.canStart(info))
                if director.debugMode {
                    Button("Add bot") { director.addBot() }
                        .disabled(director.session.players.count >= HostSession.maxPlayers)
                }
                Button("Back") { director.backToLobby() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Keep the leader's "needs N players" message current as people come and go.
        .onChange(of: director.connectedCount) { director.refreshLayouts() }
    }
}
