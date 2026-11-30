import Foundation

/// In-memory transport for unit tests and (later) bot players. Every envelope is
/// round-tripped through the real JSON codec, so encoding bugs still show up.
///
///     let hub = LoopbackHub()
///     let host = HostSession(transport: hub.makeHost(), roomName: "Test")
///     let phone = ControllerSession(..., makeTransport: { hub.makeClient() })
public final class LoopbackHub: @unchecked Sendable {
    private let lock = NSLock()
    private var host: LoopbackHostTransport?
    private var clients: [PeerID: LoopbackClientTransport] = [:]

    public init() {}

    public func makeHost() -> LoopbackHostTransport {
        let transport = LoopbackHostTransport(hub: self)
        lock.withLock { host = transport }
        return transport
    }

    public func makeClient() -> LoopbackClientTransport {
        LoopbackClientTransport(hub: self)
    }

    fileprivate func register(_ client: LoopbackClientTransport) -> LoopbackHostTransport? {
        lock.withLock {
            clients[client.id] = client
            return host
        }
    }

    fileprivate func unregister(_ id: PeerID) -> LoopbackClientTransport? {
        lock.withLock { clients.removeValue(forKey: id) }
    }

    fileprivate func client(_ id: PeerID) -> LoopbackClientTransport? {
        lock.withLock { clients[id] }
    }

    fileprivate func allClients() -> [LoopbackClientTransport] {
        lock.withLock { Array(clients.values) }
    }

    fileprivate func currentHost() -> LoopbackHostTransport? {
        lock.withLock { host }
    }
}

private func wireCopy(_ envelope: Envelope) -> Envelope? {
    do {
        let frame = FrameCodec.encode(try MessageCodec.encode(envelope))
        var decoder = FrameDecoder()
        guard let payload = try decoder.append(frame).first else { return nil }
        return try MessageCodec.decode(payload)
    } catch {
        assertionFailure("Loopback wire round-trip failed: \(error)")
        return nil
    }
}

public final class LoopbackHostTransport: GameTransport, @unchecked Sendable {
    public let events: AsyncStream<TransportEvent>
    fileprivate let continuation: AsyncStream<TransportEvent>.Continuation
    private weak var hub: LoopbackHub?

    fileprivate init(hub: LoopbackHub) {
        self.hub = hub
        let (stream, continuation) = AsyncStream.makeStream(of: TransportEvent.self)
        self.events = stream
        self.continuation = continuation
    }

    private let lock = NSLock()
    private var _startCount = 0
    /// How many times `start()` was called (tests check restarts).
    public var startCount: Int { lock.withLock { _startCount } }

    public func start() async throws {
        lock.withLock { _startCount += 1 }
    }

    /// Simulates the listener failing, e.g. tvOS suspending the app.
    public func simulateFailure(_ reason: String = "Simulated failure") {
        continuation.yield(.failed(reason))
    }

    public func send(_ envelope: Envelope, to peer: PeerID?) {
        guard let hub, let copy = wireCopy(envelope) else { return }
        let targets: [LoopbackClientTransport]
        if let peer {
            targets = hub.client(peer).map { [$0] } ?? []
        } else {
            targets = hub.allClients()
        }
        for client in targets {
            client.continuation.yield(.message(copy, from: .host))
        }
    }

    public func disconnect(_ peer: PeerID) {
        guard let client = hub?.unregister(peer) else { return }
        client.continuation.yield(.disconnected(.host, reason: "Removed by host"))
        continuation.yield(.disconnected(peer, reason: "Removed by host"))
    }

    public func stop() {
        for client in hub?.allClients() ?? [] {
            disconnect(client.id)
        }
        continuation.finish()
    }
}

public final class LoopbackClientTransport: GameTransport, @unchecked Sendable {
    public let id = PeerID()
    public let events: AsyncStream<TransportEvent>
    fileprivate let continuation: AsyncStream<TransportEvent>.Continuation
    private weak var hub: LoopbackHub?

    fileprivate init(hub: LoopbackHub) {
        self.hub = hub
        let (stream, continuation) = AsyncStream.makeStream(of: TransportEvent.self)
        self.events = stream
        self.continuation = continuation
    }

    public func start() async throws {
        guard let host = hub?.register(self) else { throw TransportError.noHost }
        host.continuation.yield(.connected(id))
        continuation.yield(.connected(.host))
    }

    private let muteLock = NSLock()
    private var _isMuted = false
    /// Simulates a locked phone: the connection stays open but nothing is sent.
    public var isMuted: Bool {
        get { muteLock.withLock { _isMuted } }
        set { muteLock.withLock { _isMuted = newValue } }
    }

    public func send(_ envelope: Envelope, to peer: PeerID?) {
        guard !isMuted, let copy = wireCopy(envelope) else { return }
        hub?.currentHost()?.continuation.yield(.message(copy, from: id))
    }

    public func disconnect(_ peer: PeerID) {
        stop()
    }

    /// Simulates the connection dropping (screen lock, Wi-Fi blip) or leaving.
    public func stop() {
        guard hub?.unregister(id) != nil else { return }
        hub?.currentHost()?.continuation.yield(.disconnected(id, reason: nil))
        continuation.yield(.disconnected(.host, reason: nil))
    }
}
