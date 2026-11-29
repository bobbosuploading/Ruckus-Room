#if canImport(Network)
@preconcurrency import Network
import Foundation

public enum RuckusService {
    /// Bonjour type the TV advertises. Must match NSBonjourServices in both Info.plists.
    public static let tcpType = "_ruckusroom._tcp"
    /// Reserved for the Milestone 3 fast channel.
    public static let udpType = "_ruckusroom._udp"
}

extension NWParameters {
    /// TCP for the reliable channel: Nagle off for low latency, and peer-to-peer Wi-Fi
    /// allowed so phones can join without being on the TV's network.
    static func ruckusReliable() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.connectionTimeout = 8
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = true
        return parameters
    }
}

/// One framed TCP connection. All mutable state is confined to `queue`.
final class FramedConnection: @unchecked Sendable {
    let id: PeerID
    private let connection: NWConnection
    private let queue: DispatchQueue
    private var decoder = FrameDecoder()
    private var isClosed = false

    private let onReady: @Sendable (PeerID) -> Void
    private let onEvent: @Sendable (TransportEvent) -> Void
    private let onClose: @Sendable (PeerID, String?) -> Void

    init(
        id: PeerID,
        connection: NWConnection,
        queue: DispatchQueue,
        onReady: @escaping @Sendable (PeerID) -> Void,
        onEvent: @escaping @Sendable (TransportEvent) -> Void,
        onClose: @escaping @Sendable (PeerID, String?) -> Void
    ) {
        self.id = id
        self.connection = connection
        self.queue = queue
        self.onReady = onReady
        self.onEvent = onEvent
        self.onClose = onClose
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            self?.handle(state)
        }
        connection.start(queue: queue)
        receiveNext()
    }

    /// Thread-safe; NWConnection queues sends in order.
    func send(_ frame: Data) {
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            if let error {
                self?.close(reason: error.localizedDescription)
            }
        })
    }

    /// Which interface this connection is using, for the debug overlay.
    /// `awdl*` is Apple's peer-to-peer Wi-Fi; anything else went through the network.
    var pathSummary: String? {
        guard let path = connection.currentPath else { return nil }
        let interface = path.availableInterfaces.first?.name ?? "unknown"
        let kind: String
        if interface.hasPrefix("awdl") || interface.hasPrefix("llw") {
            kind = "peer-to-peer"
        } else if path.usesInterfaceType(.wiredEthernet) {
            kind = "Ethernet via network"
        } else if path.usesInterfaceType(.wifi) {
            kind = "Wi-Fi via network"
        } else {
            kind = "other"
        }
        return "\(kind) (\(interface))"
    }

    /// Thread-safe graceful close.
    func cancel() {
        queue.async { self.close(reason: nil) }
    }

    // MARK: Queue-confined

    private func handle(_ state: NWConnection.State) {
        switch state {
        case .ready:
            onReady(id)
        case .failed(let error):
            close(reason: error.localizedDescription)
        case .waiting(let error):
            // On a LAN, "waiting" means unreachable right now. Fail fast and let the
            // session's reconnect logic decide what to do.
            close(reason: error.localizedDescription)
        case .cancelled:
            close(reason: nil)
        default:
            break
        }
    }

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] content, _, isComplete, error in
            guard let self, !self.isClosed else { return }
            if let content, !content.isEmpty {
                let frames: [Data]
                do {
                    frames = try self.decoder.append(content)
                } catch {
                    self.close(reason: "Bad frame: \(error)")
                    return
                }
                for frame in frames {
                    do {
                        let envelope = try MessageCodec.decode(frame)
                        self.onEvent(.message(envelope, from: self.id))
                    } catch let error as ProtocolError {
                        self.onEvent(.protocolError(self.id, error))
                    } catch {
                        self.onEvent(.protocolError(self.id, .malformed(String(describing: error))))
                    }
                }
            }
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

    private func close(reason: String?) {
        guard !isClosed else { return }
        isClosed = true
        connection.stateUpdateHandler = nil
        connection.cancel()
        onClose(id, reason)
    }
}
#endif
