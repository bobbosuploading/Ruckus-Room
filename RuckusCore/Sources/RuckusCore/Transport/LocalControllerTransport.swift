#if canImport(Network)
@preconcurrency import Network
import Foundation

/// Phone side of the local transport: one TCP connection to a TV found by `HostBrowser`.
/// Create a fresh instance for each (re)connect attempt.
public final class LocalControllerTransport: GameTransport, @unchecked Sendable {
    public let events: AsyncStream<TransportEvent>
    private let continuation: AsyncStream<TransportEvent>.Continuation
    private let endpoint: NWEndpoint
    private let queue = DispatchQueue(label: "com.ruckusroom.controller-transport")
    private var connection: FramedConnection?

    public init(endpoint: NWEndpoint) {
        self.endpoint = endpoint
        let (stream, continuation) = AsyncStream.makeStream(of: TransportEvent.self)
        self.events = stream
        self.continuation = continuation
    }

    public func start() async throws {
        let once = OnceFlag()
        let nwConnection = NWConnection(to: endpoint, using: .ruckusReliable())
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, any Error>) in
            let connection = FramedConnection(
                id: .host,
                connection: nwConnection,
                queue: queue,
                onReady: { [weak self] id in
                    self?.continuation.yield(.connected(id))
                    if once.fire() { ready.resume() }
                },
                onEvent: { [weak self] event in
                    self?.continuation.yield(event)
                },
                onClose: { [weak self] id, reason in
                    if once.fire() {
                        // Never became ready: report as a failed start, not a disconnect.
                        ready.resume(throwing: TransportError.connectionFailed(reason ?? "Connection closed"))
                    } else {
                        self?.continuation.yield(.disconnected(id, reason: reason))
                    }
                }
            )
            self.connection = connection
            connection.start()
        }
    }

    public func send(_ envelope: Envelope, to peer: PeerID?) {
        do {
            connection?.send(FrameCodec.encode(try MessageCodec.encode(envelope)))
        } catch {
            assertionFailure("Failed to encode \(envelope.type): \(error)")
        }
    }

    public func disconnect(_ peer: PeerID) {
        stop()
    }

    public func stop() {
        connection?.cancel()
    }
}
#endif
