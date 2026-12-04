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
        .buttons(.init(prompt: "Which piece?", options: [
            .init(id: "answer-0", label: "Paris", color: .pink, badge: "A"),
            .init(id: "piece-1", label: "Piece 2", color: .red, badge: "2", badgeStyle: .piece),
        ], columns: 2)),
        .buttons(.init(prompt: "Tap them back", options: [.init(id: "pad-0", label: "Red", color: .red)], columns: 2, style: .pads)),
        .buttons(.init(prompt: "Pick a game:", options: [
            .init(id: "game-trivia", label: "Trivia", color: .green, section: "Trivia & Words"),
            .init(id: "game-drawing", label: "Draw & Guess", color: .green, section: "Draw & Act", dimmed: true),
            .init(id: "toggleMusic", label: "Music: on"),
        ])),
        .bigButton(.init(label: "TAP!", color: .red)),
        .bigButton(.init(label: "Roll!", color: .blue, shape: .die)),
        .bigButton(.init(label: "Roll!", color: .green, shape: .die, pressID: "shake", shakeToTap: true, heldLabel: "Let go!")),
        .textInput(.init(prompt: "Your guess", placeholder: "Type here", maxLength: 30)),
        .drawCanvas(.init(prompt: "Draw: lighthouse", palette: ["#000000", "#FF3B30"])),
        .drawCanvas(.init(prompt: "Draw: cat", palette: ["#000000"], actions: [.init(id: "undo", label: "Undo")], strokes: [
            Stroke(id: 1, color: "#000000", width: 0.01, points: [StrokePoint(x: 0.5, y: 0.5)], isEnd: true),
        ])),
        .textInput(.init(prompt: "What is Ada drawing?", hint: "_ _ _", feedback: "So close!")),
        .textInput(.init(prompt: "Tap it or type it", hint: "C _ _", choices: [.init(id: "pick-0", label: "Cat", color: .green), .init(id: "pick-1", label: "Dog")])),
        .textInput(.init(prompt: "Tap it or type it", choices: [.init(id: "pick-0", label: "Cat")], choicesLockedFor: 4)),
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

    @Test func pauseFlagRoundTripsAndIsOptional() throws {
        let layout = ControllerLayout(id: "q1", content: .bigButton(.init(label: "Buzz!")), canPause: true)
        let json = String(decoding: try JSONEncoder().encode(layout), as: UTF8.self)
        #expect(json.contains(#""canPause":true"#))
        #expect(try JSONDecoder().decode(ControllerLayout.self, from: Data(json.utf8)) == layout)
        let old = try JSONDecoder().decode(ControllerLayout.self, from: Data(#"{"id":"x","kind":"waiting"}"#.utf8))
        #expect(old.canPause == nil)
    }

    @Test func drawingFieldsAreOptional() throws {
        // Layouts from an older TV, without the drawing fields.
        let pad = try JSONDecoder().decode(ControllerLayout.self, from: Data(##"{"id":"x","kind":"drawCanvas","palette":["#000000"]}"##.utf8))
        #expect(pad.content == .drawCanvas(.init(palette: ["#000000"])))
        let text = try JSONDecoder().decode(ControllerLayout.self, from: Data(#"{"id":"x","kind":"textInput","prompt":"Guess","maxLength":40}"#.utf8))
        #expect(text.content == .textInput(.init(prompt: "Guess")))
    }

    @Test func matchTheTVFieldsAreOptional() throws {
        // Layouts from an older TV, without grid, pad, badge or die fields.
        let buttons = try JSONDecoder().decode(ControllerLayout.self, from: Data(#"{"id":"x","kind":"buttons","options":[{"id":"a","label":"Yes"}]}"#.utf8))
        #expect(buttons.content == .buttons(.init(options: [.init(id: "a", label: "Yes")])))
        let big = try JSONDecoder().decode(ControllerLayout.self, from: Data(#"{"id":"x","kind":"bigButton","label":"Buzz!"}"#.utf8))
        #expect(big.content == .bigButton(.init(label: "Buzz!")))
        // And the new fields are plain strings and numbers, for the browser controller.
        let echo = ControllerLayout(id: "e", content: .buttons(.init(options: [.init(id: "p", label: "Red", badge: "1", badgeStyle: .piece)], columns: 2, style: .pads)))
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(echo)) as? [String: Any])
        #expect(json["columns"] as? Int == 2)
        #expect(json["style"] as? String == "pads")
        let option = try #require((json["options"] as? [[String: Any]])?.first)
        #expect(option["badge"] as? String == "1")
        #expect(option["badgeStyle"] as? String == "piece")
    }

    @Test func sectionsAreOptionalPlainStrings() throws {
        // An option from an older TV, without a section.
        let old = try JSONDecoder().decode(ControllerLayout.Option.self, from: Data(#"{"id":"a","label":"Yes"}"#.utf8))
        #expect(old.section == nil && old.dimmed == nil)
        // The browser controller reads them as a plain string and bool.
        let option = ControllerLayout.Option(id: "game-echo", label: "Echo", section: "Quick Minigames", dimmed: true)
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(option)) as? [String: Any])
        #expect(json["section"] as? String == "Quick Minigames")
        #expect(json["dimmed"] as? Bool == true)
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
