import Foundation
import Observation

/// The phone's side of a game: joins, answers pings, auto-reconnects, and exposes the
/// layout the host wants shown. The controller UI just renders `layout`.
@MainActor
@Observable
public final class ControllerSession {
    public enum Status: Equatable, Sendable {
        case idle
        case connecting
        case joined
        case reconnecting(attempt: Int)
        case disconnected(String?)
        case kicked(String)
        case updateRequired
    }

    public static let maxReconnectAttempts = 6
    /// A join or rejoin attempt that hasn't been welcomed by then is given up and retried. A
    /// connection can sit "preparing" (or a TV can hold a dead socket open) indefinitely, which
    /// left phones stuck on "Reconnecting…".
    public var attemptTimeout: Duration = .seconds(8)
    /// Joined, but nothing from the TV (it pings 10×/s, or every 2 s in slow mode) for this
    /// long: the connection is dead even if it looks open, so reconnect.
    public var silenceTimeout: Duration = .seconds(6)

    public private(set) var status: Status = .idle
    public private(set) var playerID: PlayerID?
    public private(set) var roomName: String?
    public private(set) var lobby: LobbyState?
    public private(set) var layout: ControllerLayout?
    /// Last round trip the host measured for this phone, in seconds.
    public private(set) var latestRTT: TimeInterval?
    /// Kept so the phone resumes as the same player after a drop.
    public private(set) var rejoinToken: String?

    public var name: String
    public var color: PlayerColor
    public let appVersion: String
    /// "Who's playing?": this player's age band. Change it with `setAgeBand(_:)`.
    public private(set) var ageBand: AgeBand
    /// Kid mode (easier spelling, fewer trivia answers): any band under 13.
    public var isKid: Bool { ageBand.isKid }

    /// Every new layout from the host (bots use this to react).
    @ObservationIgnored public var onLayout: (@MainActor (ControllerLayout) -> Void)?
    @ObservationIgnored public var onHaptic: (@MainActor (HapticStyle) -> Void)?
    /// Big-moment buzzes. When nil, the pattern's fallback style goes to `onHaptic` instead.
    @ObservationIgnored public var onHapticPattern: (@MainActor (HapticPattern) -> Void)?

    @ObservationIgnored private let makeTransport: @MainActor () -> any GameTransport
    @ObservationIgnored private var transport: (any GameTransport)?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectAttempts = 0
    @ObservationIgnored private var leftOnPurpose = false
    @ObservationIgnored private var seq: UInt64 = 0
    @ObservationIgnored private var watchdogTask: Task<Void, Never>?
    @ObservationIgnored private var attemptStarted: TimeInterval = 0
    @ObservationIgnored private var lastHeard: TimeInterval = 0

    public init(
        name: String,
        color: PlayerColor,
        appVersion: String,
        rejoinToken: String? = nil,
        isKid: Bool = false,
        ageBand: AgeBand? = nil,
        makeTransport: @escaping @MainActor () -> any GameTransport
    ) {
        self.name = name
        self.color = color
        self.appVersion = appVersion
        self.rejoinToken = rejoinToken
        self.ageBand = ageBand ?? (isKid ? .sevenToNine : .grownUp)
        self.makeTransport = makeTransport
    }

    public var isInRoom: Bool {
        switch status {
        case .connecting, .joined, .reconnecting: true
        default: false
        }
    }

    public func connect() async {
        leftOnPurpose = false
        if case .reconnecting = status {} else { status = .connecting }

        eventTask?.cancel()
        let transport = makeTransport()
        self.transport = transport
        attemptStarted = MonotonicClock.now()
        lastHeard = attemptStarted
        startWatchdog()
        eventTask = Task { [weak self] in
            for await event in transport.events {
                guard let self else { return }
                self.handle(event, from: transport)
            }
        }

        do {
            try await transport.start()
            guard self.transport === transport else { return }
            send(.hello(Hello(name: name, color: color, appVersion: appVersion, rejoinToken: rejoinToken)))
        } catch {
            guard self.transport === transport else { return }
            connectionLost(error.localizedDescription)
        }
    }

    /// Tries again after auto-reconnect gave up, e.g. when the app returns to the foreground
    /// or the player taps "Try again". Rejoins as the same player while the TV still holds the slot.
    public func retry() {
        guard case .disconnected = status else { return }
        reconnectTask?.cancel()
        reconnectAttempts = 0
        Task { await connect() }
    }

    public func leave() {
        leftOnPurpose = true
        reconnectTask?.cancel()
        send(.bye(Bye()))
        transport?.stop()
        transport = nil
        eventTask?.cancel()
        watchdogTask?.cancel()
        watchdogTask = nil
        status = .idle
        layout = nil
        lobby = nil
        rejoinToken = nil
    }

    public func sendInput(_ value: InputValue) {
        guard let layout else { return }
        send(.input(Input(layoutID: layout.id, value: value)))
    }

    /// Turns kid mode on or off and tells the TV right away (or with the next welcome).
    public func setKid(_ isKid: Bool) {
        guard isKid != self.isKid else { return }
        setAgeBand(isKid ? .sevenToNine : .grownUp)
    }

    /// Changes the age band and tells the TV right away (or with the next welcome).
    public func setAgeBand(_ band: AgeBand) {
        guard band != ageBand else { return }
        ageBand = band
        if status == .joined { sendOptions() }
    }

    /// Leader only: hand the leader role to another player. The TV checks it.
    public func makeLeader(_ player: PlayerID) {
        send(.setLeader(SetLeader(playerID: player)))
    }

    /// Leader only: remove another player from the room (e.g. a stale duplicate). The TV checks it.
    public func removePlayer(_ player: PlayerID) {
        send(.removePlayer(RemovePlayer(playerID: player)))
    }

    /// True when this phone is the room's leader (VIP).
    public var isLeader: Bool {
        guard let playerID else { return false }
        return lobby?.players.first { $0.id == playerID }?.isVIP == true
    }

    /// This player's color as the TV shows it. The TV gives everyone their own color, so it
    /// can differ from the one this phone asked for when someone else already had it.
    public var assignedColor: PlayerColor {
        guard let playerID else { return color }
        return lobby?.players.first { $0.id == playerID }?.color ?? color
    }

    public func sendMotion(_ motion: Motion) {
        send(.motion(motion))
    }

    // MARK: Private

    /// Gives up on a connection attempt that never gets welcomed, and on a joined connection
    /// that has gone silent, so auto-reconnect (or "Try again") takes over instead of a spinner
    /// that never ends.
    private func startWatchdog() {
        guard watchdogTask == nil else { return }
        watchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                self.checkConnection()
            }
        }
    }

    private func checkConnection() {
        guard let transport, !leftOnPurpose else { return }
        let now = MonotonicClock.now()
        switch status {
        case .connecting, .reconnecting:
            guard now - attemptStarted > attemptTimeout.seconds else { return }
            abandon(transport, reason: "The TV didn't answer.")
        case .joined:
            guard now - lastHeard > silenceTimeout.seconds else { return }
            abandon(transport, reason: "The TV stopped answering.")
        default:
            break
        }
    }

    private func abandon(_ dead: any GameTransport, reason: String) {
        // Forget it first, so its late events (and a start() still waiting on it) are ignored.
        transport = nil
        dead.stop()
        connectionLost(reason)
    }

    private func sendOptions() {
        // `isKid` too, for a TV from before build 12.
        send(.playerOptions(PlayerOptions(isKid: isKid, ageBand: ageBand)))
    }

    private func send(_ message: Message) {
        seq += 1
        transport?.send(Envelope(message: message, seq: seq, from: playerID), to: nil)
    }

    private func handle(_ event: TransportEvent, from source: any GameTransport) {
        guard source === transport else { return } // Stale event from a previous connection.
        lastHeard = MonotonicClock.now()
        switch event {
        case .connected:
            break
        case .message(let envelope, _):
            handle(envelope.message)
        case .disconnected(_, let reason):
            connectionLost(reason)
        case .protocolError(_, let error):
            if case .incompatibleVersion = error {
                status = .updateRequired
                stopForGood()
            }
        case .failed(let reason):
            connectionLost(reason)
        }
    }

    private func handle(_ message: Message) {
        switch message {
        case .welcome(let welcome):
            playerID = welcome.playerID
            rejoinToken = welcome.rejoinToken
            roomName = welcome.roomName
            reconnectAttempts = 0
            status = .joined
            // Every join and rejoin; the TV only acts on a change.
            sendOptions()
        case .lobbyState(let state):
            lobby = state
        case .layout(let newLayout):
            layout = newLayout
            onLayout?(newLayout)
            if let haptic = newLayout.hapticOnShow {
                onHaptic?(haptic)
            }
        case .haptic(let haptic):
            if let pattern = haptic.pattern, let onHapticPattern {
                onHapticPattern(pattern)
            } else {
                onHaptic?(haptic.style)
            }
        case .ping(let ping):
            latestRTT = ping.lastRTT
            send(.pong(Pong(id: ping.id, hostTime: ping.hostTime, peerTime: MonotonicClock.now())))
        case .kick(let kick):
            status = kick.reason == .updateRequired ? .updateRequired : .kicked(kick.message)
            stopForGood()
        default:
            break
        }
    }

    private func stopForGood() {
        leftOnPurpose = true
        rejoinToken = nil
        transport?.stop()
        transport = nil
        eventTask?.cancel()
        reconnectTask?.cancel()
        watchdogTask?.cancel()
        watchdogTask = nil
    }

    private func connectionLost(_ reason: String?) {
        transport = nil
        eventTask?.cancel()
        latestRTT = nil
        guard !leftOnPurpose, rejoinToken != nil, reconnectAttempts < Self.maxReconnectAttempts else {
            status = .disconnected(reason)
            return
        }
        reconnectAttempts += 1
        status = .reconnecting(attempt: reconnectAttempts)
        let delay = Duration.seconds(min(8, 1 << (reconnectAttempts - 1))) // 1, 2, 4, 8, 8, 8 s
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.connect()
        }
    }
}
