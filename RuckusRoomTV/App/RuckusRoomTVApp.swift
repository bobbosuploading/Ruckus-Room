import RuckusCore
import SwiftUI
import UIKit

@main
struct RuckusRoomTVApp: App {
    @State private var session: HostSession
    @State private var buzzTest: BuzzTest

    init() {
        let session = HostSession(
            transport: LocalHostTransport(serviceName: Self.roomName),
            roomName: Self.roomName
        )
        _session = State(initialValue: session)
        // Installed before listening starts, so the first phone already gets the button.
        _buzzTest = State(initialValue: BuzzTest(session: session))
    }

    @MainActor static var roomName: String {
        "Ruckus Room on \(UIDevice.current.name)"
    }

    var body: some Scene {
        WindowGroup {
            LobbyView(session: session, buzzTest: buzzTest)
                .task { await session.start() }
        }
    }
}
