import Foundation
import Testing
@testable import RuckusCore

@Suite("Envelope encoding")
struct EnvelopeTests {
    static let sampleMessages: [Message] = [
        .hello(Hello(name: "Ada", color: .teal, appVersion: "0.1.0", rejoinToken: "tok")),
        .welcome(Welcome(playerID: PlayerID("p1"), rejoinToken: "tok", roomName: "Living Room")),
        .lobbyState(LobbyState(players: [Player(id: PlayerID("p1"), name: "Ada", color: .teal, isVIP: true)])),
        .layout(ControllerLayout(id: "l1", content: .waiting(.init(message: "Look at the TV")))),
        .input(Input(layoutID: "l1", value: .button(id: "a"))),
        .input(Input(layoutID: "l2", value: .strokes([
            Stroke(id: 1, color: "#000000", width: 4, points: [StrokePoint(x: 0.1, y: 0.2)], isEnd: false),
        ]))),
        .input(Input(layoutID: "l3", value: .text("lighthouse"))),
        .motion(Motion(x: 0.25, y: -0.5)),
        .haptic(Haptic(style: .success)),
        .haptic(Haptic(style: .fail, pattern: .explosion)),
        .ping(Ping(id: 9, hostTime: 100.5, lastRTT: 0.012)),
        .pong(Pong(id: 9, hostTime: 100.5, peerTime: 4200.25)),
        .kick(Kick(reason: .roomFull, message: "Full")),
        .bye(Bye(reason: nil)),
        .setLeader(SetLeader(playerID: PlayerID("p2"))),
        .playerOptions(PlayerOptions(isKid: true)),
        .playerOptions(PlayerOptions(isKid: true, ageBand: .fourToSix)),
        .removePlayer(RemovePlayer(playerID: PlayerID("p2"))),
    ]

    @Test("Every message type survives a round trip", arguments: EnvelopeTests.sampleMessages)
    func roundTrip(_ message: Message) throws {
        let envelope = Envelope(message: message, seq: 42, t: 1234.5, from: PlayerID("p1"))
        let decoded = try MessageCodec.decode(MessageCodec.encode(envelope))
        #expect(decoded == envelope)
    }

    @Test func coversEveryMessageType() {
        let covered = Set(Self.sampleMessages.map(\.type))
        #expect(covered == Set(MessageType.allCases))
    }

    @Test func wireShapeMatchesSpec() throws {
        let envelope = Envelope(message: .ping(Ping(id: 1, hostTime: 2)), seq: 3, t: 4.5)
        let json = try #require(
            JSONSerialization.jsonObject(with: MessageCodec.encode(envelope)) as? [String: Any]
        )
        #expect(json["v"] as? Int == 1)
        #expect(json["type"] as? String == "ping")
        #expect(json["seq"] as? Int == 3)
        #expect(json["t"] as? Double == 4.5)
        #expect(json["from"] == nil)
        #expect(json["payload"] is [String: Any])
    }

    @Test func rejectsIncompatibleVersion() {
        let json = #"{"v":99,"type":"ping","seq":1,"t":0,"payload":{"id":1,"hostTime":0}}"#
        #expect(throws: ProtocolError.incompatibleVersion(99)) {
            try MessageCodec.decode(Data(json.utf8))
        }
    }

    @Test func rejectsUnknownType() {
        let json = #"{"v":1,"type":"teleport","seq":1,"t":0,"payload":{}}"#
        #expect(throws: ProtocolError.unknownMessageType("teleport")) {
            try MessageCodec.decode(Data(json.utf8))
        }
    }

    @Test func hapticPatternIsOptionalAndForgiving() throws {
        // A TV from before patterns: no pattern key.
        let old = #"{"v":1,"type":"haptic","seq":1,"t":0,"payload":{"style":"heavy"}}"#
        #expect(try MessageCodec.decode(Data(old.utf8)).message == .haptic(Haptic(style: .heavy)))
        // A newer TV with a pattern this build doesn't know: falls back to the style.
        let newer = #"{"v":1,"type":"haptic","seq":1,"t":0,"payload":{"style":"fail","pattern":"earthquake"}}"#
        #expect(try MessageCodec.decode(Data(newer.utf8)).message == .haptic(Haptic(style: .fail)))
    }

    @Test func rejectsGarbage() {
        #expect(throws: ProtocolError.self) {
            try MessageCodec.decode(Data("not json".utf8))
        }
    }
}

extension Message: CustomTestStringConvertible {
    public var testDescription: String { type.rawValue }
}
