import Foundation
import Testing
@testable import RuckusCore

struct PlayerColorTests {
    @Test @MainActor func oneColorPerSeat() {
        #expect(PlayerColor.allCases.count == HostSession.maxPlayers)
        #expect(Set(PlayerColor.allCases).count == PlayerColor.allCases.count)
    }

    @Test func classicColorsComeFirst() {
        // Older phones only know these, so the TV hands them out first (allCases order).
        #expect(Array(PlayerColor.allCases.prefix(PlayerColor.classic.count)) == PlayerColor.classic)
    }

    @Test func roundTripsEveryColor() throws {
        for color in PlayerColor.allCases {
            let data = try JSONEncoder().encode(color)
            #expect(String(decoding: data, as: UTF8.self) == "\"\(color.rawValue)\"")
            #expect(try JSONDecoder().decode(PlayerColor.self, from: data) == color)
        }
    }

    @Test func unknownColorDoesNotBreakTheMessage() throws {
        let json = #"{"id":"p1","name":"Ada","color":"chartreuse","score":0,"isVIP":false,"isConnected":true,"isReady":false}"#
        let player = try JSONDecoder().decode(Player.self, from: Data(json.utf8))
        #expect(player.color == .teal)
    }

    @Test @MainActor func takenColorIsSwappedForTheFirstFreeOne() {
        let ada = Player(id: PlayerID("ada"), name: "Ada", color: .red)
        let bo = Player(id: PlayerID("bo"), name: "Bo", color: .orange)
        let players = [ada, bo]
        // Free: keeps what the phone asked for.
        #expect(HostSession.uniqueColor(.blue, among: players, for: PlayerID("cy")) == .blue)
        // Taken: first free, in allCases order.
        #expect(HostSession.uniqueColor(.red, among: players, for: PlayerID("cy")) == .yellow)
        // A player keeps their own color on rejoin.
        #expect(HostSession.uniqueColor(.red, among: players, for: ada.id) == .red)
        // Classic colors all taken: a build-13 color.
        let eight = PlayerColor.classic.enumerated().map { Player(id: PlayerID("p\($0.offset)"), name: "P", color: $0.element) }
        #expect(HostSession.uniqueColor(.blue, among: eight, for: PlayerID("new")) == .lime)
    }

    @Test func browserControllerKnowsEveryColor() throws {
        let template = try #require(WebController.template())
        for color in PlayerColor.allCases {
            #expect(template.contains("\(color.rawValue): \"#"), "controller.html has no hex for \(color.rawValue)")
        }
    }
}
