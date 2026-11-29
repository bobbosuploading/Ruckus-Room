import Foundation

/// Identifies one connection at the transport level. The host session maps it to a
/// `PlayerID` after `hello`; a reconnecting player gets a new PeerID but keeps their PlayerID.
public struct PeerID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init() {
        rawValue = UUID().uuidString
    }

    private init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// What a controller calls the host it's connected to.
    public static let host = PeerID(rawValue: "host")

    public var description: String { rawValue }
}

public enum TransportEvent: Sendable {
    case connected(PeerID)
    case disconnected(PeerID, reason: String?)
    case message(Envelope, from: PeerID)
    /// A frame arrived but couldn't be decoded (e.g. a phone on a newer protocol version).
    case protocolError(PeerID, ProtocolError)
    /// The transport itself stopped working (listener failed, permission denied).
    case failed(String)
}

public enum TransportError: Error, Sendable, Equatable {
    case connectionFailed(String)
    case noHost
}

/// All game code talks to this, never to sockets, so Local / Relay / Loopback are swappable.
///
/// `send` and `disconnect` are synchronous on purpose: they enqueue onto the transport's
/// serial queue, so messages always go out in the order the session sent them.
/// `events` is single-consumer: only the owning session should iterate it.
public protocol GameTransport: AnyObject, Sendable {
    var events: AsyncStream<TransportEvent> { get }
    /// `peer == nil` broadcasts to every connection (host side). Controllers ignore `peer`.
    func send(_ envelope: Envelope, to peer: PeerID?)
    /// Host: drop one connection. Controller: same as `stop()`.
    func disconnect(_ peer: PeerID)
    func start() async throws
    func stop()
    /// Debug info about how a peer is connected (e.g. "peer-to-peer (awdl0)"), if known.
    func pathSummary(for peer: PeerID) -> String?
}

extension GameTransport {
    public func pathSummary(for peer: PeerID) -> String? { nil }
}
