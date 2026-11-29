#if canImport(Network)
@preconcurrency import Network
import Foundation
import Observation

/// Finds nearby TVs running Ruckus Room (same Wi-Fi or peer-to-peer).
@MainActor
@Observable
public final class HostBrowser {
    public struct DiscoveredHost: Identifiable, Hashable, Sendable {
        public let name: String
        public let endpoint: NWEndpoint
        public var id: String { name }

        public func makeTransport() -> LocalControllerTransport {
            LocalControllerTransport(endpoint: endpoint)
        }
    }

    public private(set) var hosts: [DiscoveredHost] = []
    /// Non-nil when browsing is stuck, e.g. Local Network permission was denied.
    public private(set) var problem: String?

    @ObservationIgnored private var browser: NWBrowser?

    public init() {}

    public func start() {
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: RuckusService.tcpType, domain: nil), using: parameters)

        // Handlers run on the main queue (see `start(queue:)` below).
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = results.compactMap { result -> DiscoveredHost? in
                guard case let .service(name, _, _, _) = result.endpoint else { return nil }
                return DiscoveredHost(name: name, endpoint: result.endpoint)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            MainActor.assumeIsolated {
                self?.hosts = found
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            let problem: String?
            switch state {
            case .failed(let error):
                problem = "Couldn't search for TVs: \(error.localizedDescription)"
            case .waiting:
                problem = "Can't search for TVs. Check that Local Network access is on in Settings > Privacy > Local Network."
            default:
                problem = nil
            }
            MainActor.assumeIsolated {
                self?.problem = problem
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    public func stop() {
        browser?.cancel()
        browser = nil
        hosts = []
    }
}
#endif
