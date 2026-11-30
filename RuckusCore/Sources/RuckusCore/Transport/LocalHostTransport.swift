#if canImport(Network)
@preconcurrency import Network
import Foundation

/// TV side of the local transport: advertises `_ruckusroom._tcp` over Bonjour (including
/// peer-to-peer Wi-Fi) and accepts controller connections.
public final class LocalHostTransport: GameTransport, @unchecked Sendable {
    public let events: AsyncStream<TransportEvent>
    private let continuation: AsyncStream<TransportEvent>.Continuation
    private let queue = DispatchQueue(label: "com.ruckusroom.host-transport")
    private let serviceName: String

    // Confined to `queue` once started.
    private var listener: NWListener?
    private var connections: [PeerID: FramedConnection] = [:]

    /// `serviceName` is what phones see in their list of nearby TVs.
    public init(serviceName: String) {
        self.serviceName = serviceName
        let (stream, continuation) = AsyncStream.makeStream(of: TransportEvent.self)
        self.events = stream
        self.continuation = continuation
    }

    public func start() async throws {
        let listener = try NWListener(using: .ruckusReliable())
        listener.service = NWListener.Service(name: serviceName, type: RuckusService.tcpType)
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        queue.sync {
            // On a restart, drop the listener that failed while the app was suspended.
            self.listener?.cancel()
            self.listener = listener
        }

        let once = OnceFlag()
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, any Error>) in
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    if once.fire() { ready.resume() }
                case .failed(let error):
                    if once.fire() {
                        ready.resume(throwing: error)
                    } else {
                        self?.continuation.yield(.failed(error.localizedDescription))
                    }
                case .waiting(let error):
                    // Typically: Local Network permission denied, or no usable interface.
                    self?.continuation.yield(.failed("Waiting for network: \(error.localizedDescription)"))
                case .cancelled:
                    if once.fire() { ready.resume(throwing: CancellationError()) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    public func send(_ envelope: Envelope, to peer: PeerID?) {
        let frame: Data
        do {
            frame = FrameCodec.encode(try MessageCodec.encode(envelope))
        } catch {
            assertionFailure("Failed to encode \(envelope.type): \(error)")
            return
        }
        queue.async {
            if let peer {
                self.connections[peer]?.send(frame)
            } else {
                for connection in self.connections.values {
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
            self.listener?.cancel()
            self.listener = nil
            for connection in self.connections.values {
                connection.cancel()
            }
        }
    }

    // MARK: Queue-confined

    private func accept(_ nwConnection: NWConnection) {
        let connection = FramedConnection(
            id: PeerID(),
            connection: nwConnection,
            queue: queue,
            onReady: { [weak self] id in
                self?.continuation.yield(.connected(id))
            },
            onEvent: { [weak self] event in
                self?.continuation.yield(event)
            },
            onClose: { [weak self] id, reason in
                guard let self else { return }
                self.connections[id] = nil
                self.continuation.yield(.disconnected(id, reason: reason))
            }
        )
        connections[connection.id] = connection
        connection.start()
    }
}
#endif
