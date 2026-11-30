import Foundation

/// Host transport that merges several others into one, e.g. the real network transport plus
/// a loopback hub for bot players. Sends go to whichever transport a peer arrived on.
public final class CompositeHostTransport: GameTransport, @unchecked Sendable {
    public let events: AsyncStream<TransportEvent>
    private let continuation: AsyncStream<TransportEvent>.Continuation
    private let children: [any GameTransport]
    private let lock = NSLock()
    private var owners: [PeerID: Int] = [:]
    private var forwarders: [Task<Void, Never>] = []

    public init(_ children: [any GameTransport]) {
        self.children = children
        let (stream, continuation) = AsyncStream.makeStream(of: TransportEvent.self)
        events = stream
        self.continuation = continuation
        forwarders = children.enumerated().map { index, child in
            Task { [weak self] in
                for await event in child.events {
                    self?.forward(event, from: index)
                }
            }
        }
    }

    deinit {
        forwarders.forEach { $0.cancel() }
    }

    private func forward(_ event: TransportEvent, from index: Int) {
        switch event {
        case .connected(let peer), .message(_, let peer), .protocolError(let peer, _):
            lock.withLock { owners[peer] = index }
        case .disconnected(let peer, _):
            lock.withLock { owners[peer] = nil }
        case .failed:
            break
        }
        continuation.yield(event)
    }

    private func owner(of peer: PeerID) -> (any GameTransport)? {
        lock.withLock { owners[peer] }.map { children[$0] }
    }

    public func start() async throws {
        for child in children {
            try await child.start()
        }
    }

    public func send(_ envelope: Envelope, to peer: PeerID?) {
        if let peer {
            owner(of: peer)?.send(envelope, to: peer)
        } else {
            children.forEach { $0.send(envelope, to: nil) }
        }
    }

    public func disconnect(_ peer: PeerID) {
        owner(of: peer)?.disconnect(peer)
    }

    public func stop() {
        children.forEach { $0.stop() }
    }

    public func pathSummary(for peer: PeerID) -> String? {
        guard let child = owner(of: peer) else { return nil }
        return child.pathSummary(for: peer) ?? (child is LoopbackHostTransport ? "bot (in the TV)" : nil)
    }
}
