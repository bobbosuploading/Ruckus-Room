import CoreImage
import CoreImage.CIFilterBuiltins
import RuckusCore
import SwiftUI

/// Who's here, a buzzer warm-up, and the game picker (Siri Remote).
struct LobbyView: View {
    let director: RoomDirector
    private var session: HostSession { director.session }

    var body: some View {
        // The whole lobby scrolls: with 7+ games (and more coming) the picker, the Music and
        // Debug buttons don't fit on one screen. The focus engine scrolls to whatever the
        // remote moves to, so every card and button stays reachable. Short content stays centered.
        GeometryReader { proxy in
            ScrollViewReader { scroller in
                ScrollView(.vertical) {
                    lobby
                        .padding(.vertical, 20)
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                        .id(Self.topID)
                }
                // Focused cards grow; don't cut them off at the edges.
                .scrollClipDisabled()
                // Nothing above the game rows can take focus (title, players, row headings),
                // so the focus engine only scrolls far enough to show the focused card and
                // leaves the heading above it cut off. When focus moves to another row, scroll
                // that row's heading into view too; the top row scrolls all the way up so the
                // lobby header shows again.
                .onChange(of: focusedRow) { _, row in
                    guard let row else { return }
                    withAnimation(.easeOut(duration: 0.3)) {
                        if row == director.gameRows.first?.category,
                           headerHeight + Self.firstRowHeight <= proxy.size.height {
                            scroller.scrollTo(Self.topID, anchor: .top)
                        } else if row == director.gameRows.first?.category {
                            // The header (with the big join code, before anyone's in) and the
                            // first row don't both fit. Scrolling to the top would push the
                            // focused card off the bottom, and the focus engine would scroll
                            // back down to it: the two fight and the lobby jumps. Show the
                            // whole row instead, just under the top edge.
                            scroller.scrollTo(Self.rowID(row), anchor: UnitPoint(x: 0.5, y: 0.04))
                        } else {
                            scroller.scrollTo(Self.rowID(row), anchor: UnitPoint(x: 0.5, y: 0.2))
                        }
                    }
                }
            }
        }
        // Games that don't fit the player count are greyed out on the leader's phone too.
        .onChange(of: director.connectedCount) { _, _ in
            director.refreshLeaderLayout()
        }
    }

    private static let topID = "lobby-top"
    /// Room the first shelf needs below the header: heading, a focused (grown) card, and
    /// the lobby's own padding.
    private static let firstRowHeight: CGFloat = 330

    /// Height of everything above the game rows, for the first row's scroll target.
    @State private var headerHeight: CGFloat = 0
    private static func rowID(_ category: GameCategory) -> String { "row-\(category.rawValue)" }

    /// The focused game card's id, if one has focus.
    @FocusState private var focusedGame: GameInfo.ID?

    /// The row holding the focused card.
    private var focusedRow: GameCategory? {
        guard let focusedGame else { return nil }
        return director.games.first { $0.id == focusedGame }?.category
    }

    private var lobby: some View {
        VStack(spacing: hasScores ? 24 : 36) {
            header
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }

            // One row per category, like the Apple TV home screen: up and down picks a row,
            // left and right scrolls through its games. Rows the crowd has no games for are
            // left out.
            VStack(alignment: .leading, spacing: 28) {
                ForEach(Array(director.gameRows.enumerated()), id: \.element.id) { rowIndex, row in
                    gameRow(row, rowIndex: rowIndex)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 10)

            bottomButtons
        }
        .fullScreenCover(item: $afterDarkGate) { start in
            AfterDarkGateView(director: director, start: start) { afterDarkGate = nil }
        }
    }

    /// Title, status, crowd, and the join code or the players.
    private var header: some View {
        // Before anyone's in, the join code takes the space, so the title shrinks and the first
        // row of games still fits on screen under it.
        let isEmpty = session.players.isEmpty
        return VStack(spacing: hasScores ? 24 : (isEmpty ? 26 : 36)) {
            if isEmpty {
                RuckusTitle("Ruckus Room", size: 80)
                    .popIn()
            } else {
                // Once people are in, keep the small join codes beside the title for anyone
                // arriving late. They're part of the lobby (not floating over it), so they
                // scroll away with the header instead of covering the game cards.
                HStack(spacing: 48) {
                    TimelineView(.periodic(from: .now, by: 5)) { _ in
                        ControllerInviteBadge(webLink: director.webJoinLink)
                    }
                    .transition(.opacity)
                    RuckusTitle("Ruckus Room", size: hasScores ? 80 : 110)
                        .fixedSize()
                        .popIn()
                }
            }

            statusLine

            CrowdBanner(crowd: director.crowd, kidsInAfterDark: director.hasKidsInAfterDark)

            if session.players.isEmpty {
                // Re-read every few seconds: the TV's address can change (joined Wi-Fi late).
                TimelineView(.periodic(from: .now, by: 5)) { _ in
                    ControllerInviteCard(webLink: director.webJoinLink)
                }
                .popIn(delay: 0.1)
            } else if hasScores {
                // After a match: everyone's places, last match and overall.
                ScoreboardTable(players: session.players)
                    .frame(width: ScoreboardTable.width(for: session.players))
                // The table only lists players who finished a match, so anyone who joined since
                // (or after the last game) would otherwise be missing from the TV.
                let newcomers = session.players.filter { $0.totalScore == nil }
                if !newcomers.isEmpty {
                    NewcomersRow(players: newcomers)
                }
                Text("\(director.leader?.name ?? "The leader") picks the next game on their phone, or use the remote.")
                    .font(.ruckus(30, weight: .semibold))
                    .foregroundStyle(theme.inkSecondary)
            } else {
                // Up to 8 in one row; 9 to 12 in two smaller rows.
                let compact = session.players.count > 8
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.fixed(compact ? 220 : 194), spacing: compact ? 28 : 16),
                        count: compact ? (session.players.count + 1) / 2 : max(1, session.players.count)
                    ),
                    spacing: 28
                ) {
                    ForEach(session.players) { player in
                        PlayerTile(
                            player: player,
                            buzz: director.debugMode ? director.buzzTest.lastBuzz[player.id] : nil,
                            isFlashing: director.buzzTest.flashing.contains(player.id),
                            avatarSize: compact ? 112 : 150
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
        }
    }

    private var bottomButtons: some View {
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
            PillMenu(label: "Crowd: \(director.crowd.name)") {
                ForEach(director.crowdChoices, id: \.self) { crowd in
                    PillMenuItem(
                        label: crowd.name,
                        isSelected: crowd == director.crowd,
                        // After Dark is the only pick that asks for the PIN.
                        systemImage: crowd == .afterDark ? "lock.fill" : nil
                    ) {
                        if director.chooseCrowd(crowd) { askForAfterDarkPIN() }
                    }
                }
            }
            Button(director.musicOn ? "Music: on" : "Music: off") {
                director.musicOn.toggle()
            }
            Button(director.debugMode ? "Debug tools: on" : "Debug tools: off") {
                director.debugMode.toggle()
            }
            // Someone who joined twice (browser, then the app), or left for good.
            if !session.players.isEmpty {
                PillMenu(label: "Remove player") {
                    ForEach(session.players) { player in
                        Button(role: .destructive) {
                            director.removePlayer(player.id)
                        } label: {
                            Text(player.isConnected ? player.name : "\(player.name) (not connected)")
                        }
                    }
                }
            }
            Button("Grown-ups") { afterDarkGate = .menu }
        }
        .buttonStyle(.themedPill(size: 22))
        .padding(.top, 10)
    }

    /// The After Dark PIN prompt or the Grown-ups screen, when open.
    @State private var afterDarkGate: AfterDarkGateView.Start?

    /// Opens the PIN prompt once the Crowd dropdown has finished closing, so the two
    /// presentations don't collide.
    private func askForAfterDarkPIN() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            afterDarkGate = .unlock
        }
    }

    /// A category heading and its games in a sideways-scrolling shelf.
    private func gameRow(_ row: GameRow, rowIndex: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 14) {
                Image(systemName: row.category.symbol)
                    .font(.system(size: 30, weight: .heavy))
                    .foregroundStyle(theme.accent2)
                Text(row.category.name)
                    .font(.ruckus(36, weight: .black))
                Text(row.games.count == 1 ? "1 game" : "\(row.games.count) games")
                    .font(.ruckus(24, weight: .semibold))
                    .foregroundStyle(theme.inkSecondary)
            }
            .padding(.leading, Self.shelfInset)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            ScrollView(.horizontal) {
                // A plain HStack: rows hold a handful of games, and every card exists for the
                // focus engine to move to.
                HStack(spacing: 44) {
                    ForEach(Array(row.games.enumerated()), id: \.element.id) { index, info in
                        Button {
                            director.choose(info)
                        } label: {
                            GameCardLabel(info: info, color: theme.gameColor(colorIndex(of: info)), fitsRoom: director.fitsRoom(info))
                        }
                        .buttonStyle(.themedCard)
                        .focused($focusedGame, equals: info.id)
                        .popIn(delay: 0.2 + Double(rowIndex) * 0.08 + Double(min(index, 4)) * 0.06)
                    }
                }
                .padding(.horizontal, Self.shelfInset)
                // Room for focused cards to grow without hitting the heading or the next row.
                .padding(.vertical, 24)
            }
            .scrollClipDisabled()
            // Moving up or down always lands in this row, even when no card sits right
            // above or below the focused one (rows have different lengths).
            .focusSection()
        }
        .id(Self.rowID(row.category))
    }

    /// Left edge of the shelves, inside the TV's safe area.
    private static let shelfInset: CGFloat = 80

    /// Each game keeps the color it had in the old grid (its place in the full list).
    private func colorIndex(of info: GameInfo) -> Int {
        director.games.firstIndex { $0.id == info.id } ?? 0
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
    /// 150 for up to 8 players; smaller for 9 to 12.
    var avatarSize: CGFloat = 150

    var body: some View {
        let theme = RuckusTheme.current
        let scale = avatarSize / 150
        VStack(spacing: 12 * scale) {
            PlayerAvatar(player: player, size: avatarSize, glowing: isFlashing)
                .overlay(alignment: .top) {
                    if player.isVIP {
                        Image(systemName: "crown.fill")
                            .font(.system(size: 44 * scale))
                            .foregroundStyle(theme.highlight)
                            .shadow(color: theme.highlight.opacity(0.7), radius: 12)
                            .rotationEffect(.degrees(-14))
                            .offset(x: -44 * scale, y: -30 * scale)
                    }
                }
                .scaleEffect(isFlashing ? 1.18 : 1)
                .animation(.spring(response: 0.2, dampingFraction: 0.4), value: isFlashing)
            Text(player.name)
                .font(.ruckus(avatarSize < 150 ? 30 : 36, weight: .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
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
            if player.kid {
                Text(player.band.label).font(.ruckus(22, weight: .heavy)).foregroundStyle(theme.accent2)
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

/// Players who joined after the last match, under the lobby scoreboard: "Just joined" and their
/// avatars, so everyone in the room shows on the TV.
private struct NewcomersRow: View {
    let players: [Player]

    var body: some View {
        let theme = RuckusTheme.current
        VStack(spacing: 14) {
            Text("Just joined")
                .font(.ruckus(28, weight: .black))
                .foregroundStyle(theme.inkSecondary)
            // Wraps onto more lines when lots of people arrive at once.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 24)], spacing: 16) {
                ForEach(players) { player in
                    HStack(spacing: 12) {
                        PlayerAvatar(player: player, size: 56)
                        Text(player.name)
                            .font(.ruckus(30, weight: .heavy))
                            .lineLimit(1)
                        if !player.isConnected {
                            Text("Reconnecting…")
                                .font(.ruckus(20, weight: .semibold))
                                .foregroundStyle(theme.inkSecondary)
                        }
                    }
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(maxWidth: min(1640, CGFloat(players.count) * 324))
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.6), value: players.map(\.id))
        .accessibilityElement(children: .combine)
    }
}

/// The crowd under the lobby's status line: Family, After Dark or Kids, with what it means.
/// Not focusable (the Crowd dropdown below the games changes it), so it doesn't get in the way
/// of moving around the game grid.
private struct CrowdBanner: View {
    let crowd: Crowd
    let kidsInAfterDark: Bool

    var body: some View {
        let theme = RuckusTheme.current
        VStack(spacing: 8) {
            HStack(spacing: 14) {
                Image(systemName: Self.symbol(for: crowd))
                    .font(.system(size: 30, weight: .heavy))
                Text(crowd.name)
                    .font(.ruckus(32, weight: .black))
                Text(crowd.blurb)
                    .font(.ruckus(26, weight: .semibold))
                    .foregroundStyle(theme.cardInkSecondary)
            }
            .foregroundStyle(theme.cardInk)
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            .ruckusCard(cornerRadius: 24)
            if kidsInAfterDark {
                Text("Heads up: someone picked a kid's age on their phone.")
                    .font(.ruckus(24, weight: .bold))
                    .foregroundStyle(theme.highlight)
            }
        }
        .accessibilityElement(children: .combine)
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: crowd)
    }

    static func symbol(for crowd: Crowd) -> String {
        switch crowd {
        case .family: "house.fill"
        case .afterDark: "moon.stars.fill"
        case .kids: "figure.and.child.holdinghands"
        }
    }
}

// MARK: - After Dark lock

/// The grown-up gate for After Dark, full screen on the TV (see `AfterDarkLock`): the PIN
/// prompt when After Dark is picked from the Crowd dropdown, and the Grown-ups screen to set up,
/// change, reset or turn off the PIN. Digits come from an on-screen pad, so the Siri Remote
/// can type them without the system keyboard.
struct AfterDarkGateView: View {
    enum Start: String, Identifiable {
        /// After Dark was picked from the Crowd dropdown: ask for the PIN.
        case unlock
        /// The Grown-ups button.
        case menu
        var id: String { rawValue }
    }

    let director: RoomDirector
    let start: Start
    let close: () -> Void

    private enum Step: Equatable {
        case menu
        /// The grown-up question; then pick a PIN (setting up, or forgot the PIN).
        case grownUpCheck(settingUp: Bool)
        case enterPIN(Purpose)
        /// Pick a new PIN, then type it again.
        case newPIN(settingUp: Bool)
        case confirmPIN(first: String, settingUp: Bool)
        case done(String)
    }

    /// What the current PIN is being asked for.
    private enum Purpose: Equatable {
        case unlock, change, turnOff
    }

    @State private var step: Step?
    @State private var typed = ""
    @State private var problem = GrownUpCheck.random()
    @State private var note: String?

    private var theme: RuckusTheme { .current }

    var body: some View {
        ZStack {
            ThemeBackground()
            VStack(spacing: 36) {
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 70, weight: .heavy))
                    .foregroundStyle(theme.accent2)
                content(for: step ?? initialStep)
            }
            .frame(maxWidth: 1100)
            .padding(60)
        }
        .foregroundStyle(theme.ink)
        .onExitCommand { cancel() }
    }

    private var initialStep: Step {
        start == .unlock ? .enterPIN(.unlock) : .menu
    }

    @ViewBuilder private func content(for step: Step) -> some View {
        switch step {
        case .menu:
            menu
        case .grownUpCheck:
            title("Grown-ups only")
            message("Answer with the number pad:\n\(problem.question)")
            DigitPad(typed: $typed, maxLength: 3, masked: false, onSubmit: submit)
            footer
        case .enterPIN(let purpose):
            title(purpose == .unlock ? "After Dark" : "Enter your PIN")
            message(purpose == .unlock
                    ? "Grown-up content. Enter the After Dark PIN."
                    : "Enter the current After Dark PIN.")
            DigitPad(typed: $typed, maxLength: AfterDarkLock.pinLength, masked: true, onSubmit: submit)
            footer
        case .newPIN:
            title("Choose a PIN")
            message("Pick 4 digits the kids won't guess. You'll need them every time you switch to After Dark.")
            DigitPad(typed: $typed, maxLength: AfterDarkLock.pinLength, masked: true, onSubmit: submit)
            footer
        case .confirmPIN:
            title("Type it again")
            message("Enter the same 4 digits to confirm.")
            DigitPad(typed: $typed, maxLength: AfterDarkLock.pinLength, masked: true, onSubmit: submit)
            footer
        case .done(let text):
            title("All set")
            message(text)
            Button("Done", action: close)
                .buttonStyle(.themedPill)
        }
    }

    @ViewBuilder private var menu: some View {
        title("Grown-ups")
        if director.afterDarkSetUp {
            message("After Dark is set up on this TV. Its PIN is needed every time someone switches to it, on the TV only. Phones can't switch to After Dark.")
            HStack(spacing: 32) {
                Button("Change PIN") { go(.enterPIN(.change)) }
                Button("Forgot PIN") { go(.grownUpCheck(settingUp: false)) }
                Button("Turn off After Dark") { go(.enterPIN(.turnOff)) }
                Button("Close", action: close)
            }
            .buttonStyle(.themedPill(size: 24))
        } else {
            message("After Dark is the grown-up crowd: raunchy questions and words. It stays hidden until a grown-up sets it up with a PIN, and the PIN is needed every time someone switches to it.")
            HStack(spacing: 32) {
                Button("Set up After Dark") { go(.grownUpCheck(settingUp: true)) }
                Button("Close", action: close)
            }
            .buttonStyle(.themedPill(size: 24))
        }
    }

    /// Any problem with the last entry, and the way out.
    @ViewBuilder private var footer: some View {
        if let note {
            Text(note)
                .font(.ruckus(28, weight: .bold))
                .foregroundStyle(theme.highlight)
                .multilineTextAlignment(.center)
        }
        Button("Cancel", action: cancel)
            .buttonStyle(.themedPill(size: 22))
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.ruckus(64, weight: .black))
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.ruckus(32, weight: .semibold))
            .foregroundStyle(theme.inkSecondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func go(_ next: Step) {
        typed = ""
        note = nil
        if case .grownUpCheck = next { problem = .random() }
        step = next
    }

    private func cancel() {
        // Cancelling the PIN prompt leaves the crowd as it was.
        close()
    }

    private func submit() {
        let entry = typed
        switch step ?? initialStep {
        case .menu, .done:
            break
        case .grownUpCheck(let settingUp):
            if problem.accepts(entry) {
                go(.newPIN(settingUp: settingUp))
            } else {
                // A new question every time, so guessing doesn't help.
                problem = .random()
                typed = ""
                note = "Not quite. Try this one."
            }
        case .enterPIN(let purpose):
            let attempt: AfterDarkLock.Attempt = purpose == .unlock
                ? director.unlockAfterDark(pin: entry)
                : director.afterDarkLock.check(entry)
            typed = ""
            switch attempt {
            case .unlocked:
                switch purpose {
                case .unlock: close()
                case .change: go(.newPIN(settingUp: false))
                case .turnOff:
                    director.removeAfterDark()
                    go(.done("After Dark is off and hidden. A grown-up can set it up again from Grown-ups."))
                }
            case .wrong(let remaining):
                note = remaining == 1 ? "Wrong PIN. 1 more try before it locks." : "Wrong PIN. \(remaining) more tries before it locks."
            case .lockedOut(let until):
                note = "Too many wrong PINs. Try again at \(until.formatted(date: .omitted, time: .shortened))."
            case .notSetUp:
                go(.menu)
            }
        case .newPIN(let settingUp):
            guard AfterDarkLock.isValid(entry) else { return }
            go(.confirmPIN(first: entry, settingUp: settingUp))
        case .confirmPIN(let first, let settingUp):
            guard entry == first else {
                go(.newPIN(settingUp: settingUp))
                note = "Those didn't match. Choose a PIN again."
                return
            }
            if settingUp {
                director.finishAfterDarkSetup(pin: entry)
                go(.done("After Dark is on. From now on, picking it from the Crowd menu asks for this PIN."))
            } else {
                director.changeAfterDarkPIN(to: entry)
                go(.done("PIN changed."))
            }
        }
    }
}

/// A 0–9 number pad for the Siri Remote. PINs submit on the last digit; answers with OK.
private struct DigitPad: View {
    @Binding var typed: String
    let maxLength: Int
    /// PINs show as dots.
    let masked: Bool
    let onSubmit: () -> Void

    private var theme: RuckusTheme { .current }

    var body: some View {
        VStack(spacing: 24) {
            HStack(spacing: 18) {
                if masked {
                    ForEach(0..<maxLength, id: \.self) { index in
                        Circle()
                            .fill(index < typed.count ? theme.ink : theme.ink.opacity(0.2))
                            .frame(width: 30, height: 30)
                    }
                } else {
                    Text(typed.isEmpty ? " " : typed)
                        .font(.ruckus(56, weight: .black).monospacedDigit())
                        .frame(minWidth: 200)
                        .padding(.horizontal, 24)
                        .ruckusCard(cornerRadius: 20)
                }
            }
            .frame(height: 90)
            .accessibilityLabel(masked ? "\(typed.count) of \(maxLength) digits" : typed)

            Grid(horizontalSpacing: 20, verticalSpacing: 20) {
                ForEach([[1, 2, 3], [4, 5, 6], [7, 8, 9]], id: \.self) { row in
                    GridRow {
                        ForEach(row, id: \.self) { digit in key("\(digit)") }
                    }
                }
                GridRow {
                    Button { if !typed.isEmpty { typed.removeLast() } } label: {
                        Image(systemName: "delete.left").frame(width: 90)
                    }
                    .accessibilityLabel("Delete")
                    key("0")
                    if masked {
                        Color.clear.frame(width: 90, height: 1)
                    } else {
                        Button { onSubmit() } label: { Text("OK").frame(width: 90) }
                            .disabled(typed.isEmpty)
                    }
                }
            }
            .buttonStyle(.themedPill(size: 34))
            .focusSection()
        }
    }

    private func key(_ digit: String) -> some View {
        Button {
            guard typed.count < maxLength else { return }
            typed.append(digit)
            if masked, typed.count == maxLength { onSubmit() }
        } label: {
            Text(digit).frame(width: 90)
        }
    }
}

/// A game on the lobby picker: name, tagline, and a tilted badge in the game's color.
struct GameCardLabel: View {
    let info: GameInfo
    let color: Color
    /// False: greyed out with the game's player limits in place of the tagline. Still
    /// selectable; the setup screen says what's missing.
    var fitsRoom = true

    var body: some View {
        let theme = RuckusTheme.current
        VStack(alignment: .leading, spacing: 10) {
            Text(info.name)
                .font(.ruckus(44, weight: .black))
                .foregroundStyle(theme.cardInk)
            Text(fitsRoom ? info.tagline : "Needs \(info.playerRange)")
                .font(.ruckus(24, weight: fitsRoom ? .medium : .heavy))
                .foregroundStyle(fitsRoom ? theme.cardInkSecondary : theme.highlight)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.trailing, 70)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 26)
        .frame(width: 520, height: 160, alignment: .topLeading)
        .overlay(alignment: .topTrailing) {
            Image(systemName: Self.symbol(for: info))
                .font(.system(size: 36, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 72, height: 72)
                .ruckusTile(color, cornerRadius: 20)
                .rotationEffect(.degrees(8))
                .padding(20)
                .saturation(fitsRoom ? 1 : 0)
        }
        .opacity(fitsRoom ? 1 : 0.5)
    }

    /// A symbol per game; new games fall back to a sparkle.
    static func symbol(for info: GameInfo) -> String {
        switch info.id {
        case TriviaGame.info.id: "questionmark"
        case TriviaGame.buzzInfo.id: "bolt.fill"
        case DrawingGame.info.id: "pencil.tip"
        case TapFrenzyGame.info.id: "hand.tap.fill"
        case EchoGame.info.id: "square.grid.2x2.fill"
        case HotPotatoGame.info.id: "flame.fill"
        case PachisiGame.info.id: "die.face.5.fill"
        case FaceOffGame.info.id: "person.2.fill"
        case SameBrainGame.info.id: "brain.head.profile"
        case MostLikelyGame.info.id: "hand.point.up.left.fill"
        case BluffGame.info.id: "theatermasks.fill"
        case ScribbleChainGame.info.id: "scribble.variable"
        case OddOneOutGame.info.id: "eye.slash.fill"
        default: "sparkles"
        }
    }
}

// MARK: - Controller app invite

/// Where guests get the phone controller app. Change `link` here when the controller moves
/// from the TestFlight public link to the App Store; the QR code and the text follow it.
@MainActor
enum ControllerInvite {
    static let link = "https://testflight.apple.com/join/T5Qrwqd1"

    /// The link as shown on screen, without the scheme.
    static var displayLink: String {
        link.replacingOccurrences(of: "https://", with: "")
    }

    /// Without the scheme or trailing slash, for showing on screen.
    static func display(_ link: String) -> String {
        var text = link.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
        if text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// A link as a QR code, one pixel per module (scale it up with `.interpolation(.none)`).
    /// Cached: the lobby redraws often, and the browser link rarely changes.
    static func qrCode(for text: String) -> CGImage? {
        if let cached = qrCache[text] { return cached }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        qrCache[text] = image
        return image
    }

    private static var qrCache: [String: CGImage] = [:]
}

/// The QR code on a white square (phone cameras need the light quiet zone around it).
private struct InviteQRCode: View {
    let link: String
    let size: CGFloat

    var body: some View {
        Group {
            if let image = ControllerInvite.qrCode(for: link) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.none)
                    .aspectRatio(1, contentMode: .fit)
            } else {
                Image(systemName: "qrcode")
                    .resizable()
                    .aspectRatio(1, contentMode: .fit)
                    .foregroundStyle(.black)
            }
        }
        .frame(width: size, height: size)
        .padding(size * 0.08)
        .background(.white, in: RoundedRectangle(cornerRadius: size * 0.08, style: .continuous))
        .accessibilityLabel("QR code for \(ControllerInvite.display(link))")
    }
}

/// The empty lobby's join instructions. With the browser controller running, one code opens
/// it on any phone (the page sends iPhone players to the app first); otherwise, scan for the app.
/// Sized so the first row of games still fits under it (see `LobbyView.firstRowHeight`).
private struct ControllerInviteCard: View {
    let webLink: String?

    var body: some View {
        let theme = RuckusTheme.current
        HStack(spacing: 44) {
            if let webLink {
                // Two codes: one joins in the browser (only loads on this TV's Wi-Fi), the
                // other gets the iPhone app from anywhere, even off the Wi-Fi.
                HStack(alignment: .top, spacing: 28) {
                    labeledCode(webLink, size: 200, label: "Join the game", color: theme.accent2)
                    labeledCode(ControllerInvite.link, size: 200, label: "Get the iPhone app", color: theme.accent)
                }
            } else {
                InviteQRCode(link: ControllerInvite.link, size: 220)
                    .shadow(color: theme.accent2.opacity(0.6), radius: 24)
            }

            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                        .font(.system(size: 42))
                        .foregroundStyle(theme.accent2)
                        .shadow(color: theme.accent2.opacity(0.7), radius: 14)
                        .pulse(amount: 0.08, period: 1.4)
                    Text("Grab your phone!")
                        .font(.ruckus(44, weight: .black))
                }
                if let webLink {
                    step(1, "iPhone: scan Get the iPhone app, install it, then open it to join.")
                    step(2, "Android: scan Join the game to play in the browser. Be on this TV's Wi-Fi.")
                    HStack(spacing: 24) {
                        Text(ControllerInvite.display(webLink))
                            .font(.ruckus(28, weight: .heavy).monospaced())
                            .foregroundStyle(theme.highlight)
                        Text("Have the app? Just open it.")
                            .font(.ruckus(22, weight: .semibold))
                            .foregroundStyle(theme.cardInkSecondary)
                    }
                    .padding(.top, 2)
                } else {
                    step(1, "Scan the code with your iPhone camera to get the controller app.")
                    step(2, "Open Ruckus Room on your phone to join.")
                    Text(ControllerInvite.displayLink)
                        .font(.ruckus(28, weight: .heavy).monospaced())
                        .foregroundStyle(theme.highlight)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 28)
        .ruckusCard(cornerRadius: 36)
    }

    private func labeledCode(_ link: String, size: CGFloat, label: String, color: Color) -> some View {
        VStack(spacing: 10) {
            InviteQRCode(link: link, size: size)
                .shadow(color: color.opacity(0.6), radius: 20)
            Text(label)
                .font(.ruckus(24, weight: .black))
                .foregroundStyle(color)
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        let theme = RuckusTheme.current
        return HStack(spacing: 16) {
            Text("\(number)")
                .font(.ruckus(26, weight: .black))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .ruckusTile(theme.gameColor(number - 1), cornerRadius: 14)
            Text(text)
                .font(.ruckus(28, weight: .bold))
                .foregroundStyle(theme.cardInkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A small corner reminder for latecomers once the room has players.
private struct ControllerInviteBadge: View {
    let webLink: String?

    var body: some View {
        let theme = RuckusTheme.current
        HStack(spacing: 18) {
            if let webLink {
                // Same two codes as the empty lobby, small: join, and the iPhone app.
                VStack(spacing: 4) {
                    InviteQRCode(link: webLink, size: 100)
                    Text("Join").font(.ruckus(18, weight: .black)).foregroundStyle(theme.accent2)
                }
                VStack(spacing: 4) {
                    InviteQRCode(link: ControllerInvite.link, size: 100)
                    Text("iPhone app").font(.ruckus(18, weight: .black)).foregroundStyle(theme.accent)
                }
            } else {
                InviteQRCode(link: ControllerInvite.link, size: 120)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("New player?")
                    .font(.ruckus(26, weight: .black))
                Text(webLink.map { ControllerInvite.display($0) } ?? "Scan for the app")
                    .font(.ruckus(22, weight: .semibold))
                    .foregroundStyle(theme.cardInkSecondary)
            }
        }
        .padding(18)
        .ruckusCard(cornerRadius: 24)
        .accessibilityElement(children: .combine)
    }
}
