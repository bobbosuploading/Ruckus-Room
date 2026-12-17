import RuckusCore
import SwiftUI
import UIKit

/// The TV's root: shows the lobby, a game's setup, or the game, plus the ping overlay.
struct RoomView: View {
    let director: RoomDirector
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ThemeBackground()

            switch director.screen {
            case .lobby:
                LobbyView(director: director)
            case .setup(let info):
                SetupView(director: director, info: info)
            case .playing(_, let game as TriviaGame):
                TriviaView(director: director, game: game)
            case .playing(_, let game as DrawingGame):
                DrawingView(director: director, game: game)
            case .playing(_, let game as PachisiGame):
                PachisiView(director: director, game: game)
            case .playing(_, let game as TapFrenzyGame):
                MinigameScreen(director: director, game: game) { TapFrenzyStage(game: game) }
            case .playing(_, let game as EchoGame):
                MinigameScreen(director: director, game: game) { EchoStage(game: game) }
            case .playing(_, let game as HotPotatoGame):
                MinigameScreen(director: director, game: game) { HotPotatoStage(game: game) }
            case .playing(_, let game as FaceOffGame):
                MinigameScreen(director: director, game: game) { FaceOffStage(game: game) }
            case .playing(_, let game as SameBrainGame):
                MinigameScreen(director: director, game: game) { SameBrainStage(game: game) }
            case .playing(_, let game as MostLikelyGame):
                MinigameScreen(director: director, game: game) { MostLikelyStage(game: game) }
            case .playing(_, let game as BluffGame):
                MinigameScreen(director: director, game: game) { BluffStage(game: game) }
            case .playing(_, let game as ScribbleChainGame):
                MinigameScreen(director: director, game: game) { ScribbleChainStage(game: game) }
            case .playing(_, let game as OddOneOutGame):
                MinigameScreen(director: director, game: game) { OddOneOutStage(game: game) }
            case .playing(let info, _):
                Text("\(info.name) isn't on this TV yet.")
            }

            if director.showsPingOverlay {
                PingOverlay(session: director.session)
                    .padding(48)
                    .allowsHitTesting(false)
            }
        }
        .foregroundStyle(RuckusTheme.current.ink)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: director.screen.animationKey)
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
            if phase == .active {
                Task { await director.session.resume() }
                director.updateMusic()
            }
        }
        // Lobby music starts with the app (later changes follow the screen).
        .onAppear { director.updateMusic() }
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

private extension RoomDirector.Screen {
    /// Changes when the TV moves between lobby, setup and a game, to animate the switch.
    var animationKey: String {
        switch self {
        case .lobby: "lobby"
        case .setup(let info): "setup-\(info.id)"
        case .playing(let info, _): "playing-\(info.id)"
        }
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

    /// How wide to show the table: wider for 9 to 12 players, which get two columns.
    static func width(for players: [Player]) -> CGFloat {
        players.filter { $0.totalScore != nil }.count > 8 ? 1640 : 1300
    }

    var body: some View {
        let finished = players.filter { $0.totalScore != nil }
        let last = Dictionary(uniqueKeysWithValues: Standing.rank(finished, scores: scores(\.lastGameScore, finished)).map { ($0.id, $0) })
        let overall = Standing.rank(finished, scores: scores(\.totalScore, finished))
        let overallByID = Dictionary(uniqueKeysWithValues: overall.map { ($0.id, $0) })
        let rows: [Player] = order == .overall
            ? overall.map(\.player)
            : finished.sorted { (last[$0.id]?.place ?? 99) < (last[$1.id]?.place ?? 99) }

        // 9 to 12 players: two side-by-side columns of shorter rows, so the whole table still
        // fits on screen under the winner.
        let metrics = Metrics(compact: rows.count > 8)
        let half = (rows.count + 1) / 2
        let columns: [[Player]] = metrics.compact ? [Array(rows.prefix(half)), Array(rows.dropFirst(half))] : [rows]
        HStack(alignment: .top, spacing: 32) {
            ForEach(columns.indices, id: \.self) { column in
                VStack(spacing: metrics.rowSpacing) {
                    HStack(spacing: 24) {
                        Text("Player").frame(maxWidth: .infinity, alignment: .leading)
                        Text(metrics.compact ? "Last" : "Last match").frame(width: metrics.cellWidth, alignment: .trailing)
                        Text("Overall").frame(width: metrics.cellWidth, alignment: .trailing)
                    }
                    .font(.ruckus(metrics.headerFont, weight: .bold))
                    .foregroundStyle(RuckusTheme.current.inkSecondary)
                    .padding(.horizontal, metrics.inset)

                    ForEach(Array(columns[column].enumerated()), id: \.element.id) { offset, player in
                        let lastStanding = last[player.id]
                        let overallStanding = overallByID[player.id]
                        let leading = order == .overall ? overallStanding?.place == 1 : lastStanding?.place == 1
                        row(player, last: lastStanding, overall: overallStanding, leading: leading, metrics: metrics)
                            .popIn(delay: 0.1 + Double(column * half + offset) * metrics.popInStep)
                    }
                }
            }
        }
    }

    /// Sizes for up to 8 rows, or a compact two-column table for 9 to 12.
    private struct Metrics {
        let compact: Bool
        var rowSpacing: CGFloat { compact ? 8 : 12 }
        var cellWidth: CGFloat { compact ? 150 : 300 }
        var headerFont: CGFloat { compact ? 22 : 26 }
        var nameFont: CGFloat { compact ? 30 : 36 }
        var cellFont: CGFloat { compact ? 28 : 34 }
        var avatar: CGFloat { compact ? 44 : 56 }
        var crown: CGFloat { compact ? 24 : 30 }
        var inset: CGFloat { compact ? 20 : 28 }
        var verticalPadding: CGFloat { compact ? 6 : 10 }
        var cornerRadius: CGFloat { compact ? 18 : 22 }
        var popInStep: Double { compact ? 0.05 : 0.08 }
    }

    private func row(_ player: Player, last: Standing?, overall: Standing?, leading: Bool, metrics: Metrics) -> some View {
        HStack(spacing: metrics.compact ? 16 : 24) {
            HStack(spacing: metrics.compact ? 14 : 18) {
                PlayerAvatar(player: player, size: metrics.avatar, glowing: leading)
                Text(player.name)
                    .font(.ruckus(metrics.nameFont, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if leading {
                    Image(systemName: "crown.fill")
                        .font(.system(size: metrics.crown))
                        .foregroundStyle(RuckusTheme.current.highlight)
                        .shadow(color: RuckusTheme.current.highlight.opacity(0.7), radius: 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            cell(last, metrics: metrics).frame(width: metrics.cellWidth, alignment: .trailing)
            cell(overall, metrics: metrics).frame(width: metrics.cellWidth, alignment: .trailing)
        }
        .padding(.horizontal, metrics.inset)
        .padding(.vertical, metrics.verticalPadding)
        .ruckusCard(cornerRadius: metrics.cornerRadius, highlighted: leading)
    }

    private func scores(_ key: KeyPath<Player, Int?>, _ players: [Player]) -> [PlayerID: Int] {
        Dictionary(uniqueKeysWithValues: players.map { ($0.id, $0[keyPath: key] ?? 0) })
    }

    private func cell(_ standing: Standing?, metrics: Metrics) -> some View {
        HStack(spacing: metrics.compact ? 8 : 12) {
            if let standing {
                Text(Standing.ordinal(standing.place))
                    .foregroundStyle(standing.place == 1 ? RuckusTheme.current.highlight : RuckusTheme.current.inkSecondary)
                Text("\(standing.score)").monospacedDigit().fontWeight(.black)
            } else {
                Text("–").foregroundStyle(RuckusTheme.current.inkSecondary)
            }
        }
        .font(.ruckus(metrics.cellFont, weight: .bold))
    }
}

/// Final results for any game: winner, last-match and overall scoreboard, play again.
struct GameResultsView: View {
    let director: RoomDirector
    let game: any PausableGame
    /// Seconds until the TV goes back to the lobby on its own.
    @State private var countdown = 30
    @State private var celebrate = 0

    var body: some View {
        let standings = game.standings
        VStack(spacing: 36) {
            if let winner = standings.first {
                let tied = standings.filter { $0.place == 1 }
                VStack(spacing: 12) {
                    if tied.count == 1 {
                        PlayerAvatar(player: winner.player, size: director.session.players.count > 8 ? 120 : 150, glowing: true)
                            .overlay(alignment: .top) {
                                Image(systemName: "crown.fill")
                                    .font(.system(size: 70))
                                    .foregroundStyle(RuckusTheme.current.highlight)
                                    .shadow(color: RuckusTheme.current.highlight.opacity(0.8), radius: 20)
                                    .rotationEffect(.degrees(-12))
                                    .offset(x: -40, y: -66)
                            }
                            .popIn()
                    }
                    RuckusTitle(game.resultsTitle ?? (tied.count > 1 ? "It's a tie!" : "\(winner.player.name) wins!"), size: 110)
                        .popIn(delay: 0.15)
                        .pulse(amount: 0.03, period: 1.6)
                }
            }

            ScoreboardTable(players: director.session.players, order: .lastMatch)
                .frame(width: ScoreboardTable.width(for: director.session.players))

            Text("\(director.leader?.name ?? "The leader") can play again from their phone. Back to the lobby in \(countdown) s.")
                .font(.ruckus(28, weight: .semibold))
                .foregroundStyle(RuckusTheme.current.inkSecondary)
                .monospacedDigit()

            HStack(spacing: 40) {
                Button("Play again") { director.playAgain() }
                Button("Back to games") { director.backToLobby() }
            }
            .buttonStyle(.themedPill)
        }
        .overlay {
            ConfettiBurst(trigger: celebrate, count: 220, duration: 4)
                .ignoresSafeArea()
        }
        .onAppear {
            // A second wave a moment later keeps the party going.
            celebrate += 1
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2.2))
                celebrate += 1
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
            RuckusTheme.current.backgroundBottom.opacity(0.85).ignoresSafeArea()
            VStack(spacing: 40) {
                if !game.waitingFor.isEmpty {
                    let names = director.session.players
                        .filter { game.waitingFor.contains($0.id) }
                        .map(\.name)
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 80))
                        .foregroundStyle(RuckusTheme.current.highlight)
                        .pulse(amount: 0.08)
                    RuckusTitle("Waiting for \(ListFormatter.localizedString(byJoining: names))…", size: 64, tilt: false)
                    Text("Their phone dropped. The game carries on when they're back.")
                        .font(.ruckus(30, weight: .semibold))
                        .foregroundStyle(RuckusTheme.current.inkSecondary)
                    Button(names.count == 1 ? "Skip \(names[0])" : "Skip them") { director.skipWaiting() }
                        .buttonStyle(.themedPill)
                        .focused($focus, equals: .skipWaiting)
                }
                if game.isManuallyPaused {
                    RuckusTitle("Paused", size: 110)
                    if let name = director.pauserName {
                        Text("Paused by \(name). \(name) or the remote can resume.")
                            .font(.ruckus(34, weight: .bold))
                            .foregroundStyle(RuckusTheme.current.highlight)
                    }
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
                    .buttonStyle(.themedPill)
                    if director.debugMode {
                        Button(director.showsPingOverlay ? "Hide ping" : "Show ping") {
                            director.showsPingOverlay.toggle()
                        }
                        .buttonStyle(.themedPill(size: 24))
                        .focused($focus, equals: .ping)
                    }
                }
                Text("Swipe to move, click to choose. Anyone can pause from their phone; \(director.leader?.name ?? "the leader") can also skip or end the game there.")
                    .font(.ruckus(24, weight: .medium))
                    .foregroundStyle(RuckusTheme.current.inkSecondary)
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

// MARK: - Theme pieces for the TV

// TV-only pieces of the shared theme: focus-aware button styles for the Siri Remote.
// Everything else (colors, cards, confetti) lives in RuckusCore's Theme folder.

/// A big themed card (the game picker). Grows and glows when focused.
struct ThemedCardButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 34

    func makeBody(configuration: Configuration) -> some View {
        FocusCard(configuration: configuration, cornerRadius: cornerRadius)
    }

    private struct FocusCard: View {
        let configuration: Configuration
        let cornerRadius: CGFloat
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .ruckusCard(cornerRadius: cornerRadius, highlighted: isFocused)
                .scaleEffect(configuration.isPressed ? 1.02 : (isFocused ? 1.08 : 1))
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isFocused)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}

/// A rounded pill button ("Play again", "Start", "Resume"). The focused one fills with the
/// accent color.
struct ThemedPillButtonStyle: ButtonStyle {
    var fontSize: CGFloat = 34

    func makeBody(configuration: Configuration) -> some View {
        FocusPill(configuration: configuration, fontSize: fontSize)
    }

    private struct FocusPill: View {
        let configuration: Configuration
        let fontSize: CGFloat
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let theme = RuckusTheme.current
            configuration.label
                .font(.ruckus(fontSize, weight: .heavy))
                .foregroundStyle(isFocused ? Color.white : theme.cardInk)
                .padding(.horizontal, fontSize * 1.1)
                .padding(.vertical, fontSize * 0.5)
                .background(isFocused ? AnyShapeStyle(theme.accent.gradient) : AnyShapeStyle(theme.card), in: Capsule())
                .overlay(Capsule().strokeBorder(isFocused ? Color.white.opacity(0.8) : theme.cardStroke, lineWidth: 3))
                .shadow(color: isFocused ? theme.accent.opacity(0.8) : .clear, radius: 24)
                .scaleEffect(configuration.isPressed ? 1.0 : (isFocused ? 1.1 : 1))
                .opacity(isEnabled ? 1 : 0.4)
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isFocused)
        }
    }
}

/// A dropdown that looks like a themed pill ("Crowd: Family ⌄", "Topic: Animals ⌄"). Pressing it
/// opens the system menu of choices, so a setting with several values is one pick away instead
/// of pressing through all of them. Takes the pill style from the environment (`.themedPill`).
struct PillMenu<Items: View>: View {
    let label: String
    @ViewBuilder let items: () -> Items

    var body: some View {
        Menu {
            items()
        } label: {
            HStack(spacing: 12) {
                Text(label)
                Image(systemName: "chevron.down")
                    .font(.system(size: 18, weight: .heavy))
            }
        }
        .menuStyle(.button)
    }
}

/// One choice in a `PillMenu`, with a checkmark on the current one.
struct PillMenuItem: View {
    let label: String
    let isSelected: Bool
    var systemImage: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if isSelected {
                Label(label, systemImage: "checkmark")
            } else if let systemImage {
                Label(label, systemImage: systemImage)
            } else {
                Text(label)
            }
        }
    }
}

extension ButtonStyle where Self == ThemedPillButtonStyle {
    static var themedPill: ThemedPillButtonStyle { ThemedPillButtonStyle() }
    static func themedPill(size: CGFloat) -> ThemedPillButtonStyle { ThemedPillButtonStyle(fontSize: size) }
}

extension ButtonStyle where Self == ThemedCardButtonStyle {
    static var themedCard: ThemedCardButtonStyle { ThemedCardButtonStyle() }
}

/// The big intro countdown number with a bounce on each tick.
struct CountdownNumber: View {
    let seconds: Int

    var body: some View {
        let theme = RuckusTheme.current
        Text("\(seconds)")
            .font(.ruckus(170, weight: .black))
            .monospacedDigit()
            .foregroundStyle(theme.highlight)
            .shadow(color: theme.highlight.opacity(0.6), radius: 30)
            .contentTransition(.numericText(countsDown: true))
            .id(seconds)
            .transition(.scale(scale: 1.6).combined(with: .opacity))
            .animation(.spring(response: 0.35, dampingFraction: 0.5), value: seconds)
    }
}

// MARK: - Minigames (Tap Frenzy, Echo, Hot Potato)
// Kept in this file so adding them needed no project regeneration.

/// Shared frame for the quick games: the game's stage, results when it's over, pause menu.
struct MinigameScreen<Stage: View>: View {
    let director: RoomDirector
    let game: any PausableGame
    @ViewBuilder let stage: () -> Stage

    var body: some View {
        ZStack {
            if game.isFinished {
                GameResultsView(director: director, game: game)
            } else {
                stage()
                    // Something has to hold focus for the remote's Play/Pause and Menu to arrive.
                    .focusable(!game.isPaused)
                    .disabled(game.isPaused)
            }
            if game.isPaused {
                GamePauseOverlay(director: director, game: game)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Title, how to play, and the intro countdown.
private struct MinigameIntro: View {
    let info: GameInfo
    let howTo: String
    /// An extra rule worth calling out, like who gets how many lives.
    var note: String? = nil
    let seconds: Int

    var body: some View {
        VStack(spacing: 40) {
            RuckusTitle(info.name, size: 130).popIn()
            Text(howTo)
                .font(.ruckus(40, weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(RuckusTheme.current.inkSecondary)
            if let note {
                Text(note)
                    .font(.ruckus(34, weight: .bold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
                    .padding(.vertical, 18)
                    .ruckusCard()
            }
            CountdownNumber(seconds: seconds)
        }
        .padding(.horizontal, 140)
    }
}

struct TapFrenzyStage: View {
    let game: TapFrenzyGame

    var body: some View {
        let theme = RuckusTheme.current
        switch game.phase {
        case .notStarted, .intro:
            MinigameIntro(info: TapFrenzyGame.info, howTo: "When the big button shows up on your phone,\ntap it as fast as you can!", seconds: Int(game.timeLeft.rounded(.up)))
        case .ready:
            VStack(spacing: 30) {
                RuckusPill("Round \(game.round) of \(game.settings.rounds)")
                RuckusTitle("Fingers ready…", size: 100)
                CountdownNumber(seconds: Int(game.timeLeft.rounded(.up)))
            }
        case .tapping, .reveal, .finished:
            let players = game.players
            let best = max(1, players.map { game.roundTaps[$0.id] ?? 0 }.max() ?? 1)
            let roundBest = game.roundPoints.values.max() ?? 0
            VStack(spacing: 34) {
                HStack {
                    RuckusTitle(game.phase == .tapping ? "TAP TAP TAP!" : "Time's up!", size: 90)
                    Spacer()
                    if game.phase == .tapping {
                        ThemedTimerRing(fraction: game.timeLeft / game.settings.tapTime, seconds: Int(game.timeLeft.rounded(.up)), size: 120)
                    }
                }
                // 9 to 12 players get slimmer rows so the race still fits on screen.
                let compact = players.count > 8
                VStack(spacing: compact ? 8 : 18) {
                    ForEach(players) { player in
                        let taps = game.roundTaps[player.id] ?? 0
                        HStack(spacing: 24) {
                            PlayerAvatar(player: player, size: compact ? 46 : 70)
                                .overlay(alignment: .top) {
                                    // The round's fastest fingers get a crown.
                                    if game.phase == .reveal, roundBest > 0, game.roundPoints[player.id] == roundBest {
                                        Text("👑").font(.system(size: compact ? 32 : 44)).offset(y: compact ? -28 : -40).popIn()
                                    }
                                }
                            Text(player.name).font(.ruckus(compact ? 28 : 34, weight: .heavy)).frame(width: compact ? 220 : 260, alignment: .leading).lineLimit(1)
                            GeometryReader { proxy in
                                Capsule()
                                    .fill(player.color.color.gradient)
                                    .frame(width: max(24, proxy.size.width * Double(taps) / Double(best)))
                                    .shadow(color: player.color.color.opacity(0.7), radius: 12)
                                    .animation(.spring(response: 0.25, dampingFraction: 0.7), value: taps)
                            }
                            .frame(height: compact ? 32 : 46)
                            Text(game.phase == .reveal ? "\(taps)  +\(game.roundPoints[player.id] ?? 0)" : "\(taps)")
                                .font(.ruckus(compact ? 32 : 40, weight: .black).monospacedDigit())
                                .frame(width: 220, alignment: .trailing)
                        }
                    }
                }
                .padding(compact ? 28 : 36)
                .ruckusCard()
                if game.phase == .reveal, players.contains(where: \.kid) {
                    Text("Kids' taps count extra")
                        .font(.ruckus(26, weight: .semibold))
                        .foregroundStyle(theme.inkSecondary)
                }
            }
            .padding(.horizontal, 120)
            .overlay {
                // "GO!" slams onto the screen as the tapping starts.
                if game.phase == .tapping {
                    GoFlash().id(game.round)
                }
            }
        }
    }
}

struct EchoStage: View {
    let game: EchoGame

    var body: some View {
        switch game.phase {
        case .notStarted, .intro:
            MinigameIntro(info: EchoGame.info, howTo: "Watch the colors light up here,\nthen tap them back in the same order on your phone!", note: game.livesRule, seconds: Int(game.timeLeft.rounded(.up)))
        default:
            HStack(spacing: 80) {
                pads
                VStack(alignment: .leading, spacing: 26) {
                    RuckusPill("Round \(game.round) · \(game.sequence.count) colors")
                    Text(headline)
                        .font(.ruckus(54, weight: .black))
                    if game.phase == .repeating {
                        ThemedTimerBar(fraction: game.timeLeft / max(1, game.settings.baseInputTime + game.settings.inputTimePerStep * Double(game.sequence.count)))
                            .frame(width: 600)
                    }
                    // 9 to 12 players get slimmer rows so the list fits beside the pads.
                    let compact = game.players.count > 8
                    VStack(alignment: .leading, spacing: compact ? 6 : 14) {
                        ForEach(game.players) { player in
                            HStack(spacing: 18) {
                                PlayerAvatar(player: player, size: compact ? 40 : 56)
                                Text(player.name).font(.ruckus(compact ? 26 : 32, weight: .heavy)).frame(width: 240, alignment: .leading).lineLimit(1)
                                Text(String(repeating: "❤️", count: max(0, game.lives[player.id] ?? 0)))
                                    .font(.system(size: compact ? 22 : 26))
                                    .frame(width: 120, alignment: .leading)
                                Text(status(player.id)).font(.ruckus(compact ? 26 : 30, weight: .heavy))
                            }
                            .opacity(game.isOut(player.id) && game.progress[player.id] == nil ? 0.4 : 1)
                        }
                    }
                    if game.hasMixedLives {
                        Text("❤️ Kids start with extra lives. The younger, the more!")
                            .font(.ruckus(compact ? 22 : 26, weight: .semibold))
                            .foregroundStyle(RuckusTheme.current.inkSecondary)
                    }
                }
                .frame(width: 760, alignment: .leading)
            }
        }
    }

    private var headline: String {
        switch game.phase {
        case .showing: "Watch!"
        case .repeating: "Your turn! Tap it back."
        case .roundEnd: "Round over"
        default: ""
        }
    }

    private func status(_ id: PlayerID) -> String {
        switch game.progress[id] {
        case .done: "✓ Got it"
        case .missed: game.isOut(id) ? "💥 Out!" : "✗ Oops"
        case .working(let step): game.phase == .repeating ? "\(step) / \(game.sequence.count)" : ""
        case nil: game.isOut(id) ? "Out" : ""
        }
    }

    private var pads: some View {
        let lit = game.litPad
        return LazyVGrid(columns: [GridItem(.fixed(300), spacing: 30), GridItem(.fixed(300), spacing: 30)], spacing: 30) {
            ForEach(EchoGame.pads.indices, id: \.self) { index in
                let color = EchoGame.pads[index].color
                RoundedRectangle(cornerRadius: 44)
                    .fill(color.gradient)
                    .frame(width: 300, height: 300)
                    .brightness(lit == index ? 0.25 : -0.25)
                    .saturation(lit == index ? 1.2 : 0.55)
                    .scaleEffect(lit == index ? 1.08 : 1)
                    .shadow(color: color.opacity(lit == index ? 1 : 0), radius: 50)
                    .overlay(RoundedRectangle(cornerRadius: 44).strokeBorder(.white.opacity(lit == index ? 0.9 : 0.15), lineWidth: 8))
                    .animation(.easeOut(duration: 0.12), value: lit)
            }
        }
    }
}

struct HotPotatoStage: View {
    let game: HotPotatoGame

    var body: some View {
        switch game.phase {
        case .notStarted, .intro:
            MinigameIntro(info: HotPotatoGame.info, howTo: "Got the potato? Tap PASS on your phone, fast!\nDon't be holding it when it pops!", seconds: Int(game.timeLeft.rounded(.up)))
        default:
            VStack(spacing: 60) {
                RuckusPill("Round \(game.round) of \(game.settings.rounds)")
                RuckusTitle(title, size: 100)
                // 9 to 12 players: narrower slots so everyone fits on one row.
                let compact = game.players.count > 8
                HStack(spacing: compact ? 12 : 40) {
                    ForEach(game.players) { player in
                        VStack(spacing: 14) {
                            ZStack {
                                if player.id == game.holder {
                                    potato.offset(y: -10)
                                }
                            }
                            .frame(height: 130)
                            PlayerAvatar(player: player, size: compact ? 90 : 120, glowing: player.id == game.holder)
                            Text(player.name).font(.ruckus(compact ? 26 : 30, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                            Text("\(game.scores[player.id] ?? 0)")
                                .font(.ruckus(28, weight: .bold).monospacedDigit())
                                .foregroundStyle(RuckusTheme.current.inkSecondary)
                        }
                        .frame(width: compact ? 130 : 180)
                    }
                }
                .animation(.spring(response: 0.25, dampingFraction: 0.55), value: game.holder)
            }
            .bigShake(on: game.popped.count)
            .overlay {
                if game.phase == .popped {
                    ExplosionFlash().id(game.round)
                }
            }
        }
    }

    private var title: String {
        switch game.phase {
        case .ready: "Get ready…"
        case .passing: "Pass it!"
        case .popped: "KABOOM!"
        default: ""
        }
    }

    /// Jitters harder as the round goes on; a burst once it pops.
    /// Glows hotter (orange, then red) and throbs faster as the fuse burns down.
    @ViewBuilder private var potato: some View {
        if game.phase == .popped {
            Text("💥").font(.system(size: 160)).popIn()
        } else {
            TimelineView(.animation) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let heat = game.heat
                let shake = 4 + 22 * heat
                let throb = 1 + 0.08 * heat * max(0, sin(t * .pi * 2 / HotPotatoGame.fuseInterval(heat: heat)))
                Text("🥔")
                    .font(.system(size: 110))
                    .scaleEffect(throb)
                    .shadow(color: Color(red: 1, green: 0.55 - 0.45 * heat, blue: 0.1).opacity(0.25 + 0.75 * heat), radius: 10 + 40 * heat)
                    .rotationEffect(.degrees(sin(t * (12 + 30 * heat)) * shake))
                    .offset(x: cos(t * 23) * shake * 0.4)
            }
        }
    }
}

/// The potato blowing up: the whole screen flashes white-hot, then orange, then fades, with
/// a shockwave ring racing out from the middle.
private struct ExplosionFlash: View {
    @State private var flash = 1.0
    @State private var ring = 0.1

    var body: some View {
        ZStack {
            RadialGradient(
                colors: [.white, Color(red: 1, green: 0.75, blue: 0.2), Color(red: 1, green: 0.3, blue: 0.1).opacity(0.85)],
                center: .center, startRadius: 0, endRadius: 1200
            )
            .opacity(flash)
            Circle()
                .strokeBorder(Color(red: 1, green: 0.85, blue: 0.3), lineWidth: 60 * (1.1 - ring))
                .frame(width: 2400, height: 2400)
                .scaleEffect(ring)
                .opacity(1.1 - ring)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeOut(duration: 0.9)) { flash = 0 }
            withAnimation(.easeOut(duration: 0.8)) { ring = 1.1 }
        }
    }
}

/// "GO!" slamming down huge, then shrinking away.
private struct GoFlash: View {
    @State private var scale = 3.0
    @State private var opacity = 1.0

    var body: some View {
        let theme = RuckusTheme.current
        Text("GO!")
            .font(.ruckus(320, weight: .black))
            .foregroundStyle(theme.highlight)
            .shadow(color: theme.highlight.opacity(0.8), radius: 50)
            .scaleEffect(scale)
            .opacity(opacity)
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.55)) { scale = 1 }
                withAnimation(.easeIn(duration: 0.4).delay(0.7)) { opacity = 0; scale = 0.6 }
            }
    }
}

private extension View {
    /// A big, room-rattling shake (both ways) each time `trigger` changes.
    func bigShake<T: Equatable>(on trigger: T) -> some View {
        modifier(BigShake(trigger: trigger))
    }
}

private struct BigShake<T: Equatable>: ViewModifier {
    let trigger: T
    @State private var offset = CGSize.zero

    func body(content: Content) -> some View {
        content
            .offset(offset)
            .onChange(of: trigger) {
                Task { @MainActor in
                    let steps: [(Double, Double)] = [(44, -30), (-40, 26), (34, 22), (-28, -18), (22, 14), (-16, -10), (10, 6), (-5, -3), (0, 0)]
                    for (x, y) in steps {
                        withAnimation(.easeInOut(duration: 0.045)) { offset = CGSize(width: x, height: y) }
                        try? await Task.sleep(for: .milliseconds(45))
                    }
                }
            }
    }
}

// MARK: - Party prompts (Face Off, Same Brain, Who's Most Likely)
// Kept in this file so adding them needed no project regeneration. They reuse MinigameScreen
// for the results screen and the pause menu.

/// Title, how to play, the crowd (After Dark), and the intro countdown.
private struct PromptIntro: View {
    let info: GameInfo
    let howTo: String
    let subtitle: String?
    let seconds: Int

    var body: some View {
        VStack(spacing: 40) {
            RuckusTitle(info.name, size: 130).popIn()
            Text(howTo)
                .font(.ruckus(40, weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(RuckusTheme.current.inkSecondary)
            if let subtitle {
                RuckusPill(subtitle, systemImage: "moon.stars.fill")
            }
            CountdownNumber(seconds: seconds)
        }
        .padding(.horizontal, 140)
    }
}

/// "Prompt 3 of 8" on the left, the timer ring on the right, and the timer bar under it.
private struct PromptHeader: View {
    let title: String
    let timeLeft: TimeInterval?
    let duration: TimeInterval

    var body: some View {
        VStack(spacing: 22) {
            HStack {
                Text(title)
                Spacer()
                if let timeLeft {
                    ThemedTimerRing(fraction: timeLeft / max(duration, 1), seconds: Int(timeLeft.rounded(.up)))
                }
            }
            .font(.ruckus(30, weight: .bold))
            .foregroundStyle(RuckusTheme.current.inkSecondary)
            .frame(height: 76)
            ThemedTimerBar(fraction: timeLeft.map { $0 / max(duration, 1) } ?? 0)
        }
    }
}

/// The prompt, big and glowing.
private struct PromptText: View {
    let text: String
    var size: CGFloat = 66

    var body: some View {
        Text(text)
            .font(.ruckus(size, weight: .black))
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.5)
            .shadow(color: RuckusTheme.current.accent.opacity(0.45), radius: 24)
            .frame(maxWidth: .infinity, minHeight: 160)
            .id(text)
            .transition(.asymmetric(insertion: .scale(scale: 0.7).combined(with: .opacity), removal: .opacity))
    }
}

/// Everyone in the room with a check once they've answered or voted, and their score.
private struct PromptPlayerStrip: View {
    let players: [Player]
    let done: Set<PlayerID>
    let scores: [PlayerID: Int]
    var gained: [PlayerID: Int] = [:]

    var body: some View {
        let compact = players.count > 8
        let avatar: CGFloat = compact ? 64 : 80
        HStack(spacing: compact ? 8 : 32) {
            ForEach(players) { player in
                let isDone = done.contains(player.id)
                VStack(spacing: 8) {
                    PlayerAvatar(player: player, size: avatar)
                        .overlay(alignment: .bottomTrailing) {
                            if isDone {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 34))
                                    .foregroundStyle(.white, RuckusTheme.current.success)
                                    .transition(.scale(scale: 0.2).combined(with: .opacity))
                            }
                        }
                        .scaleEffect(isDone ? 1.08 : 1)
                        .animation(.spring(response: 0.3, dampingFraction: 0.4), value: isDone)
                    Text(player.name).font(.ruckus(compact ? 22 : 26, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                    if let plus = gained[player.id], plus > 0 {
                        Text("+\(plus)")
                            .font(.ruckus(28, weight: .black).monospacedDigit())
                            .foregroundStyle(RuckusTheme.current.success)
                            .popIn()
                    } else {
                        Text("\(scores[player.id] ?? 0)")
                            .font(.ruckus(28, weight: .bold).monospacedDigit())
                            .foregroundStyle(RuckusTheme.current.inkSecondary)
                            .contentTransition(.numericText())
                    }
                }
                .frame(width: compact ? 120 : 150)
            }
        }
    }
}

struct FaceOffStage: View {
    let game: FaceOffGame

    var body: some View {
        let theme = RuckusTheme.current
        switch game.phase {
        case .notStarted, .intro:
            if game.round <= 1 {
                PromptIntro(
                    info: FaceOffGame.info,
                    howTo: "You and a rival get the same prompt. Write the funniest answer on your phone.\nThen everyone else votes for the one they like best.",
                    subtitle: game.settings.subtitle,
                    seconds: Int(game.timeLeft.rounded(.up))
                )
            } else {
                VStack(spacing: 30) {
                    RuckusPill("Round \(game.round) of \(game.settings.rounds)")
                    RuckusTitle(game.multiplier > 1 ? "Double points!" : "Next round!", size: 120)
                    CountdownNumber(seconds: Int(game.timeLeft.rounded(.up)))
                }
            }
        case .answering:
            VStack(spacing: 40) {
                PromptHeader(title: "Round \(game.round) of \(game.settings.rounds)\(game.multiplier > 1 ? " · Double points" : "")", timeLeft: game.timeLeft, duration: game.settings.answerTime)
                Spacer(minLength: 0)
                RuckusTitle("Check your phone!", size: 110)
                Text("Write the funniest answer to your prompt.\nNo names on the TV: nobody will know it's yours until the votes are in.")
                    .font(.ruckus(36, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(theme.inkSecondary)
                Spacer(minLength: 0)
                PromptPlayerStrip(players: game.players, done: game.doneAnswering, scores: game.scores)
            }
            .padding(.horizontal, 100)
            .padding(.vertical, 60)
        case .voting, .reveal, .finished:
            if let matchup = game.current {
                let isReveal = game.phase == .reveal
                VStack(spacing: 30) {
                    PromptHeader(
                        title: "Face Off \(game.currentIndex + 1) of \(game.matchups.count)\(game.multiplier > 1 ? " · Double points" : "")",
                        timeLeft: game.phase == .voting ? game.timeLeft : nil,
                        duration: game.settings.voteTime
                    )
                    PromptText(text: matchup.prompt.text, size: 60)
                    HStack(alignment: .top, spacing: 40) {
                        let answered = matchup.players.filter { matchup.answers[$0] != nil }
                        ForEach(Array(matchup.players.enumerated()), id: \.offset) { index, author in
                            let slot = answered.firstIndex(of: author) ?? index
                            FaceOffAnswerCard(
                                game: game,
                                matchup: matchup,
                                author: author,
                                letter: slot == 0 ? "A" : "B",
                                color: FaceOffGame.answerColors[slot % 2].color,
                                isReveal: isReveal
                            )
                            .popIn(delay: Double(index) * 0.12)
                        }
                    }
                    .frame(maxHeight: .infinity)
                    Group {
                        if isReveal, matchup.isSweep, let winner = matchup.winners.first, let player = game.players.first(where: { $0.id == winner }) {
                            Text("CLEAN SWEEP for \(player.name)!")
                                .font(.ruckus(54, weight: .black))
                                .foregroundStyle(theme.highlight)
                                .shadow(color: theme.highlight.opacity(0.6), radius: 20)
                                .popIn()
                        } else if game.phase == .voting {
                            Text("Vote on your phone!")
                                .font(.ruckus(40, weight: .bold))
                                .foregroundStyle(theme.inkSecondary)
                                .pulse(amount: 0.04, period: 1.2)
                        }
                    }
                    .frame(height: 70)
                    PromptPlayerStrip(
                        players: game.players,
                        done: game.phase == .voting ? Set(matchup.votes.keys) : [],
                        scores: game.scores,
                        gained: isReveal ? matchup.points : [:]
                    )
                }
                .padding(.horizontal, 100)
                .padding(.vertical, 50)
                .overlay {
                    ConfettiBurst(trigger: celebrations, count: 90, duration: 2.6).ignoresSafeArea()
                }
                .onChange(of: game.phase) { _, phase in
                    if phase == .reveal, game.current?.isSweep == true { celebrations += 1 }
                }
            }
        }
    }

    @State private var celebrations = 0
}

/// One answer in a Face Off: the letter and the text while voting; the author, votes and
/// points at the reveal.
private struct FaceOffAnswerCard: View {
    let game: FaceOffGame
    let matchup: FaceOffGame.Matchup
    let author: PlayerID
    let letter: String
    let color: Color
    let isReveal: Bool

    var body: some View {
        let theme = RuckusTheme.current
        let answer = matchup.answers[author]
        let isWinner = isReveal && matchup.winners.contains(author)
        let votes = matchup.voteCount(for: author)
        VStack(spacing: 22) {
            HStack(spacing: 18) {
                Text(letter)
                    .font(.ruckus(40, weight: .black))
                    .frame(width: 70, height: 70)
                    .background(.black.opacity(0.22), in: Circle())
                Spacer()
                if isReveal {
                    Text(votes == 1 ? "1 vote" : "\(votes) votes")
                        .font(.ruckus(36, weight: .black))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.25), in: Capsule())
                        .popIn()
                }
            }
            Text(answer ?? "No answer… 😴")
                .font(.ruckus(answer == nil ? 40 : 52, weight: .heavy))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.5)
                .opacity(answer == nil ? 0.6 : 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if isReveal, let player = game.players.first(where: { $0.id == author }) {
                HStack(spacing: 16) {
                    PlayerAvatar(player: player, size: 60, glowing: isWinner)
                    Text(player.name).font(.ruckus(38, weight: .black)).lineLimit(1)
                    Spacer()
                    if let points = matchup.points[author], points > 0 {
                        Text("+\(points)")
                            .font(.ruckus(40, weight: .black).monospacedDigit())
                            .foregroundStyle(theme.highlight)
                    }
                }
                .popIn(delay: 0.2)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, minHeight: 300, maxHeight: 420)
        .ruckusTile(color, cornerRadius: 34, highlighted: isWinner)
        .scaleEffect(isReveal ? (isWinner ? 1.04 : 0.95) : 1)
        .opacity(isReveal && !isWinner && !matchup.winners.isEmpty ? 0.6 : 1)
        .animation(.spring(response: 0.4, dampingFraction: 0.55), value: isReveal)
    }
}

struct SameBrainStage: View {
    let game: SameBrainGame

    var body: some View {
        let theme = RuckusTheme.current
        switch game.phase {
        case .notStarted, .intro:
            PromptIntro(
                info: SameBrainGame.info,
                howTo: "Everyone gets the same prompt. Type what you think MOST people will say.\nScore for everyone who matches you. Don't be clever, be normal!",
                subtitle: game.settings.subtitle,
                seconds: Int(game.timeLeft.rounded(.up))
            )
        case .answering, .reveal, .finished:
            let isReveal = game.phase != .answering
            VStack(spacing: 30) {
                PromptHeader(
                    title: "Prompt \(game.promptIndex + 1) of \(game.prompts.count)",
                    timeLeft: game.phase == .answering ? game.timeLeft : nil,
                    duration: game.settings.answerTime
                )
                PromptText(text: game.currentPrompt?.text ?? "", size: isReveal ? 54 : 72)
                if isReveal {
                    SameBrainGroups(game: game)
                        .frame(maxHeight: .infinity)
                } else {
                    Spacer(minLength: 0)
                    Text("Answer on your phone!")
                        .font(.ruckus(40, weight: .bold))
                        .foregroundStyle(theme.inkSecondary)
                        .pulse(amount: 0.04, period: 1.2)
                    Spacer(minLength: 0)
                }
                PromptPlayerStrip(
                    players: game.players,
                    done: isReveal ? [] : Set(game.answers.keys),
                    scores: game.scores,
                    gained: isReveal ? game.roundPoints : [:]
                )
            }
            .padding(.horizontal, 100)
            .padding(.vertical, 50)
        }
    }
}

/// The reveal: each answer with the players who gave it, biggest group first.
private struct SameBrainGroups: View {
    let game: SameBrainGame

    var body: some View {
        let theme = RuckusTheme.current
        let groups = game.groups
        let columns = Array(repeating: GridItem(.flexible(), spacing: 26), count: groups.count > 6 ? 4 : 3)
        if groups.isEmpty {
            Text("Nobody answered!")
                .font(.ruckus(50, weight: .black))
                .foregroundStyle(theme.inkSecondary)
        } else {
            let biggest = groups.first?.members.count ?? 0
            LazyVGrid(columns: columns, spacing: 22) {
                ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                    let matched = group.members.count > 1
                    let top = matched && group.members.count == biggest
                    VStack(spacing: 14) {
                        HStack {
                            Text(group.label)
                                .font(.ruckus(groups.count > 6 ? 32 : 40, weight: .black))
                                .lineLimit(2)
                                .minimumScaleFactor(0.6)
                            Spacer(minLength: 8)
                            if matched {
                                Text("×\(group.members.count)")
                                    .font(.ruckus(34, weight: .black))
                                    .foregroundStyle(theme.highlight)
                            }
                        }
                        HStack(spacing: -10) {
                            ForEach(group.members, id: \.self) { id in
                                if let player = game.players.first(where: { $0.id == id }) {
                                    PlayerAvatar(player: player, size: groups.count > 6 ? 44 : 54)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    .padding(22)
                    .ruckusCard(cornerRadius: 26, highlighted: top)
                    .opacity(matched ? 1 : 0.6)
                    .scaleEffect(top ? 1.04 : 1)
                    .popIn(delay: Double(index) * 0.08)
                }
            }
        }
    }
}

struct MostLikelyStage: View {
    let game: MostLikelyGame

    var body: some View {
        let theme = RuckusTheme.current
        switch game.phase {
        case .notStarted, .intro:
            PromptIntro(
                info: MostLikelyGame.info,
                howTo: "Secretly vote for the player who fits each prompt best (yourself included).\nNobody scores for being picked: you score when you vote with the room.",
                subtitle: game.settings.subtitle,
                seconds: Int(game.timeLeft.rounded(.up))
            )
        case .voting, .reveal, .finished:
            let isReveal = game.phase != .voting
            VStack(spacing: 30) {
                PromptHeader(
                    title: "Prompt \(game.promptIndex + 1) of \(game.prompts.count)",
                    timeLeft: game.phase == .voting ? game.timeLeft : nil,
                    duration: game.settings.voteTime
                )
                PromptText(text: game.currentPrompt?.text ?? "", size: 64)
                MostLikelyTally(game: game, isReveal: isReveal)
                    .frame(maxHeight: .infinity)
                Group {
                    if isReveal {
                        let names = game.players.filter { game.picked.contains($0.id) }.map(\.name)
                        Text(names.isEmpty ? "Nobody voted!" : "The room says: \(MostLikelyGame.list(names))!")
                            .font(.ruckus(54, weight: .black))
                            .foregroundStyle(theme.highlight)
                            .shadow(color: theme.highlight.opacity(0.5), radius: 20)
                            .popIn()
                    } else {
                        Text("Vote on your phone. It's secret!")
                            .font(.ruckus(40, weight: .bold))
                            .foregroundStyle(theme.inkSecondary)
                            .pulse(amount: 0.04, period: 1.2)
                    }
                }
                .frame(height: 70)
            }
            .padding(.horizontal, 100)
            .padding(.vertical, 50)
            .overlay {
                ConfettiBurst(trigger: celebrations, count: 70, duration: 2.4).ignoresSafeArea()
            }
            .onChange(of: game.phase) { _, phase in
                if phase == .reveal, !game.picked.isEmpty { celebrations += 1 }
            }
        }
    }

    @State private var celebrations = 0
}

/// Everyone who can be picked. While voting: just the players. At the reveal: a bar each with
/// their votes, the pick(s) crowned, and +points under the voters who agreed with the room.
private struct MostLikelyTally: View {
    let game: MostLikelyGame
    let isReveal: Bool

    var body: some View {
        let theme = RuckusTheme.current
        let candidates = game.candidates.compactMap { id in game.players.first { $0.id == id } }
        let compact = candidates.count > 8
        let best = max(1, candidates.map { game.voteCount(for: $0.id) }.max() ?? 1)
        HStack(alignment: .bottom, spacing: compact ? 10 : 28) {
            ForEach(candidates) { player in
                let votes = game.voteCount(for: player.id)
                let isPicked = isReveal && game.picked.contains(player.id)
                VStack(spacing: 10) {
                    if isReveal {
                        Text("\(votes)")
                            .font(.ruckus(compact ? 30 : 40, weight: .black).monospacedDigit())
                            .foregroundStyle(isPicked ? theme.highlight : theme.inkSecondary)
                        RoundedRectangle(cornerRadius: 16)
                            .fill(player.color.color.gradient)
                            .frame(width: compact ? 60 : 90, height: max(12, 260 * Double(votes) / Double(best)))
                            .shadow(color: player.color.color.opacity(0.6), radius: 12)
                            .animation(.spring(response: 0.5, dampingFraction: 0.6), value: votes)
                    }
                    PlayerAvatar(player: player, size: compact ? 64 : (isReveal ? 80 : 120), glowing: isPicked)
                        .overlay(alignment: .bottomTrailing) {
                            // A check once they've voted (not who for: that's secret).
                            if !isReveal, game.votes[player.id] != nil {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 34))
                                    .foregroundStyle(.white, theme.success)
                                    .transition(.scale(scale: 0.2).combined(with: .opacity))
                            }
                        }
                        .overlay(alignment: .top) {
                            if isPicked {
                                Text("👑").font(.system(size: compact ? 34 : 46)).offset(y: compact ? -30 : -42).popIn()
                            }
                        }
                    Text(player.name).font(.ruckus(compact ? 22 : 28, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                    if isReveal, let plus = game.roundPoints[player.id] {
                        Text("+\(plus)")
                            .font(.ruckus(26, weight: .black))
                            .foregroundStyle(theme.success)
                            .popIn()
                    } else {
                        Text(isReveal ? " " : "\(game.scores[player.id] ?? 0)")
                            .font(.ruckus(26, weight: .bold).monospacedDigit())
                            .foregroundStyle(theme.inkSecondary)
                    }
                }
                .frame(width: compact ? 110 : 150)
            }
        }
    }
}

// MARK: - Wave 3 (Bluff Stuff, Scribble Chain, Odd One Out)

struct BluffStage: View {
    let game: BluffGame

    var body: some View {
        let theme = RuckusTheme.current
        switch game.phase {
        case .notStarted, .intro:
            PromptIntro(
                info: BluffGame.info,
                howTo: "Every question is weird but TRUE. Write a fake answer that sounds real.\nThen find the truth among the fakes. Score for the truth, and for everyone you fool!",
                subtitle: game.settings.subtitle,
                seconds: Int(game.timeLeft.rounded(.up))
            )
        case .writing, .picking, .reveal, .finished:
            let isReveal = game.phase == .reveal || game.phase == .finished
            VStack(spacing: 28) {
                PromptHeader(
                    title: "Question \(game.questionIndex + 1) of \(game.questions.count)",
                    timeLeft: game.phase == .writing || game.phase == .picking ? game.timeLeft : nil,
                    duration: game.phase == .writing ? game.settings.writeTime : game.settings.pickTime
                )
                PromptText(text: game.current?.prompt ?? "", size: game.phase == .writing ? 64 : 50)
                if game.phase == .writing {
                    Spacer(minLength: 0)
                    Text("Write a fake answer on your phone!")
                        .font(.ruckus(40, weight: .bold))
                        .foregroundStyle(theme.inkSecondary)
                        .pulse(amount: 0.04, period: 1.2)
                    Spacer(minLength: 0)
                    PromptPlayerStrip(players: game.players, done: Set(game.fakes.keys), scores: game.scores)
                } else {
                    BluffChoices(game: game, isReveal: isReveal)
                        .frame(maxHeight: .infinity)
                    if game.phase == .picking {
                        PromptPlayerStrip(players: game.players, done: Set(game.picks.keys), scores: game.scores)
                    } else {
                        PromptPlayerStrip(players: game.players, done: [], scores: game.scores, gained: game.roundPoints)
                    }
                }
            }
            .padding(.horizontal, 100)
            .padding(.vertical, 50)
        }
    }
}

/// The ballot: every answer in its color. At the reveal the truth lights up, fakes show who
/// wrote them, and everyone's avatar sits on the answer they picked.
private struct BluffChoices: View {
    let game: BluffGame
    let isReveal: Bool

    var body: some View {
        let theme = RuckusTheme.current
        let choices = game.choices
        let columns = Array(repeating: GridItem(.flexible(), spacing: 24), count: choices.count > 6 ? 3 : 2)
        LazyVGrid(columns: columns, spacing: 18) {
            ForEach(choices) { choice in
                let pickers = game.pickers(of: choice).compactMap { id in game.players.first { $0.id == id } }
                let authors = choice.authors.compactMap { id in game.players.first { $0.id == id } }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        if isReveal, choice.isTruth {
                            Image(systemName: "checkmark.seal.fill").font(.system(size: 40))
                        }
                        Text(choice.text)
                            .font(.ruckus(choices.count > 6 ? 32 : 40, weight: .heavy))
                            .lineLimit(2)
                            .minimumScaleFactor(0.6)
                        Spacer(minLength: 0)
                    }
                    if isReveal {
                        HStack(spacing: 10) {
                            Text(choice.isTruth ? "TRUE!" : "Fake by \(authors.map(\.name).joined(separator: " & "))")
                                .font(.ruckus(24, weight: .black))
                                .foregroundStyle(choice.isTruth ? theme.highlight : .white.opacity(0.85))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            Spacer(minLength: 0)
                            HStack(spacing: -8) {
                                ForEach(pickers) { PlayerAvatar(player: $0, size: 40) }
                            }
                        }
                        .popIn(delay: 0.15)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(minHeight: 96)
                .ruckusTile(BluffGame.choiceColor(choice.id).color, cornerRadius: 26, highlighted: isReveal && choice.isTruth)
                .opacity(isReveal && !choice.isTruth && pickers.isEmpty ? 0.45 : 1)
                .scaleEffect(isReveal && choice.isTruth ? 1.04 : 1)
                .animation(.spring(response: 0.4, dampingFraction: 0.6), value: isReveal)
            }
        }
    }
}

struct ScribbleChainStage: View {
    let game: ScribbleChainGame

    var body: some View {
        let theme = RuckusTheme.current
        switch game.phase {
        case .notStarted, .intro:
            PromptIntro(
                info: ScribbleChainGame.info,
                howTo: "Draw your secret word. Then guess a friend's drawing, then draw a friend's guess…\nAt the end, watch every chain drift into nonsense!",
                subtitle: game.settings.subtitle,
                seconds: Int(game.timeLeft.rounded(.up))
            )
        case .drawing:
            VStack(spacing: 40) {
                PromptHeader(title: "Step \(game.step + 1) of \(game.stepCount) · Draw!", timeLeft: game.timeLeft, duration: game.settings.drawTime)
                Spacer(minLength: 0)
                RuckusTitle(game.step == 0 ? "Draw your secret word!" : "Draw what you're given!", size: 100)
                Text("No letters or numbers. Tap Done when you're finished.")
                    .font(.ruckus(36, weight: .semibold))
                    .foregroundStyle(theme.inkSecondary)
                Spacer(minLength: 0)
                PromptPlayerStrip(players: game.players, done: game.done, scores: game.scores)
            }
            .padding(.horizontal, 100)
            .padding(.vertical, 60)
        case .guessing:
            VStack(spacing: 24) {
                PromptHeader(title: "Step \(game.step + 1) of \(game.stepCount) · Find your name and guess!", timeLeft: game.timeLeft, duration: game.settings.guessTime)
                ScribbleGuessGrid(game: game)
                    .frame(maxHeight: .infinity)
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 50)
        case .reveal, .finished:
            ScribblePlayback(game: game)
                .padding(.horizontal, 80)
                .padding(.vertical, 50)
        }
    }
}

/// White drawing card with the strokes on it.
private struct DrawingCard: View {
    let strokes: [Stroke]
    var cornerRadius: CGFloat = 22

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius).fill(.white)
            Canvas { context, size in
                StrokeRenderer.draw(strokes, in: context, size: size)
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            if strokes.isEmpty {
                Text("🤷").font(.system(size: 60))
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Every drawing being guessed, each with its guesser's name underneath.
private struct ScribbleGuessGrid: View {
    let game: ScribbleChainGame

    var body: some View {
        let count = game.chains.count
        let perRow = count <= 4 ? count : (count <= 8 ? 4 : 6)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 22), count: max(perRow, 1))
        LazyVGrid(columns: columns, spacing: 16) {
            ForEach(game.chains) { chain in
                let guesser = game.handler(of: chain.id, at: game.step).flatMap { id in game.players.first { $0.id == id } }
                VStack(spacing: 8) {
                    DrawingCard(strokes: game.drawingToGuess(in: chain.id))
                    if let guesser {
                        HStack(spacing: 10) {
                            PlayerAvatar(player: guesser, size: 40)
                            Text(guesser.name).font(.ruckus(count > 8 ? 24 : 30, weight: .black)).lineLimit(1).minimumScaleFactor(0.6)
                            if game.done.contains(guesser.id) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, RuckusTheme.current.success)
                            }
                        }
                    }
                }
                .padding(10)
                .ruckusTile((guesser?.color ?? .blue).color, cornerRadius: 24)
            }
        }
    }
}

/// Plays a chain back: the word, then each drawing and guess in turn.
private struct ScribblePlayback: View {
    let game: ScribbleChainGame

    static func endsOnGuess(_ chain: ScribbleChainGame.Chain) -> Bool {
        if case .guess? = chain.entries.last { return true }
        return false
    }

    var body: some View {
        let theme = RuckusTheme.current
        if game.chains.indices.contains(game.revealChain) {
            let chain = game.chains[game.revealChain]
            let owner = game.players.first { $0.id == chain.owner }
            let shown = Array(chain.entries.prefix(game.revealShown).enumerated())
            VStack(spacing: 26) {
                HStack {
                    if let owner { PlayerAvatar(player: owner, size: 70) }
                    Text("\(owner?.name ?? "")'s chain")
                        .font(.ruckus(54, weight: .black))
                    Spacer()
                    Text("Chain \(game.revealChain + 1) of \(game.chains.count)")
                        .font(.ruckus(30, weight: .bold))
                        .foregroundStyle(theme.inkSecondary)
                }
                HStack(alignment: .center, spacing: 18) {
                    VStack(spacing: 8) {
                        Text("The word").font(.ruckus(24, weight: .bold)).foregroundStyle(theme.inkSecondary)
                        Text(chain.word.word.uppercased())
                            .font(.ruckus(44, weight: .black))
                            .foregroundStyle(theme.highlight)
                            .minimumScaleFactor(0.5)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                    .frame(width: 200)
                    ForEach(shown, id: \.offset) { _, entry in
                        Image(systemName: "arrow.right").font(.system(size: 30, weight: .black)).foregroundStyle(theme.inkSecondary)
                        ScribbleEntryView(entry: entry, players: game.players, size: chain.entries.count > 4 ? 190 : 240)
                            .popIn()
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                if game.revealShown == chain.entries.count, Self.endsOnGuess(chain) {
                    Text(game.finalGuessMatches(chain) ? "It survived the whole chain!" : "From \(chain.word.word.uppercased()) to \(chain.textToDraw.uppercased())!")
                        .font(.ruckus(50, weight: .black))
                        .foregroundStyle(theme.highlight)
                        .shadow(color: theme.highlight.opacity(0.5), radius: 20)
                        .popIn()
                }
            }
        }
    }
}

private struct ScribbleEntryView: View {
    let entry: ScribbleChainGame.Entry
    let players: [Player]
    /// Width of a drawing (guesses are a bit narrower).
    var size: CGFloat = 230

    var body: some View {
        let theme = RuckusTheme.current
        switch entry {
        case .drawing(let by, let strokes):
            VStack(spacing: 6) {
                DrawingCard(strokes: strokes, cornerRadius: 16)
                    .frame(width: size, height: size)
                Text(players.first { $0.id == by }?.name ?? "").font(.ruckus(22, weight: .heavy)).lineLimit(1)
            }
        case .guess(let by, let text, let isMatch):
            VStack(spacing: 6) {
                Text(text.map { "“\($0)”" } ?? "🤷")
                    .font(.ruckus(34, weight: .black))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                    .lineLimit(3)
                    .frame(width: size - 40, height: size * 0.6)
                    .padding(10)
                    .ruckusCard(cornerRadius: 18, highlighted: isMatch)
                HStack(spacing: 6) {
                    Text(players.first { $0.id == by }?.name ?? "").font(.ruckus(22, weight: .heavy)).lineLimit(1)
                    if isMatch { Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, theme.success) }
                }
            }
        }
    }
}

struct OddOneOutStage: View {
    let game: OddOneOutGame

    var body: some View {
        let theme = RuckusTheme.current
        switch game.phase {
        case .notStarted, .intro:
            PromptIntro(
                info: OddOneOutGame.info,
                howTo: "Keep your phone hidden! Everyone gets the same secret place, except the Odd One Out.\nTake turns asking each other questions out loud. Then vote: who doesn't know where we are?",
                subtitle: game.settings.subtitle,
                seconds: Int(game.timeLeft.rounded(.up))
            )
        case .questions:
            VStack(spacing: 26) {
                PromptHeader(title: "Round \(game.round) of \(game.settings.rounds) · Ask questions!", timeLeft: game.timeLeft, duration: game.settings.questionTime)
                if let asker = game.players.first(where: { $0.id == game.firstAsker }) {
                    HStack(spacing: 18) {
                        PlayerAvatar(player: asker, size: 70, glowing: true)
                        Text("\(asker.name) asks first. Ask anyone a question about the place!")
                            .font(.ruckus(40, weight: .black))
                    }
                    .popIn()
                }
                Text("Could it be…")
                    .font(.ruckus(28, weight: .bold))
                    .foregroundStyle(theme.inkSecondary)
                OddPlaceGrid(places: game.candidates, highlight: nil)
                    .frame(maxHeight: .infinity)
                Text("Tap \"Ready to vote\" on your phone when you've heard enough.")
                    .font(.ruckus(28, weight: .semibold))
                    .foregroundStyle(theme.inkSecondary)
                PromptPlayerStrip(players: game.inRound, done: game.ready, scores: game.scores)
            }
            .padding(.horizontal, 90)
            .padding(.vertical, 50)
        case .voting:
            VStack(spacing: 30) {
                PromptHeader(title: "Round \(game.round) of \(game.settings.rounds) · Vote!", timeLeft: game.timeLeft, duration: game.settings.voteTime)
                Spacer(minLength: 0)
                RuckusTitle("Who's the Odd One Out?", size: 100)
                Text("Vote on your phone.")
                    .font(.ruckus(40, weight: .bold))
                    .foregroundStyle(theme.inkSecondary)
                    .pulse(amount: 0.04, period: 1.2)
                Spacer(minLength: 0)
                PromptPlayerStrip(players: game.inRound, done: Set(game.votes.keys), scores: game.scores)
            }
            .padding(.horizontal, 100)
            .padding(.vertical, 60)
        case .lastGuess, .reveal, .finished:
            OddReveal(game: game)
                .padding(.horizontal, 90)
                .padding(.vertical, 50)
        }
    }
}

private struct OddPlaceGrid: View {
    let places: [String]
    let highlight: String?

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 18), count: 4)
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(places, id: \.self) { place in
                Text(place)
                    .font(.ruckus(28, weight: .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .padding(.horizontal, 12)
                    .ruckusCard(cornerRadius: 18, highlighted: place == highlight)
                    .opacity(highlight == nil || place == highlight ? 1 : 0.4)
                    .scaleEffect(place == highlight ? 1.08 : 1)
            }
        }
    }
}

/// The vote tally, then the odd one out's last guess and the result.
private struct OddReveal: View {
    let game: OddOneOutGame

    var body: some View {
        let theme = RuckusTheme.current
        let odd = game.players.first { $0.id == game.oddOne }
        VStack(spacing: 26) {
            HStack(alignment: .bottom, spacing: game.inRound.count > 8 ? 10 : 26) {
                ForEach(game.inRound) { player in
                    let votes = game.voteCount(for: player.id)
                    VStack(spacing: 8) {
                        Text("\(votes)").font(.ruckus(34, weight: .black).monospacedDigit())
                            .foregroundStyle(player.id == game.accused ? theme.highlight : theme.inkSecondary)
                        PlayerAvatar(player: player, size: game.inRound.count > 8 ? 60 : 80, glowing: player.id == game.oddOne)
                            .overlay(alignment: .top) {
                                if player.id == game.oddOne {
                                    Text("🕵️").font(.system(size: 40)).offset(y: -38).popIn()
                                }
                            }
                        Text(player.name).font(.ruckus(24, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.6)
                        if let plus = game.roundPoints[player.id] {
                            Text("+\(plus)").font(.ruckus(24, weight: .black)).foregroundStyle(theme.success).popIn()
                        }
                    }
                    .frame(width: game.inRound.count > 8 ? 110 : 140)
                }
            }
            Text(headline(odd: odd?.name ?? "?"))
                .font(.ruckus(52, weight: .black))
                .multilineTextAlignment(.center)
                .foregroundStyle(theme.highlight)
                .shadow(color: theme.highlight.opacity(0.5), radius: 20)
                .popIn()
                .id(headline(odd: odd?.name ?? "?"))
            if game.phase == .lastGuess {
                HStack {
                    Text("Last chance to name the place…").font(.ruckus(34, weight: .bold)).foregroundStyle(theme.inkSecondary)
                    ThemedTimerRing(fraction: game.timeLeft / game.settings.guessTime, seconds: Int(game.timeLeft.rounded(.up)))
                }
            }
            OddPlaceGrid(places: game.candidates, highlight: game.phase == .lastGuess ? nil : game.place)
                .frame(maxHeight: .infinity)
        }
    }

    private func headline(odd: String) -> String {
        switch game.outcome {
        case nil: return "Busted! \(odd) was the Odd One Out!"
        case .caught?: return "Caught! \(odd) didn't know it was \(game.place)."
        case .caughtButGuessed?: return "Caught… but \(odd) named the place! It's \(game.place)."
        case .guessedEarly?: return "\(odd) worked it out early: \(game.place)!"
        case .guessedWrong?: return "\(odd) guessed \(game.guess ?? "wrong") and blew their cover! It was \(game.place)."
        case .escaped?: return "\(odd) got away with it! The place was \(game.place)."
        }
    }
}
