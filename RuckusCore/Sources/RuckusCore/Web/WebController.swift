import Foundation

/// The browser controller: one self-contained HTML page (`controller.html`, bundled with this
/// package) that the TV serves on the local network, so phones without the app (Android,
/// or iPhones without TestFlight) can join from the browser. It renders the same
/// `ControllerLayout`s as the iPhone app and speaks the same JSON envelopes over a WebSocket.
///
/// When you add a `ControllerLayout` kind, also add its renderer to `controller.html`
/// (search for `renderers`), and preview it with `node tools/web/mock-host.mjs`.
public enum WebController {
    /// The port the TV tries first, so the address stays the same between launches.
    /// If it's taken, the TV picks any free port and the lobby shows that one instead.
    public static let preferredPort: UInt16 = 8080
    /// The WebSocket path the page connects to.
    public static let socketPath = "/ws"
    /// What the browser sends as `Hello.appVersion`, so the TV can tell browsers apart.
    public static let appVersionPrefix = "web-"

    /// Settings handed to the page, written into it when it's served.
    public struct Config: Codable, Sendable, Equatable {
        public var roomName: String
        /// Where iPhone players can get the app (TestFlight or App Store), shown on the page.
        public var appLink: String?
        public var protocolVersion: Int

        public init(roomName: String, appLink: String?, protocolVersion: Int = Envelope.protocolVersion) {
            self.roomName = roomName
            self.appLink = appLink
            self.protocolVersion = protocolVersion
        }
    }

    /// Marker in `controller.html` replaced by the config JSON.
    static let configMarker = "/*RUCKUS_CONFIG*/null"

    /// The bundled page, unmodified. Nil only if the resource is missing from the build.
    public static func template() -> String? {
        guard let url = Bundle.module.url(forResource: "controller", withExtension: "html"),
              let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// The page with `config` written in, ready to serve.
    public static func page(config: Config) -> Data? {
        template().map { render(template: $0, config: config) }
    }

    static func render(template: String, config: Config) -> Data {
        // JSONEncoder escapes "/" as "\/", so a "</script>" inside a room name can't end the script.
        let json = (try? JSONEncoder().encode(config)).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
        return Data(template.replacingOccurrences(of: configMarker, with: json).utf8)
    }
}
