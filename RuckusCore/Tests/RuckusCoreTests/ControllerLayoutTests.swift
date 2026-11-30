import Foundation
import Testing
@testable import RuckusCore

@Suite("ControllerLayout encoding")
struct ControllerLayoutTests {
    static let samples: [ControllerLayout.Content] = [
        .buttons(.init(prompt: "Capital of France?", options: [
            .init(id: "a", label: "Paris", color: .blue),
            .init(id: "b", label: "Lyon"),
        ])),
        .bigButton(.init(label: "TAP!", color: .red)),
        .textInput(.init(prompt: "Your guess", placeholder: "Type here", maxLength: 30)),
        .drawCanvas(.init(prompt: "Draw: lighthouse", palette: ["#000000", "#FF3B30"])),
        .tilt(.init(prompt: "Tilt to roll", hz: 60)),
        .vote(.init(prompt: "Who did it?", options: [.init(id: "p1", label: "Ada")])),
        .secretCard(.init(title: "Your role", body: "You are the butler.")),
        .waiting(.init(message: nil)),
    ]

    @Test(arguments: ControllerLayoutTests.samples)
    func roundTrip(_ content: ControllerLayout.Content) throws {
        let layout = ControllerLayout(id: "x", content: content, hapticOnShow: .light)
        let data = try JSONEncoder().encode(layout)
        #expect(try JSONDecoder().decode(ControllerLayout.self, from: data) == layout)
    }

    @Test func coversEveryKind() {
        #expect(Set(Self.samples.map(\.kind)) == Set(ControllerLayout.Kind.allCases))
    }

    @Test func scoreboardFlagRoundTripsAndIsOptional() throws {
        let layout = ControllerLayout(id: "lobby", content: .waiting(.init()), showsScoreboard: true)
        #expect(try JSONDecoder().decode(ControllerLayout.self, from: JSONEncoder().encode(layout)) == layout)
        // A layout from an older TV, without the field.
        let old = try JSONDecoder().decode(ControllerLayout.self, from: Data(#"{"id":"x","kind":"waiting"}"#.utf8))
        #expect(old.showsScoreboard == nil)
    }

    @Test func wireFormatIsFlat() throws {
        let layout = ControllerLayout(id: "q1", content: .buttons(.init(options: [.init(id: "a", label: "Yes")])))
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(layout)) as? [String: Any])
        #expect(json["kind"] as? String == "buttons")
        #expect(json["id"] as? String == "q1")
        #expect((json["options"] as? [Any])?.count == 1)
    }
}

extension ControllerLayout.Content: CustomTestStringConvertible {
    public var testDescription: String { kind.rawValue }
}
