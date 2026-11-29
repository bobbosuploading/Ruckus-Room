import RuckusCore
import SwiftUI
import UIKit

@main
struct RuckusRoomTVApp: App {
    @State private var session = HostSession(
        transport: LocalHostTransport(serviceName: Self.roomName),
        roomName: Self.roomName
    )

    @MainActor static var roomName: String {
        "Ruckus Room on \(UIDevice.current.name)"
    }

    var body: some Scene {
        WindowGroup {
            LobbyView(session: session)
                .task { await session.start() }
        }
    }
}
