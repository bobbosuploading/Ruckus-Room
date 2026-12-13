import Foundation
import Observation

/// The TV's authority over the room: joins, rejoins, lobby, VIP, ping/clock sync.
/// Game modules sit on top of this and receive player input through `onInput`.
@MainActor
@Observable
public final class HostSession {
    public enum Status: Equatable, Sendable {
        case idle, starting, listening
        case failed(String)
    }

    /// Room size, raised from 8 in build 13. Games set their own limits in `GameInfo`.
    public static let maxPlayers = 12
    /// How long a disconnected player's slot (and score) is kept. Long enough to answer
    /// a text or take a quick call: iOS drops the connection as soon as the app is left.
    public var disconnectGrace: Duration = .seconds(5 * 60)
    /// 10×/s by default. M0 testing showed an idle iPhone's Wi-Fi naps between sparse pings
    /// (~150 ms at a 2 s interval vs. <10 ms at 100 ms), so steady traffic keeps input instant.
    public var pingInterval: Duration = .milliseconds(100)
    /// A connected phone that sends nothing (not even a pong) for this long is treated as
    /// dropped. A locked iPhone stops answering at once, but its connection can look open to
    /// the TV for much longer, so games would otherwise carry on without noticing.
    public var unresponsiveTimeout: Duration = .seconds(3)
    /// Round trips above this get logged.
    public static let slowRTT: TimeInterval = 0.080

    /// Everyone in the room gets their own color, so 12 players are easy to tell apart. The
    /// color a phone asked for, unless someone else already has it; then the first free one,
    /// trying the eight colors every app version knows before the build-13 ones.
    public static func uniqueColor(_ requested: PlayerColor, among players: [Player], for id: PlayerID) -> PlayerColor {
        let taken = Set(players.filter { $0.id != id }.map(\.color))
        guard taken.contains(requested) else { return requested }
        return PlayerColor.allCases.first { !taken.contains($0) } ?? requested
    }

    public let roomName: String
    public private(set) var status: Status = .idle
    /// In join order.
    public private(set) var players: [Player] = []
    /// Latest round-trip time per player, in seconds.
    public private(set) var rtt: [PlayerID: TimeInterval] = [:]
    /// p50 / p95 / max over the last 60 s, per player (debug overlay).
    public private(set) var rttStats: [PlayerID: RTTStats] = [:]
    /// How each player is connected, e.g. "peer-to-peer (awdl0)" (debug overlay).
    public private(set) var connectionPaths: [PlayerID: String] = [:]
    /// Ping 10×/s (default). Off = every 2 s, kept as a debug comparison.
    public private(set) var isFastPing = true

    /// Input and motion from joined players, for the active game.
    @ObservationIgnored public var onInput: (@MainActor (Envelope, PlayerID) -> Void)?
    /// The layout a player gets on joining or rejoining. Nil: a "look at the TV" message.
    /// The lobby or the running game sets this so late and returning players catch up.
    /// Called after the leader changes hands, so the TV can refresh the leader's controls.
    @ObservationIgnored public var onLeaderChanged: (@MainActor () -> Void)?
    /// Called after a player's options (kid mode, age band) change, so the TV can refresh their screen.
    @ObservationIgnored public var onPlayerOptionsChanged: (@MainActor (PlayerID) -> Void)?
    @ObservationIgnored public var layoutForJoiningPlayer: (@MainActor (Player) -> ControllerLayout)?

    @ObservationIgnored private let transport: any GameTransport
    @ObservationIgnored private var peerToPlayer: [PeerID: PlayerID] = [:]
    @ObservationIgnored private var playerToPeer: [PlayerID: PeerID] = [:]
    @ObservationIgnored private var rejoinTokens: [String: PlayerID] = [:]
    /// Tokens of a phone or browser whose player was taken over by a newer join under the same
    /// name (see `stalePlayer(named:)`). If that old page comes back, it's told to close.
    @ObservationIgnored private var retiredTokens: Set<String> = []
    @ObservationIgnored private var clocks: [PlayerID: ClockSync] = [:]
    @ObservationIgnored private var rttHistories: [PlayerID: RTTHistory] = [:]
    @ObservationIgnored private var lastHeard: [PlayerID: TimeInterval] = [:]
    @ObservationIgnored private var removalTasks: [PlayerID: Task<Void, Never>] = [:]
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var pingTask: Task<Void, Never>?
    @ObservationIgnored private var seq: UInt64 = 0
    @ObservationIgnored private var nextPingID: UInt64 = 0

    public init(transport: any GameTransport, roomName: String) {
        self.transport = transport
        self.roomName = roomName
    }

    public func start() async {
        guard status == .idle else { return }
        status = .starting
        let transport = self.transport
        eventTask = Task { [weak self] in
            for await event in transport.events {
                guard let self else { return }
                self.handle(event)
            }
        }
        do {
            try await transport.start()
            status = .listening
            startPinging()
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    /// Starts listening again after the transport failed, e.g. tvOS suspended the app
    /// (screen saver, sleep) and tore down Bonjour. Safe to call any time: does nothing
    /// unless the session has failed. Players keep their held slots.
    public func resume() async {
        guard case .failed = status else { return }
        status = .starting
        pingTask?.cancel()
        do {
            try await transport.start()
            status = .listening
            startPinging()
        } catch {
            status = .failed(error.localizedDescription)
            // Keep trying: until the TV listens again, every phone sits on "Reconnecting…".
            scheduleResume(after: .seconds(5))
        }
    }

    @ObservationIgnored private var resumeTask: Task<Void, Never>?

    private func scheduleResume(after delay: Duration) {
        resumeTask?.cancel()
        resumeTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.resume()
        }
    }

    public func stop() {
        resumeTask?.cancel()
        pingTask?.cancel()
        eventTask?.cancel()
        removalTasks.values.forEach { $0.cancel() }
        removalTasks = [:]
        transport.stop()
        status = .idle
    }

    /// Switches between the normal 2 s ping and a 100 ms "fast ping" for latency testing.
    /// Clears the collected stats so the two modes aren't mixed.
    public func setFastPing(_ enabled: Bool) {
        isFastPing = enabled
        pingInterval = enabled ? .milliseconds(100) : .seconds(2)
        rttHistories = [:]
        rttStats = [:]
        if status == .listening {
            pingTask?.cancel()
            startPinging()
        }
    }

    // MARK: Sending

    public func send(_ message: Message, to player: PlayerID) {
        guard let peer = playerToPeer[player] else { return }
        seq += 1
        transport.send(Envelope(message: message, seq: seq), to: peer)
    }

    public func sendToAll(_ message: Message) {
        for player in players where player.isConnected {
            send(message, to: player.id)
        }
    }

    public func showLayout(_ layout: ControllerLayout, to player: PlayerID? = nil) {
        if let player {
            send(.layout(layout), to: player)
        } else {
            sendToAll(.layout(layout))
        }
    }

    public func playHaptic(_ style: HapticStyle, for player: PlayerID) {
        send(.haptic(Haptic(style: style)), to: player)
    }

    /// A big-moment buzz. Phones that don't know patterns play its fallback style.
    public func playHapticPattern(_ pattern: HapticPattern, for player: PlayerID) {
        send(.haptic(Haptic(style: pattern.fallbackStyle, pattern: pattern)), to: player)
    }

    public func kick(_ player: PlayerID, reason: KickReason = .removedByHost, message: String = "You were removed from the game.") {
        send(.kick(Kick(reason: reason, message: message)), to: player)
        if let peer = playerToPeer[player] {
            transport.disconnect(peer)
        }
        removePlayer(player)
    }

    /// Replaces every player's score (missing players get 0) and tells the phones.
    public func setScores(_ scores: [PlayerID: Int]) {
        for index in players.indices {
            players[index].score = scores[players[index].id] ?? 0
        }
        broadcastLobby()
    }

    /// Records a finished game: each player's last-game score, added to their running total.
    public func recordFinishedGame(_ scores: [PlayerID: Int]) {
        for index in players.indices {
            let score = scores[players[index].id] ?? 0
            players[index].lastGameScore = score
            players[index].totalScore = (players[index].totalScore ?? 0) + score
        }
        broadcastLobby()
    }

    public func setReady(_ ready: Bool, for player: PlayerID) {
        guard let index = players.firstIndex(where: { $0.id == player }), players[index].isReady != ready else { return }
        players[index].isReady = ready
        broadcastLobby()
    }

    /// Connected players, other than the leader, who haven't tapped "I'm ready!". A game starts
    /// only when this is empty, unless the leader chooses "Start anyway".
    public var playersNotReady: [Player] {
        players.filter { $0.isConnected && !$0.isVIP && !$0.isReady }
    }

    public func clearReady() {
        guard players.contains(where: \.isReady) else { return }
        for index in players.indices { players[index].isReady = false }
        broadcastLobby()
    }

    /// Makes `player` the leader (VIP). Also used by the TV itself.
    public func makeLeader(_ player: PlayerID) {
        guard players.contains(where: { $0.id == player }) else { return }
        for index in players.indices {
            players[index].isVIP = players[index].id == player
        }
        broadcastLobby()
        onLeaderChanged?()
    }

    /// Applies a phone's own options. Unset fields leave the current value alone.
    public func setOptions(_ options: PlayerOptions, for player: PlayerID) {
        guard let index = players.firstIndex(where: { $0.id == player }) else { return }
        var player = players[index]
        if let isKid = options.isKid { player.isKid = isKid }
        // The band wins when both are sent (a build 12+ phone sends both).
        if let band = options.ageBand {
            player.ageBand = band
            player.isKid = band.isKid
        }
        guard player != players[index] else { return }
        players[index] = player
        broadcastLobby()
        onPlayerOptionsChanged?(player.id)
    }

    /// Converts a phone timestamp to host time using that phone's clock offset.
    /// Use this, not arrival order, to judge buzz-ins and reaction games.
    public func hostTime(of envelope: Envelope, from player: PlayerID) -> TimeInterval? {
        clocks[player]?.hostTime(forPeerTime: envelope.t)
    }

    // MARK: Events

    private func handle(_ event: TransportEvent) {
        switch event {
        case .connected:
            break // Wait for `hello`.
        case .message(let envelope, let peer):
            handle(envelope, from: peer)
        case .disconnected(let peer, _):
            handleDisconnect(peer)
        case .protocolError(let peer, let error):
            if case .incompatibleVersion = error {
                // Kick's shape never changes, so even a mismatched phone can show this.
                seq += 1
                let kick = Kick(reason: .updateRequired, message: "Update Ruckus Room on your phone to join this TV.")
                transport.send(Envelope(message: .kick(kick), seq: seq), to: peer)
                transport.disconnect(peer)
            } else {
                print("[HostSession] Protocol error from \(peer): \(error)")
            }
        case .failed(let reason):
            pingTask?.cancel()
            status = .failed(reason)
            // Retry on our own (every few seconds until it works); the TV app also calls
            // `resume()` when it becomes active.
            scheduleResume(after: .seconds(2))
        }
    }

    private func handle(_ envelope: Envelope, from peer: PeerID) {
        if case .hello(let hello) = envelope.message {
            handleHello(hello, from: peer)
            return
        }
        guard let player = peerToPlayer[peer] else { return } // Must say hello first.
        lastHeard[player] = MonotonicClock.now()
        switch envelope.message {
        case .pong(let pong):
            var clock = clocks[player] ?? ClockSync(windowSize: 50) // ~5 s of samples at 10×/s
            clock.record(hostSend: pong.hostTime, peerTime: pong.peerTime, hostReceive: MonotonicClock.now())
            clocks[player] = clock
            if let latest = clock.latestRTT {
                rtt[player] = latest
                var history = rttHistories[player] ?? RTTHistory()
                history.add(latest)
                rttHistories[player] = history
                rttStats[player] = history.stats
                if latest > Self.slowRTT {
                    print("[HostSession] Slow round trip for \(player): \(Int(latest * 1000)) ms")
                }
            }
        case .bye:
            transport.disconnect(peer)
            removePlayer(player)
        case .input, .motion:
            onInput?(envelope, player)
        case .setLeader(let request):
            // Only the current leader can hand the role on.
            guard players.first(where: { $0.id == player })?.isVIP == true, request.playerID != player else { return }
            makeLeader(request.playerID)
        case .playerOptions(let options):
            setOptions(options, for: player)
        case .removePlayer(let request):
            // Only the leader can remove someone, and not themselves (they can just leave).
            guard let leader = players.first(where: { $0.id == player }), leader.isVIP,
                  request.playerID != player,
                  players.contains(where: { $0.id == request.playerID }) else { return }
            kick(request.playerID, message: "\(leader.name) removed you from the game.")
        default:
            break
        }
    }

    /// Two names are the same player's when they match ignoring case and spaces at the ends.
    static func sameName(_ a: String, _ b: String) -> Bool {
        let trim = { (name: String) in name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return trim(a) == trim(b)
    }

    /// A disconnected player with this name, if any: most likely the same person coming back on
    /// another device. The usual case is an iPhone guest who joined in the browser, then
    /// installed the app; the browser tab goes quiet when they leave it, so it shows as
    /// disconnected by the time the app joins. A connected player with the same name is left
    /// alone (two people can share a name); the leader or the TV can remove a duplicate.
    func stalePlayer(named name: String) -> Player? {
        players.first { !$0.isConnected && Self.sameName($0.name, name) }
    }

    private func handleHello(_ hello: Hello, from peer: PeerID) {
        let playerID: PlayerID
        let token: String

        if let oldToken = hello.rejoinToken, retiredTokens.contains(oldToken) {
            // This page's player now plays on another device. Kick clears its saved token, so
            // "Join again" there makes a fresh player if they really want two.
            seq += 1
            let kick = Kick(reason: .removedByHost, message: "You're playing on another device now, so this one was signed out. You can close it.")
            transport.send(Envelope(message: .kick(kick), seq: seq), to: peer)
            transport.disconnect(peer)
            retiredTokens.remove(oldToken)
            return
        }

        if hello.rejoinToken.flatMap({ rejoinTokens[$0] }) == nil,
           let stale = stalePlayer(named: hello.name),
           let index = players.firstIndex(where: { $0.id == stale.id }) {
            // Same name, new device: take over the stale slot (score, leader role and all)
            // instead of adding a second copy. The old device's token stops working.
            playerID = stale.id
            for (oldToken, owner) in rejoinTokens where owner == playerID {
                rejoinTokens[oldToken] = nil
                retiredTokens.insert(oldToken)
            }
            token = UUID().uuidString
            rejoinTokens[token] = playerID
            removalTasks.removeValue(forKey: playerID)?.cancel()
            if let oldPeer = playerToPeer[playerID], oldPeer != peer {
                peerToPlayer[oldPeer] = nil
                transport.disconnect(oldPeer)
            }
            players[index].isConnected = true
            players[index].name = hello.name
            players[index].color = Self.uniqueColor(hello.color, among: players, for: playerID)
            // Options (kid mode, age band) come from the new device after `welcome`.
        } else if let existingToken = hello.rejoinToken,
           let existing = rejoinTokens[existingToken],
           let index = players.firstIndex(where: { $0.id == existing }) {
            // Rejoin: same player, same score.
            playerID = existing
            token = existingToken
            removalTasks.removeValue(forKey: playerID)?.cancel()
            if let oldPeer = playerToPeer[playerID], oldPeer != peer {
                peerToPlayer[oldPeer] = nil
                transport.disconnect(oldPeer)
            }
            players[index].isConnected = true
            players[index].name = hello.name
            players[index].color = Self.uniqueColor(hello.color, among: players, for: playerID)
        } else {
            guard players.count < Self.maxPlayers else {
                seq += 1
                let kick = Kick(reason: .roomFull, message: "This game is full.")
                transport.send(Envelope(message: .kick(kick), seq: seq), to: peer)
                transport.disconnect(peer)
                return
            }
            playerID = .random()
            token = UUID().uuidString
            rejoinTokens[token] = playerID
            let isFirst = !players.contains(where: \.isVIP)
            let color = Self.uniqueColor(hello.color, among: players, for: playerID)
            players.append(Player(id: playerID, name: hello.name, color: color, isVIP: isFirst))
        }

        peerToPlayer[peer] = playerID
        playerToPeer[playerID] = peer
        lastHeard[playerID] = MonotonicClock.now()
        // A rejoining phone may have a new clock (a reloaded browser page starts over), so old
        // samples would skew its offset. Fresh samples arrive within a ping or two.
        clocks[playerID] = nil
        send(.welcome(Welcome(playerID: playerID, rejoinToken: token, roomName: roomName)), to: playerID)
        broadcastLobby()
        // Until a game or the lobby says otherwise, phones just point at the TV.
        let layout = players.first(where: { $0.id == playerID }).flatMap { layoutForJoiningPlayer?($0) }
            ?? ControllerLayout(content: .waiting(.init(message: "You're in! Look at the TV.")))
        showLayout(layout, to: playerID)
    }

    private func handleDisconnect(_ peer: PeerID) {
        guard let playerID = peerToPlayer.removeValue(forKey: peer) else { return }
        if playerToPeer[playerID] == peer {
            playerToPeer[playerID] = nil
        }
        guard let index = players.firstIndex(where: { $0.id == playerID }) else { return }
        players[index].isConnected = false
        rtt[playerID] = nil
        connectionPaths[playerID] = nil
        broadcastLobby()

        let grace = disconnectGrace
        removalTasks[playerID] = Task { [weak self] in
            try? await Task.sleep(for: grace)
            guard !Task.isCancelled, let self else { return }
            self.removePlayer(playerID)
        }
    }

    private func removePlayer(_ playerID: PlayerID) {
        removalTasks.removeValue(forKey: playerID)?.cancel()
        let wasVIP = players.first(where: { $0.id == playerID })?.isVIP ?? false
        players.removeAll { $0.id == playerID }
        rejoinTokens = rejoinTokens.filter { $0.value != playerID }
        clocks[playerID] = nil
        lastHeard[playerID] = nil
        rtt[playerID] = nil
        rttHistories[playerID] = nil
        rttStats[playerID] = nil
        connectionPaths[playerID] = nil
        if let peer = playerToPeer.removeValue(forKey: playerID) {
            peerToPlayer[peer] = nil
        }
        if wasVIP, let next = players.firstIndex(where: \.isConnected) ?? players.indices.first {
            players[next].isVIP = true
        }
        broadcastLobby()
        if wasVIP { onLeaderChanged?() }
    }

    private func broadcastLobby() {
        sendToAll(.lobbyState(LobbyState(players: players)))
    }

    // MARK: Ping

    private func dropUnresponsivePlayers() {
        let now = MonotonicClock.now()
        // Never stricter than three missed pings, so the slow 2 s ping mode doesn't drop anyone.
        let limit = max(unresponsiveTimeout.seconds, 3 * pingInterval.seconds)
        for player in players where player.isConnected {
            guard let heard = lastHeard[player.id], now - heard > limit,
                  let peer = playerToPeer[player.id] else { continue }
            print("[HostSession] No reply from \(player.name) for \(Int(now - heard)) s: treating as dropped")
            transport.disconnect(peer)
            handleDisconnect(peer)
        }
    }

    private func startPinging() {
        let interval = pingInterval
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.sendPings()
                try? await Task.sleep(for: interval)
            }
        }
    }

    private func sendPings() {
        dropUnresponsivePlayers()
        for player in players where player.isConnected {
            if let peer = playerToPeer[player.id], let path = transport.pathSummary(for: peer),
               connectionPaths[player.id] != path {
                connectionPaths[player.id] = path
            }
            nextPingID += 1
            let ping = Ping(id: nextPingID, hostTime: MonotonicClock.now(), lastRTT: clocks[player.id]?.latestRTT)
            send(.ping(ping), to: player.id)
        }
    }
}

extension Duration {
    /// This duration in seconds, as a `TimeInterval`.
    var seconds: TimeInterval {
        let parts = components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}
