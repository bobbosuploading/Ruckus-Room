#if canImport(Network)
@preconcurrency import Network
import Foundation
import Darwin

/// TV side of the browser controller: a tiny HTTP server on the local network that serves
/// the controller page, then upgrades each phone to a WebSocket carrying the same JSON
/// envelopes the app uses (one per text message). Plugs into `CompositeHostTransport` next
/// to `LocalHostTransport`, so `HostSession` and the games can't tell browsers from apps.
///
/// Browsers must be on the same Wi-Fi as the TV (no peer-to-peer, unlike the iPhone app).
public final class WebHostTransport: GameTransport, @unchecked Sendable {
    public let events: AsyncStream<TransportEvent>
    private let continuation: AsyncStream<TransportEvent>.Continuation
    private let queue = DispatchQueue(label: "com.ruckusroom.web-transport")
    private let preferredPort: UInt16
    private let page: Data?

    /// Plenty for 12 players plus page loads, while keeping a misbehaving device in check.
    private static let maxConnections = 64

    // Confined to `queue`.
    private var listener: NWListener?
    private var connections: [PeerID: WebConnection] = [:]
    private var isStopped = false

    public init(config: WebController.Config, preferredPort: UInt16 = WebController.preferredPort) {
        self.preferredPort = preferredPort
        self.page = WebController.page(config: config)
        let (stream, continuation) = AsyncStream.makeStream(of: TransportEvent.self)
        self.events = stream
        self.continuation = continuation
        if page == nil {
            print("[WebHostTransport] controller.html is missing from the build")
        }
    }

    /// The address phones open, e.g. `http://192.168.1.23:8080/`. Nil until listening, or
    /// while the TV has no IPv4 address on a local network.
    public var joinURL: URL? {
        guard let port = queue.sync(execute: { listener?.port?.rawValue }),
              let address = LocalAddress.ipv4() else { return nil }
        return URL(string: "http://\(address):\(port)/")
    }

    /// Never throws: if the browser server can't start, the app controller still works and
    /// the lobby falls back to the app invite.
    public func start() async throws {
        queue.sync { isStopped = false }
        do {
            try await startListener(port: preferredPort)
        } catch {
            print("[WebHostTransport] Port \(preferredPort) unavailable (\(error)); trying any port")
            do {
                try await startListener(port: nil)
            } catch {
                print("[WebHostTransport] Couldn't start: \(error)")
            }
        }
    }

    public func send(_ envelope: Envelope, to peer: PeerID?) {
        let frame: Data
        do {
            frame = WebSocket.textFrame(try MessageCodec.encode(envelope))
        } catch {
            assertionFailure("Failed to encode \(envelope.type): \(error)")
            return
        }
        queue.async {
            if let peer {
                self.connections[peer]?.send(frame)
            } else {
                for connection in self.connections.values where connection.isWebSocket {
                    connection.send(frame)
                }
            }
        }
    }

    public func disconnect(_ peer: PeerID) {
        queue.async {
            self.connections[peer]?.cancel()
        }
    }

    public func pathSummary(for peer: PeerID) -> String? {
        queue.sync { connections[peer]?.pathSummary }
    }

    public func stop() {
        queue.async {
            self.isStopped = true
            self.listener?.cancel()
            self.listener = nil
            for connection in self.connections.values {
                connection.cancel()
            }
        }
    }

    // MARK: Listener

    private func startListener(port: UInt16?) async throws {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        let parameters = NWParameters(tls: nil, tcp: tcp)
        // So a restart after tvOS suspends the app can take the same port again.
        parameters.allowLocalEndpointReuse = true

        let listener: NWListener
        if let port, let nwPort = NWEndpoint.Port(rawValue: port) {
            listener = try NWListener(using: parameters, on: nwPort)
        } else {
            listener = try NWListener(using: parameters)
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        queue.sync {
            self.listener?.cancel()
            self.listener = listener
        }

        let once = OnceFlag()
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, any Error>) in
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                switch state {
                case .ready:
                    if once.fire() { ready.resume() }
                case .failed(let error):
                    listener?.cancel()
                    if once.fire() {
                        ready.resume(throwing: error)
                    } else if let listener {
                        print("[WebHostTransport] Listener failed: \(error); restarting")
                        self?.scheduleRestart(after: listener)
                    }
                case .cancelled:
                    if once.fire() { ready.resume(throwing: CancellationError()) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    /// Queue-confined. Brings the server back after a failure (e.g. the app was suspended),
    /// unless it was stopped or already replaced.
    private func scheduleRestart(after failed: NWListener) {
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, !self.isStopped, self.listener === failed else { return }
            Task { try? await self.start() }
        }
    }

    // MARK: Queue-confined

    private func accept(_ nwConnection: NWConnection) {
        guard connections.count < Self.maxConnections else {
            nwConnection.cancel()
            return
        }
        let connection = WebConnection(
            id: PeerID(),
            connection: nwConnection,
            queue: queue,
            page: page,
            onUpgrade: { [weak self] id in
                self?.continuation.yield(.connected(id))
            },
            onEvent: { [weak self] event in
                self?.continuation.yield(event)
            },
            onClose: { [weak self] id, reason, wasWebSocket in
                guard let self else { return }
                self.connections[id] = nil
                if wasWebSocket {
                    self.continuation.yield(.disconnected(id, reason: reason))
                }
            }
        )
        connections[connection.id] = connection
        connection.start()
    }
}

/// One browser connection: an HTTP request for the page, or a WebSocket after the upgrade.
/// All mutable state is confined to `queue`.
final class WebConnection: @unchecked Sendable {
    let id: PeerID
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let page: Data?
    private var head: [UInt8] = []
    private var decoder = WebSocketDecoder()
    private(set) var isWebSocket = false
    private var isClosed = false

    private let onUpgrade: @Sendable (PeerID) -> Void
    private let onEvent: @Sendable (TransportEvent) -> Void
    private let onClose: @Sendable (PeerID, String?, Bool) -> Void

    /// A connection that hasn't finished its request by then is dropped.
    private static let requestTimeout: TimeInterval = 10

    init(
        id: PeerID,
        connection: NWConnection,
        queue: DispatchQueue,
        page: Data?,
        onUpgrade: @escaping @Sendable (PeerID) -> Void,
        onEvent: @escaping @Sendable (TransportEvent) -> Void,
        onClose: @escaping @Sendable (PeerID, String?, Bool) -> Void
    ) {
        self.id = id
        self.connection = connection
        self.queue = queue
        self.page = page
        self.onUpgrade = onUpgrade
        self.onEvent = onEvent
        self.onClose = onClose
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed(let error), .waiting(let error):
                self?.close(reason: error.localizedDescription)
            case .cancelled:
                self?.close(reason: nil)
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveNext()
        queue.asyncAfter(deadline: .now() + Self.requestTimeout) { [weak self] in
            guard let self, !self.isWebSocket else { return }
            self.close(reason: "Request timed out")
        }
    }

    /// Thread-safe; NWConnection queues sends in order.
    func send(_ frame: Data) {
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            if let error {
                self?.close(reason: error.localizedDescription)
            }
        })
    }

    var pathSummary: String {
        guard let path = connection.currentPath else { return "browser" }
        if path.usesInterfaceType(.wifi) { return "browser (Wi-Fi)" }
        if path.usesInterfaceType(.wiredEthernet) { return "browser (Ethernet)" }
        return "browser (\(path.availableInterfaces.first?.name ?? "network"))"
    }

    /// Thread-safe graceful close.
    func cancel() {
        queue.async {
            if self.isWebSocket, !self.isClosed {
                self.sendThenClose(WebSocket.closeFrame(), reason: nil)
            } else {
                self.close(reason: nil)
            }
        }
    }

    // MARK: Queue-confined

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] content, _, isComplete, error in
            guard let self, !self.isClosed else { return }
            if let content, !content.isEmpty {
                do {
                    if self.isWebSocket {
                        try self.handleSocketBytes(content)
                    } else {
                        try self.handleHTTPBytes(content)
                    }
                } catch {
                    self.close(reason: "Bad data: \(error)")
                    return
                }
            }
            if self.isClosed { return }
            if let error {
                self.close(reason: error.localizedDescription)
                return
            }
            if isComplete {
                self.close(reason: "Connection closed")
                return
            }
            self.receiveNext()
        }
    }

    private func handleHTTPBytes(_ bytes: Data) throws {
        head.append(contentsOf: bytes)
        guard let parsed = try HTTPRequest.parse(head) else { return }
        let request = parsed.request
        let leftover = Data(head[parsed.headLength...])
        head = []

        if request.path == WebController.socketPath, request.isWebSocketUpgrade {
            send(WebSocket.handshakeResponse(for: request))
            isWebSocket = true
            onUpgrade(id)
            if !leftover.isEmpty {
                try handleSocketBytes(leftover)
            }
            return
        }

        let response: Data
        switch (request.method, request.path) {
        case ("GET", "/"), ("GET", "/index.html"), ("GET", "/join"):
            if let page {
                response = HTTPResponse.make(status: 200, reason: "OK", contentType: "text/html; charset=utf-8", body: page)
            } else {
                response = HTTPResponse.make(status: 500, reason: "Internal Server Error", contentType: "text/plain", body: Data("The controller page is missing from this build.".utf8))
            }
        case ("GET", "/favicon.ico"):
            response = HTTPResponse.make(status: 204, reason: "No Content")
        default:
            response = HTTPResponse.make(status: 404, reason: "Not Found", contentType: "text/plain", body: Data("Not found".utf8))
        }
        sendThenClose(response, reason: nil)
    }

    private func handleSocketBytes(_ bytes: Data) throws {
        for event in try decoder.append(bytes) {
            switch event {
            case .text(let data):
                do {
                    let envelope = try MessageCodec.decode(data)
                    onEvent(.message(envelope, from: id))
                } catch let error as ProtocolError {
                    onEvent(.protocolError(id, error))
                } catch {
                    onEvent(.protocolError(id, .malformed(String(describing: error))))
                }
            case .binary:
                break
            case .ping(let payload):
                send(WebSocket.encodeFrame(.pong, payload: payload))
            case .pong:
                break
            case .close:
                sendThenClose(WebSocket.closeFrame(), reason: "Browser closed the connection")
                return
            }
        }
    }

    /// Sends a last message, then closes once it's out.
    private func sendThenClose(_ data: Data, reason: String?) {
        // Completions arrive on the connection's queue, which is `queue`.
        connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            self?.close(reason: reason)
        })
    }

    private func close(reason: String?) {
        guard !isClosed else { return }
        isClosed = true
        connection.stateUpdateHandler = nil
        connection.cancel()
        onClose(id, reason, isWebSocket)
    }
}

/// The TV's own IPv4 address on the local network, for the join link and QR code.
public enum LocalAddress {
    public static func ipv4() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }

        var candidates: [(interface: String, address: String)] = []
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(bitPattern: entry.pointee.ifa_flags)
            guard let address = entry.pointee.ifa_addr,
                  address.pointee.sa_family == sa_family_t(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = host.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            let interface = String(cString: entry.pointee.ifa_name)
            candidates.append((interface, text))
        }
        return pick(from: candidates)
    }

    /// Prefers Ethernet/Wi-Fi (`en*`) with a private address; skips link-local (169.254.x.x)
    /// and tunnels, which phones can't reach.
    static func pick(from candidates: [(interface: String, address: String)]) -> String? {
        let usable = candidates.filter { !$0.address.hasPrefix("169.254.") && !$0.address.hasPrefix("127.") }
        func score(_ candidate: (interface: String, address: String)) -> Int {
            var score = 0
            if candidate.interface.hasPrefix("en") { score += 10 }
            if isPrivate(candidate.address) { score += 5 }
            let tunnels = ["utun", "ipsec", "awdl", "llw", "bridge", "ap"]
            if tunnels.contains(where: { candidate.interface.hasPrefix($0) }) { score -= 20 }
            return score
        }
        return usable.enumerated()
            .max { lhs, rhs in
                let (a, b) = (score(lhs.element), score(rhs.element))
                return a != b ? a < b : lhs.offset > rhs.offset // ties: the first listed wins
            }?
            .element.address
    }

    static func isPrivate(_ address: String) -> Bool {
        let parts = address.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 10
            || (parts[0] == 172 && (16 ... 31).contains(parts[1]))
            || (parts[0] == 192 && parts[1] == 168)
    }
}
#endif
