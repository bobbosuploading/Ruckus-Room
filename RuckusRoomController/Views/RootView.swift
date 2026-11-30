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

    var body: some View {
        NavigationStack {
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
        .onAppear { browser.start() }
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
            JoinSheet(hostName: host.name, name: $playerName, color: $playerColor) {
                pendingHost = nil
                join(host)
            }
            .presentationDetents([.medium])
        }
    }

    private func join(_ host: HostBrowser.DiscoveredHost) {
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let session = ControllerSession(
            name: playerName,
            color: playerColor,
            appVersion: appVersion,
            rejoinToken: RejoinTokens.token(for: host.name)
        ) {
            host.makeTransport()
        }
        joinedHostName = host.name
        session.onHaptic = Haptics.play
        self.session = session
        Task { await session.connect() }
    }
}

private struct HostListView: View {
    let browser: HostBrowser
    let onSelect: (HostBrowser.DiscoveredHost) -> Void

    var body: some View {
        List {
            Section {
                if browser.hosts.isEmpty {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Looking for Apple TVs running Ruckus Room…")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(browser.hosts) { host in
                    Button {
                        onSelect(host)
                    } label: {
                        Label(host.name, systemImage: "appletv")
                    }
                }
            } footer: {
                if let problem = browser.problem {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text("Your iPhone doesn't need to be on the TV's Wi-Fi.")
                }
            }
        }
        .navigationTitle("Join a game")
    }
}

private struct JoinSheet: View {
    let hostName: String
    @Binding var name: String
    @Binding var color: PlayerColor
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
            }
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
