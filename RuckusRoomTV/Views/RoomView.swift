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
            case .playing(_, let game as TriviaGame):
                TriviaView(director: director, game: game)
            case .playing(_, let game as DrawingGame):
                DrawingView(director: director, game: game)
            case .playing(let info, _):
                Text("\(info.name) isn't on this TV yet.")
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
        case .playing(_, let game):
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

/// Everyone's place and score in the last match and overall (all matches since the TV app
/// opened). Shown on the results screen and in the lobby.
struct ScoreboardTable: View {
    enum Order { case lastMatch, overall }

    let players: [Player]
    var order: Order = .overall

    var body: some View {
        let finished = players.filter { $0.totalScore != nil }
        let last = Dictionary(uniqueKeysWithValues: Standing.rank(finished, scores: scores(\.lastGameScore, finished)).map { ($0.id, $0) })
        let overall = Standing.rank(finished, scores: scores(\.totalScore, finished))
        let overallByID = Dictionary(uniqueKeysWithValues: overall.map { ($0.id, $0) })
        let rows: [Player] = order == .overall
            ? overall.map(\.player)
            : finished.sorted { (last[$0.id]?.place ?? 99) < (last[$1.id]?.place ?? 99) }

        VStack(spacing: 12) {
            HStack(spacing: 24) {
                Text("Player").frame(maxWidth: .infinity, alignment: .leading)
                Text("Last match").frame(width: 300, alignment: .trailing)
                Text("Overall").frame(width: 300, alignment: .trailing)
            }
            .font(.callout.bold())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 28)

            ForEach(rows) { player in
                let lastStanding = last[player.id]
                let overallStanding = overallByID[player.id]
                let leading = order == .overall ? overallStanding?.place == 1 : lastStanding?.place == 1
                HStack(spacing: 24) {
                    HStack(spacing: 18) {
                        PlayerAvatar(player: player, size: 52)
                        Text(player.name).font(.title3)
                        if leading {
                            Image(systemName: "crown.fill").foregroundStyle(.yellow)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    cell(lastStanding).frame(width: 300, alignment: .trailing)
                    cell(overallStanding).frame(width: 300, alignment: .trailing)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 8)
                .background(.white.opacity(leading ? 0.14 : 0.06), in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private func scores(_ key: KeyPath<Player, Int?>, _ players: [Player]) -> [PlayerID: Int] {
        Dictionary(uniqueKeysWithValues: players.map { ($0.id, $0[keyPath: key] ?? 0) })
    }

    private func cell(_ standing: Standing?) -> some View {
        HStack(spacing: 12) {
            if let standing {
                Text(Standing.ordinal(standing.place))
                    .foregroundStyle(standing.place == 1 ? .yellow : .secondary)
                Text("\(standing.score)").monospacedDigit().bold()
            } else {
                Text("–").foregroundStyle(.secondary)
            }
        }
        .font(.title3)
    }
}

/// Final results for any game: winner, last-match and overall scoreboard, play again.
struct GameResultsView: View {
    let director: RoomDirector
    let game: any PausableGame
    /// Seconds until the TV goes back to the lobby on its own.
    @State private var countdown = 30

    var body: some View {
        let standings = game.standings
        VStack(spacing: 36) {
            if let winner = standings.first {
                let tied = standings.filter { $0.place == 1 }
                Text(tied.count > 1 ? "It's a tie!" : "\(winner.player.name) wins!")
                    .font(.system(size: 100, weight: .black, design: .rounded))
                    .foregroundStyle(winner.player.color.color)
            }

            ScoreboardTable(players: director.session.players, order: .lastMatch)
                .frame(width: 1300)

            Text("\(director.leader?.name ?? "The leader") can play again from their phone. Back to the lobby in \(countdown) s.")
                .foregroundStyle(.secondary)
                .monospacedDigit()

            HStack(spacing: 40) {
                Button("Play again") { director.playAgain() }
                Button("Back to games") { director.backToLobby() }
            }
        }
        .task {
            while countdown > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                countdown -= 1
            }
            // Still on this results screen: head back to the lobby (scores stay up there).
            if let current = director.activeGame, current === game {
                director.backToLobby()
            }
        }
    }
}

/// Pause menu for any game: waiting for a dropped player, Resume / Skip / End game.
struct GamePauseOverlay: View {
    let director: RoomDirector
    let game: any PausableGame

    private enum Control: Hashable {
        case skipWaiting, resume, skipStep, endGame, ping
    }

    @FocusState private var focus: Control?

    var body: some View {
        ZStack {
            Color.black.opacity(0.7).ignoresSafeArea()
            VStack(spacing: 40) {
                if !game.waitingFor.isEmpty {
                    let names = director.session.players
                        .filter { game.waitingFor.contains($0.id) }
                        .map(\.name)
                    Image(systemName: "wifi.slash").font(.system(size: 80)).foregroundStyle(.yellow)
                    Text("Waiting for \(ListFormatter.localizedString(byJoining: names))…")
                        .font(.system(size: 64, weight: .bold, design: .rounded))
                    Text("Their phone dropped. The game carries on when they're back.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Button(names.count == 1 ? "Skip \(names[0])" : "Skip them") { director.skipWaiting() }
                        .focused($focus, equals: .skipWaiting)
                }
                if game.isManuallyPaused {
                    Text("Paused")
                        .font(.system(size: 96, weight: .black, design: .rounded))
                    HStack(spacing: 40) {
                        Button("Resume") { director.togglePause() }
                            .focused($focus, equals: .resume)
                        if let skipLabel = game.skipLabel {
                            Button(skipLabel) { director.skipStep() }
                                .focused($focus, equals: .skipStep)
                        }
                        Button("End game") { director.backToLobby() }
                            .focused($focus, equals: .endGame)
                    }
                    if director.debugMode {
                        Button(director.showsPingOverlay ? "Hide ping" : "Show ping") {
                            director.showsPingOverlay.toggle()
                        }
                        .font(.callout)
                        .focused($focus, equals: .ping)
                    }
                }
                Text("Swipe to move, click to choose. \(director.leader?.name ?? "The leader") can also use their phone.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(80)
            .focusSection()
        }
        // Put focus on a button as soon as the menu appears (and when its buttons change),
        // or the remote has nothing to move.
        .onAppear { moveFocusIn() }
        .onChange(of: game.isManuallyPaused) { moveFocusIn() }
        .onChange(of: game.waitingFor) { moveFocusIn() }
    }

    private func moveFocusIn() {
        Task { @MainActor in
            // Let the buttons exist before focusing one.
            try? await Task.sleep(for: .milliseconds(50))
            focus = game.isManuallyPaused ? .resume : (game.waitingFor.isEmpty ? nil : .skipWaiting)
        }
    }
}
