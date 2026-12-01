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
        .drawCanvas(.init(prompt: "Draw: cat", palette: ["#000000"], actions: [.init(id: "undo", label: "Undo")], strokes: [
            Stroke(id: 1, color: "#000000", width: 0.01, points: [StrokePoint(x: 0.5, y: 0.5)], isEnd: true),
        ])),
        .textInput(.init(prompt: "What is Ada drawing?", hint: "_ _ _", feedback: "So close!")),
        .textInput(.init(prompt: "Tap it or type it", hint: "C _ _", choices: [.init(id: "pick-0", label: "Cat", color: .green), .init(id: "pick-1", label: "Dog")])),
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

    @Test func drawingFieldsAreOptional() throws {
        // Layouts from an older TV, without the drawing fields.
        let pad = try JSONDecoder().decode(ControllerLayout.self, from: Data(##"{"id":"x","kind":"drawCanvas","palette":["#000000"]}"##.utf8))
        #expect(pad.content == .drawCanvas(.init(palette: ["#000000"])))
        let text = try JSONDecoder().decode(ControllerLayout.self, from: Data(#"{"id":"x","kind":"textInput","prompt":"Guess","maxLength":40}"#.utf8))
        #expect(text.content == .textInput(.init(prompt: "Guess")))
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
