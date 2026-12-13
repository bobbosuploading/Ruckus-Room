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
    /// False when the phone has no Wi-Fi network. With Wi-Fi switched off, the search finds
    /// nothing at all (even peer-to-peer needs the Wi-Fi radio), so the app can say so.
    public private(set) var hasWiFi = true

    @ObservationIgnored private var wifiMonitor: NWPathMonitor?

    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var restartTask: Task<Void, Never>?
    /// Failures in a row; reset when browsing works again.
    @ObservationIgnored private var consecutiveFailures = 0
    /// Retries this many times silently before showing the problem.
    static let silentRetries = 3

    public init() {}

    public func start() {
        startWiFiMonitor()
        guard browser == nil else { return }
        restartTask?.cancel()
        restartTask = nil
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
            MainActor.assumeIsolated {
                self?.handle(state)
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private func startWiFiMonitor() {
        guard wifiMonitor == nil else { return }
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        monitor.pathUpdateHandler = { [weak self] path in
            MainActor.assumeIsolated {
                self?.hasWiFi = path.status == .satisfied
            }
        }
        monitor.start(queue: .main)
        wifiMonitor = monitor
    }

    public func stop() {
        wifiMonitor?.cancel()
        wifiMonitor = nil
        restartTask?.cancel()
        restartTask = nil
        browser?.cancel()
        browser = nil
        hosts = []
    }

    /// Starts a fresh browser. Call when the app returns to the foreground: iOS tears down
    /// Bonjour while the app is suspended, and the old browser fails with DefunctConnection.
    public func restart() {
        browser?.cancel()
        browser = nil
        consecutiveFailures = 0
        start()
    }

    private func handle(_ state: NWBrowser.State) {
        switch state {
        case .ready:
            consecutiveFailures = 0
            problem = nil
        case .failed(let error):
            // A failed NWBrowser never recovers; replace it after a short backoff
            // (1 s, 2 s, 4 s, then every 8 s). Keep the last results listed meanwhile.
            browser?.cancel()
            browser = nil
            consecutiveFailures += 1
            if consecutiveFailures > Self.silentRetries {
                problem = "Couldn't search for TVs: \(error.localizedDescription)"
            }
            let delay = Duration.seconds(1 << min(consecutiveFailures - 1, 3))
            restartTask?.cancel()
            restartTask = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                self?.start()
            }
        case .waiting:
            problem = "Can't search for TVs. Check that Local Network access is on in Settings > Privacy > Local Network."
        default:
            break
        }
    }
}
#endif
