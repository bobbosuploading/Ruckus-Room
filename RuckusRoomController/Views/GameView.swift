import RuckusCore
import SwiftUI
import UIKit

/// Everything after joining: connection status, ping, and the host-driven layout.
struct GameView: View {
    let session: ControllerSession
    let onLeave: () -> Void
    /// Same setting as the join sheet's "Who's playing?"; changing it here tells the TV at once.
    @AppStorage("ageBand") private var ageBand: AgeBand = .grownUp

    var body: some View {
        VStack(spacing: 12) {
            statusBar
                .padding(.horizontal)
            // Long layouts (the leader's game picker grows with every new game) scroll here
            // instead of pushing the status bar up under the clock and the Leave button.
            // Short ones stay centered and don't move.
            GeometryReader { proxy in
                if isDrawing {
                    // Drags on the pad must draw, not scroll; the pad sizes itself to fit.
                    content
                        .shake(on: misses)
                        .padding(.horizontal)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                } else {
                    ScrollView {
                        content
                            .shake(on: misses)
                            .padding(.horizontal)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
        }
        .padding(.top, 8)
        .foregroundStyle(RuckusTheme.current.ink)
        .overlay {
            ConfettiBurst(trigger: celebrations, count: 70, duration: 2.6).ignoresSafeArea()
        }
        .overlay {
            ExplosionOverlay(trigger: explosions)
        }
        .phoneQuake(on: explosions)
        .navigationTitle(session.roomName ?? "Ruckus Room")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Leave", role: .destructive, action: onLeave)
            }
            // Anyone can pause a running game (the TV says who, and only they or the remote
            // can resume). The TV turns this on with `canPause`.
            ToolbarItem(placement: .primaryAction) {
                if session.status == .joined, session.layout?.canPause == true {
                    Button {
                        Haptics.play(.light)
                        session.sendInput(.button(id: ControllerLayout.pauseButtonID))
                    } label: {
                        Label("Pause", systemImage: "pause.circle.fill")
                    }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                if session.isLeader, !everyoneElse.isEmpty {
                    Menu {
                        if !otherPlayers.isEmpty {
                            Section("Make someone else the leader") {
                                ForEach(otherPlayers) { player in
                                    Button(player.name) { session.makeLeader(player.id) }
                                }
                            }
                        }
                        // E.g. someone who joined in the browser, then again in the app.
                        Section("Remove a player") {
                            ForEach(everyoneElse) { player in
                                Button(role: .destructive) {
                                    removing = player
                                } label: {
                                    Text(player.isConnected ? player.name : "\(player.name) (not connected)")
                                }
                            }
                        }
                    } label: {
                        Label("Leader", systemImage: "crown")
                    }
                }
            }
            // In the "…" menu: the age band can change mid-game (e.g. passing the phone to a kid).
            ToolbarItem(placement: .secondaryAction) {
                Picker(selection: $ageBand) {
                    ForEach(AgeBand.allCases, id: \.self) { band in
                        Text(band.pickerName).tag(band)
                    }
                } label: {
                    Label("Who's playing?", systemImage: "figure.child")
                }
            }
        }
        .onChange(of: ageBand) { _, band in session.setAgeBand(band) }
        .confirmationDialog(
            "Remove \(removing?.name ?? "this player")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { player in
            Button("Remove \(player.name)", role: .destructive) { session.removePlayer(player.id) }
        } message: { _ in
            Text("They can join again by scanning the code on the TV.")
        }
        // Keep the screen awake while in a game.
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            // Celebrate right answers and shake on wrong ones, on top of the haptic.
            session.onHaptic = { style in
                Haptics.play(style)
                switch style {
                case .success: celebrations += 1
                case .fail: misses += 1
                default: break
                }
            }
            // The big moments: long buzzes, plus a full-screen blast when the potato blows up.
            session.onHapticPattern = { pattern in
                Haptics.play(pattern)
                switch pattern {
                case .explosion: explosions += 1
                case .victory: celebrations += 1
                case .knockedOut: misses += 1
                case .incoming: break
                }
            }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    /// New layouts pop in. Text and drawing pads keep their view (and the keyboard or the
    /// drawing) across updates, so they're keyed by kind instead of id.
    private static func transitionKey(_ layout: ControllerLayout) -> String {
        switch layout.content {
        case .textInput, .drawCanvas: layout.content.kind.rawValue
        default: layout.id
        }
    }

    private var isDrawing: Bool {
        if session.status == .joined, case .drawCanvas = session.layout?.content { return true }
        return false
    }

    @State private var celebrations = 0
    @State private var misses = 0
    @State private var explosions = 0

    /// The player the leader is about to remove, while the confirmation is up.
    @State private var removing: Player?

    /// Everyone but me, connected or not (a stale duplicate shows as not connected).
    private var everyoneElse: [Player] {
        (session.lobby?.players ?? []).filter { $0.id != session.playerID }
    }

    private var otherPlayers: [Player] {
        (session.lobby?.players ?? []).filter { $0.id != session.playerID && $0.isConnected }
    }

    private var statusBar: some View {
        let theme = RuckusTheme.current
        return HStack(spacing: 10) {
            PlayerAvatar(player: Player(id: session.playerID ?? PlayerID(""), name: session.name, color: session.assignedColor), size: 34)
            Text(session.name).font(.ruckus(19, weight: .heavy))
            if session.isLeader {
                Image(systemName: "crown.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(theme.highlight)
                    .shadow(color: theme.highlight.opacity(0.6), radius: 6)
            }
            Spacer()
            if let me = session.lobby?.players.first(where: { $0.id == session.playerID }), me.score != 0 {
                RuckusPill("\(me.score) pts", fontSize: 16)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.spring, value: me.score)
            }
            if let rtt = session.latestRTT {
                Text("\(Int((rtt * 1000).rounded())) ms")
                    .monospacedDigit()
                    .font(.ruckus(13, weight: .semibold))
                    .foregroundStyle(rtt > HostSession.slowRTT ? theme.danger : theme.inkSecondary)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch session.status {
        case .idle, .connecting:
            ProgressView("Connecting…").font(.ruckus(18, weight: .bold))
        case .reconnecting(let attempt):
            ProgressView("Reconnecting (try \(attempt))…").font(.ruckus(18, weight: .bold))
        case .joined:
            if let layout = session.layout {
                VStack(spacing: 20) {
                    ControllerLayoutView(layout: layout) { session.sendInput($0) }
                        .id(Self.transitionKey(layout))
                        .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity), removal: .opacity))
                    if layout.showsScoreboard == true, let players = session.lobby?.players {
                        Scoreboard(players: players, me: session.playerID)
                    }
                }
            } else {
                ProgressView()
            }
        case .disconnected(let reason):
            ContentUnavailableView {
                Label("Disconnected", systemImage: "wifi.slash")
            } description: {
                Text(reason ?? "Lost the connection to the TV.")
            } actions: {
                Button("Try again") { session.retry() }
            }
        case .kicked(let message):
            ContentUnavailableView("Removed from game", systemImage: "person.fill.xmark", description: Text(message))
        case .updateRequired:
            ContentUnavailableView("Update required", systemImage: "arrow.down.app", description: Text("Update Ruckus Room to join this TV."))
        }
    }
}

/// The potato blew up in your hands: the screen flashes white-hot to orange, a huge 💥 bursts
/// out and fades. Sits over everything and never blocks a tap.
private struct ExplosionOverlay: View {
    let trigger: Int
    @State private var flash = 0.0
    @State private var boomScale = 0.2
    @State private var boomOpacity = 0.0

    var body: some View {
        ZStack {
            RadialGradient(
                colors: [.white, Color(red: 1, green: 0.75, blue: 0.2), Color(red: 1, green: 0.25, blue: 0.1)],
                center: .center, startRadius: 0, endRadius: 600
            )
            .opacity(flash)
            Text("💥")
                .font(.system(size: 220))
                .scaleEffect(boomScale)
                .opacity(boomOpacity)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onChange(of: trigger) {
            flash = 1
            boomScale = 0.2
            boomOpacity = 1
            withAnimation(.easeOut(duration: 1.2)) { flash = 0 }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.45)) { boomScale = 1.3 }
            withAnimation(.easeIn(duration: 0.5).delay(1.1)) { boomOpacity = 0 }
        }
    }
}

private extension View {
    /// A long, violent shake of the whole screen (about as long as the explosion buzz).
    func phoneQuake(on trigger: Int) -> some View {
        modifier(PhoneQuake(trigger: trigger))
    }
}

private struct PhoneQuake: ViewModifier {
    let trigger: Int
    @State private var offset = CGSize.zero

    func body(content: Content) -> some View {
        content
            .offset(offset)
            .onChange(of: trigger) {
                Task { @MainActor in
                    // Starts wild and calms down over ~1.5 s.
                    for step in 0..<30 {
                        let strength = 22 * (1 - Double(step) / 30)
                        let x = (step.isMultiple(of: 2) ? 1 : -1) * strength
                        let y = Double.random(in: -strength...strength) * 0.6
                        withAnimation(.easeInOut(duration: 0.05)) { offset = CGSize(width: x, height: y) }
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                    withAnimation(.easeOut(duration: 0.1)) { offset = .zero }
                }
            }
    }
}

/// Everyone's place and score in the last match and overall, best overall first.
private struct Scoreboard: View {
    let players: [Player]
    let me: PlayerID?

    var body: some View {
        let finished = players.filter { $0.totalScore != nil }
        let last = Dictionary(uniqueKeysWithValues: Standing.rank(finished, scores: scores(\.lastGameScore, finished)).map { ($0.id, $0) })
        let overall = Standing.rank(finished, scores: scores(\.totalScore, finished))
        VStack(spacing: 8) {
            HStack {
                Text("Scores").font(.ruckus(18, weight: .black)).foregroundStyle(RuckusTheme.current.cardInk)
                Spacer()
                Text("Last match").frame(width: 100, alignment: .trailing)
                Text("Overall").frame(width: 100, alignment: .trailing)
            }
            .font(.ruckus(12, weight: .bold))
            .foregroundStyle(RuckusTheme.current.cardInkSecondary)
            if overall.isEmpty {
                Text("Scores show up after the first game.")
                    .font(.ruckus(15, weight: .medium))
                    .foregroundStyle(RuckusTheme.current.cardInkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(overall) { standing in
                let player = standing.player
                HStack {
                    PlayerAvatar(player: player, size: 22)
                    Text(player.name)
                        .fontWeight(player.id == me ? .black : .semibold)
                        .lineLimit(1)
                    if player.isVIP {
                        Image(systemName: "crown.fill").font(.caption2).foregroundStyle(RuckusTheme.current.highlight)
                    }
                    Spacer()
                    Text(label(last[player.id])).frame(width: 100, alignment: .trailing)
                    Text(label(standing)).frame(width: 100, alignment: .trailing)
                }
                .font(.ruckus(15, weight: .semibold).monospacedDigit())
                .foregroundStyle(RuckusTheme.current.cardInk)
            }
        }
        .padding()
        .ruckusCard(cornerRadius: 20)
    }

    private func scores(_ key: KeyPath<Player, Int?>, _ players: [Player]) -> [PlayerID: Int] {
        Dictionary(uniqueKeysWithValues: players.map { ($0.id, $0[keyPath: key] ?? 0) })
    }

    private func label(_ standing: Standing?) -> String {
        guard let standing else { return "–" }
        return "\(Standing.ordinal(standing.place)) · \(standing.score)"
    }
}
