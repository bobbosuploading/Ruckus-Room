import RuckusCore
import SwiftUI

struct RootView: View {
    @State private var browser = HostBrowser()
    @Environment(\.scenePhase) private var scenePhase
    @State private var session: ControllerSession?
    @State private var pendingHost: HostBrowser.DiscoveredHost?
    @State private var joinedHostName: String?

    @AppStorage("playerName") private var playerName = ""
    @AppStorage("playerColor") private var playerColor: PlayerColor = .blue
    /// "Who's playing?" Stays on this phone (and the TV while playing).
    @AppStorage("ageBand") private var ageBand: AgeBand = .grownUp

    var body: some View {
        NavigationStack {
            ZStack {
                ThemeBackground()
                if let session {
                    GameView(session: session) {
                        session.leave()
                        self.session = nil
                    }
                } else {
                    HostListView(browser: browser) { host in
                        pendingHost = host
                    }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .tint(RuckusTheme.current.accent)
        .onAppear {
            AgeBandSetting.migrate()
            browser.start()
        }
        // Remember the rejoin token per TV, so even a full app relaunch rejoins as the same
        // player (same score) while the TV still holds the spot.
        .onChange(of: session?.rejoinToken) { _, token in
            guard let hostName = joinedHostName else { return }
            RejoinTokens.save(token, for: hostName)
        }
        // iOS drops Bonjour and our connection while the app is in the background:
        // start a fresh search and, if auto-reconnect gave up, rejoin on return.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            browser.restart()
            session?.retry()
        }
        .sheet(item: $pendingHost) { host in
            JoinSheet(hostName: host.name, name: $playerName, color: $playerColor, ageBand: $ageBand) {
                pendingHost = nil
                join(host)
            }
            .presentationDetents([.medium, .large])
            .presentationBackground(RuckusTheme.current.backgroundTop)
        }
    }

    private func join(_ host: HostBrowser.DiscoveredHost) {
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let session = ControllerSession(
            name: playerName,
            color: playerColor,
            appVersion: appVersion,
            rejoinToken: RejoinTokens.token(for: host.name),
            ageBand: ageBand
        ) {
            host.makeTransport()
        }
        joinedHostName = host.name
        session.onHaptic = { Haptics.play($0) }
        session.onHapticPattern = { Haptics.play($0) }
        self.session = session
        Task { await session.connect() }
    }
}

private struct HostListView: View {
    let browser: HostBrowser
    let onSelect: (HostBrowser.DiscoveredHost) -> Void

    var body: some View {
        let theme = RuckusTheme.current
        ScrollView {
            VStack(spacing: 22) {
                RuckusTitle("Ruckus Room", size: 52)
                    .padding(.top, 30)
                    .popIn()
                Text("Pick the TV you're playing on")
                    .font(.ruckus(20, weight: .semibold))
                    .foregroundStyle(theme.inkSecondary)

                if browser.hosts.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "appletv.fill")
                            .font(.system(size: 54))
                            .foregroundStyle(theme.accent2)
                            .shadow(color: theme.accent2.opacity(0.7), radius: 16)
                            .pulse(amount: 0.08, period: 1.4)
                        Text("Looking for Apple TVs running Ruckus Room…")
                            .font(.ruckus(18, weight: .semibold))
                            .foregroundStyle(theme.inkSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.vertical, 40)

                    // Nothing turns up with Wi-Fi off, and the spinner alone doesn't say why.
                    if !browser.hasWiFi {
                        SearchHelpCard(
                            symbol: "wifi.slash",
                            title: "Turn on Wi-Fi",
                            message: "Your iPhone needs Wi-Fi to find the TV. Turn it on in Settings or Control Center, and join the same Wi-Fi as the TV if you can."
                        )
                    } else if searchingAWhile {
                        SearchHelpCard(
                            symbol: "questionmark.circle.fill",
                            title: "Not finding the TV?",
                            message: "Make sure Wi-Fi is on and Ruckus Room is open on the TV. Joining the TV's Wi-Fi helps. Also check Settings > Privacy & Security > Local Network > Ruckus Room is on."
                        )
                    }
                }

                ForEach(Array(browser.hosts.enumerated()), id: \.element.id) { index, host in
                    Button {
                        onSelect(host)
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "appletv.fill").font(.system(size: 26, weight: .bold))
                            Text(host.name)
                                .font(.ruckus(22, weight: .heavy))
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 18, weight: .heavy))
                        }
                        .padding(.horizontal, 22)
                        .frame(maxWidth: .infinity, minHeight: 76)
                        .ruckusTile(theme.answerColor(index + 1), cornerRadius: 24)
                    }
                    .buttonStyle(SquishButtonStyle())
                    .popIn(delay: Double(index) * 0.08)
                }

                Group {
                    if let problem = browser.problem {
                        Text(problem).foregroundStyle(theme.danger)
                    } else {
                        Text("Keep Wi-Fi on. Being on the TV's Wi-Fi works best.")
                            .foregroundStyle(theme.inkSecondary)
                    }
                }
                .font(.ruckus(15, weight: .medium))
                .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)
            .foregroundStyle(theme.ink)
        }
        .task {
            try? await Task.sleep(for: .seconds(6))
            searchingAWhile = true
        }
    }

    /// Searching for a few seconds with nothing found: show tips.
    @State private var searchingAWhile = false
}

/// Why the TV list might be empty, and what to do about it.
private struct SearchHelpCard: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        let theme = RuckusTheme.current
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(theme.highlight)
            Text(title)
                .font(.ruckus(22, weight: .black))
            Text(message)
                .font(.ruckus(16, weight: .semibold))
                .foregroundStyle(theme.cardInkSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(theme.cardInk)
        .padding(20)
        .frame(maxWidth: .infinity)
        .ruckusCard(cornerRadius: 24)
        .transition(.opacity)
    }
}

private struct JoinSheet: View {
    let hostName: String
    @Binding var name: String
    @Binding var color: PlayerColor
    @Binding var ageBand: AgeBand
    let onJoin: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("Your name", text: $name)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.join)
                    .onSubmit { if canJoin { onJoin() } }
                // Swatches, not a menu Picker: iOS menus draw every symbol in one tint,
                // so the colors all showed up white.
                Section("Color") {
                    ColorSwatches(selection: $color)
                }
                Section {
                    Picker("Who's playing?", selection: $ageBand) {
                        ForEach(AgeBand.allCases, id: \.self) { band in
                            Text(band.shortName).tag(band)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Who's playing?")
                } footer: {
                    Text("Kids get games pitched at their age: fewer trivia answers, easier words to draw, close-enough spelling and word buttons to tap. Only an age group is asked for, and it stays on this phone and the TV.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(ThemeBackground(decorations: false))
            .navigationTitle(hostName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Join", action: onJoin).disabled(!canJoin)
                }
            }
        }
    }

    private var canJoin: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

private struct ColorSwatches: View {
    @Binding var selection: PlayerColor

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 14) {
            ForEach(PlayerColor.allCases, id: \.self) { color in
                Button {
                    selection = color
                } label: {
                    Circle()
                        .fill(color.color)
                        .frame(width: 44, height: 44)
                        .overlay {
                            if color == selection {
                                Image(systemName: "checkmark")
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(.white)
                                    .shadow(radius: 1)
                            }
                        }
                        .overlay(Circle().strokeBorder(.white, lineWidth: color == selection ? 3 : 0))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(color.rawValue.capitalized)
                .accessibilityAddTraits(color == selection ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }
}

/// The "Who's playing?" setting. Before build 12 it was a kid mode switch.
enum AgeBandSetting {
    /// Turns an old "kid mode: on" into ages 7–9 (what kid mode played like), once.
    static func migrate() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "ageBand") == nil, defaults.bool(forKey: "kidMode") else { return }
        defaults.set(AgeBand.sevenToNine.rawValue, forKey: "ageBand")
        defaults.removeObject(forKey: "kidMode")
    }
}

/// Rejoin tokens saved per TV name in UserDefaults.
enum RejoinTokens {
    private static func key(_ hostName: String) -> String { "rejoinToken." + hostName }

    static func token(for hostName: String) -> String? {
        UserDefaults.standard.string(forKey: key(hostName))
    }

    static func save(_ token: String?, for hostName: String) {
        if let token {
            UserDefaults.standard.set(token, forKey: key(hostName))
        } else {
            UserDefaults.standard.removeObject(forKey: key(hostName))
        }
    }
}
