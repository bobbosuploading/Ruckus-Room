import RuckusCore
import SwiftUI
import UIKit

@main
struct RuckusRoomTVApp: App {
    @State private var director: RoomDirector

    init() {
        // Phones over the network, plus pretend players (bots) that run inside the TV.
        // Browsers (Android phones, iPhones without the app) join through a small web server.
        let botHub = LoopbackHub()
        let web = WebHostTransport(config: .init(roomName: Self.roomName, appLink: ControllerInvite.link))
        let transport = CompositeHostTransport([
            LocalHostTransport(serviceName: Self.roomName),
            web,
            botHub.makeHost(),
        ])
        let session = HostSession(transport: transport, roomName: Self.roomName)
        _director = State(initialValue: RoomDirector(session: session, botHub: botHub, web: web))
    }

    @MainActor static var roomName: String {
        "Ruckus Room on \(UIDevice.current.name)"
    }

    var body: some Scene {
        WindowGroup {
            RoomView(director: director)
                .task { await director.session.start() }
        }
    }
}
