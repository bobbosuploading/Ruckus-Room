import Foundation
import Testing
@testable import RuckusCore

@MainActor
@Suite("Host and controller sessions over loopback")
struct SessionTests {
    let hub = LoopbackHub()

    func makeHost() async -> HostSession {
        let host = HostSession(transport: hub.makeHost(), roomName: "Test Room")
        await host.start()
        return host
    }

    func makePhone(_ name: String, color: PlayerColor = .blue) -> ControllerSession {
        let hub = self.hub
        return ControllerSession(name: name, color: color, appVersion: "test") { hub.makeClient() }
    }

    @Test func firstPlayerJoinsAsVIP() async throws {
        let host = await makeHost()
        let phone = makePhone("Ada")
        await phone.connect()
        try await waitUntil { phone.status == .joined && phone.lobby?.players.count == 1 && phone.layout != nil }

        #expect(host.players.map(\.name) == ["Ada"])
        #expect(host.players.first?.isVIP == true)
        #expect(phone.roomName == "Test Room")
        #expect(phone.playerID == host.players.first?.id)
        if case .waiting = phone.layout?.content {} else {
            Issue.record("Expected the waiting layout after joining")
        }
    }

    @Test func pingsTenTimesASecondByDefault() async throws {
        let host = await makeHost()
        #expect(host.isFastPing)
        #expect(host.pingInterval == .milliseconds(100))

        let phone = makePhone("Ada")
        await phone.connect()
        // The phone learns its round trip from the next ping, so this needs two ping cycles.
        try await waitUntil(timeout: .seconds(2)) { phone.latestRTT != nil }
        let player = try #require(phone.playerID)
        #expect(host.rttStats[player] != nil)
    }

    @Test func resumesListeningAfterTransportFailure() async throws {
        let transport = hub.makeHost()
        let host = HostSession(transport: transport, roomName: "Test Room")
        await host.start()
        #expect(host.status == .listening)

        transport.simulateFailure("Suspended")
        try await waitUntil { host.status == .failed("Suspended") }

        await host.resume()
        #expect(host.status == .listening)
        #expect(transport.startCount == 2)

        // Calling it again while healthy does nothing.
        await host.resume()
        #expect(transport.startCount == 2)

        let phone = makePhone("Ada")
        await phone.connect()
        try await waitUntil { phone.status == .joined }
    }

    @Test func joiningPlayerGetsTheLayoutTheHostChose() async throws {
        let host = await makeHost()
        host.layoutForJoiningPlayer = { player in
            ControllerLayout(content: .bigButton(.init(label: "Buzz!", color: player.color)))
        }
        var taps: [PlayerID] = []
        host.onInput = { envelope, player in
            if case .input(let input) = envelope.message, input.value == .tap { taps.append(player) }
        }

        let phone = makePhone("Ada", color: .green)
        await phone.connect()
        try await waitUntil { phone.layout != nil }
        #expect(phone.layout?.content == .bigButton(.init(label: "Buzz!", color: .green)))

        phone.sendInput(.tap)
        try await waitUntil { !taps.isEmpty }
        #expect(taps == [try #require(phone.playerID)])
    }

    @Test func secondPlayerIsNotVIP() async throws {
        let host = await makeHost()
        let ada = makePhone("Ada")
        let bo = makePhone("Bo", color: .red)
        await ada.connect()
        await bo.connect()
        try await waitUntil { host.players.count == 2 && ada.lobby?.players.count == 2 }
        #expect(host.players.map(\.isVIP) == [true, false])
    }

    @Test func roomHoldsTwelveEachInTheirOwnColor() async throws {
        let host = await makeHost()
        // Everyone asks for blue.
        let phones = (1...HostSession.maxPlayers).map { makePhone("P\($0)") }
        for phone in phones { await phone.connect() }
        try await waitUntil(timeout: .seconds(5)) {
            host.players.count == 12 && phones.allSatisfy { $0.lobby?.players.count == 12 }
        }
        #expect(Set(host.players.map(\.color)).count == 12)
        #expect(host.players.first?.color == .blue)
        // The eight colors every app version knows are handed out before the new ones.
        #expect(host.players.prefix(8).allSatisfy { PlayerColor.classic.contains($0.color) })
        for phone in phones {
            #expect(phone.assignedColor == host.players.first { $0.id == phone.playerID }?.color)
        }

        let thirteenth = makePhone("P13")
        await thirteenth.connect()
        try await waitUntil { thirteenth.status == .kicked("This game is full.") }
        #expect(host.players.count == 12)
    }

    @Test func leavingPromotesNextVIP() async throws {
        let host = await makeHost()
        let ada = makePhone("Ada")
        let bo = makePhone("Bo")
        await ada.connect()
        await bo.connect()
        try await waitUntil { host.players.count == 2 }

        ada.leave()
        try await waitUntil { host.players.count == 1 }
        #expect(host.players.first?.name == "Bo")
        #expect(host.players.first?.isVIP == true)
    }

    @Test func leaderCanHandTheRoleToAnotherPlayer() async throws {
        let host = await makeHost()
        var changes = 0
        host.onLeaderChanged = { changes += 1 }
        let ada = makePhone("Ada")
        let bo = makePhone("Bo", color: .red)
        await ada.connect()
        await bo.connect()
        try await waitUntil { host.players.count == 2 && bo.lobby?.players.count == 2 }
        let boID = try #require(bo.playerID)
        let adaID = try #require(ada.playerID)
        #expect(ada.isLeader)

        // Only the leader can do it: Bo's request for himself is ignored.
        bo.makeLeader(boID)
        try await Task.sleep(for: .milliseconds(50))
        #expect(host.players.first { $0.isVIP }?.id == adaID)

        ada.makeLeader(boID)
        try await waitUntil { bo.isLeader && !ada.isLeader }
        #expect(host.players.map(\.isVIP) == [false, true])
        #expect(changes == 1)
    }

    @Test func kidModeReachesTheTVAndSurvivesARejoin() async throws {
        let host = await makeHost()
        var changed: [PlayerID] = []
        host.onPlayerOptionsChanged = { changed.append($0) }
        let ada = makePhone("Ada")
        ada.setKid(true) // before joining: sent with the welcome
        await ada.connect()
        try await waitUntil { host.players.first?.isKid == true }
        let adaID = try #require(ada.playerID)
        #expect(changed == [adaID])
        try await waitUntil { ada.lobby?.players.first?.isKid == true }

        ada.setKid(false) // switched off mid-game
        try await waitUntil { host.players.first?.isKid == false }
        #expect(changed == [adaID, adaID])

        // The same options again change nothing.
        host.setOptions(PlayerOptions(isKid: false), for: adaID)
        host.setOptions(PlayerOptions(), for: adaID)
        #expect(changed.count == 2)
    }

    @Test func scoresAndReadyStatesReachPhones() async throws {
        let host = await makeHost()
        let ada = makePhone("Ada")
        await ada.connect()
        try await waitUntil { ada.playerID != nil }
        let id = try #require(ada.playerID)
        host.setScores([id: 870])
        host.setReady(true, for: id)
        try await waitUntil { ada.lobby?.players.first?.score == 870 && ada.lobby?.players.first?.isReady == true }
        host.clearReady()
        try await waitUntil { ada.lobby?.players.first?.isReady == false }

        host.recordFinishedGame([id: 870])
        host.recordFinishedGame([id: 500])
        try await waitUntil { ada.lobby?.players.first?.totalScore == 1370 }
        #expect(ada.lobby?.players.first?.lastGameScore == 500)
    }

    @Test func gameWaitsForEveryoneButTheLeaderToBeReady() async throws {
        let host = await makeHost()
        let ada = makePhone("Ada")
        let bo = makePhone("Bo")
        await ada.connect()
        try await waitUntil { ada.playerID != nil }
        await bo.connect()
        try await waitUntil { bo.playerID != nil }
        let adaID = try #require(ada.playerID)
        let boID = try #require(bo.playerID)
        host.makeLeader(adaID)

        // The leader never needs to ready up; everyone else does.
        #expect(host.playersNotReady.map(\.id) == [boID])
        host.setReady(true, for: boID)
        #expect(host.playersNotReady.isEmpty)
        host.clearReady()
        #expect(host.playersNotReady.map(\.id) == [boID])
    }

    @Test func botsJoinThroughACompositeTransport() async throws {
        let botHub = LoopbackHub()
        let composite = CompositeHostTransport([hub.makeHost(), botHub.makeHost()])
        let host = HostSession(transport: composite, roomName: "Test Room")
        await host.start()

        let human = makePhone("Ada")
        await human.connect()
        let bot = BotPlayer(name: "Robo", color: .green, hub: botHub, seed: 1)
        await bot.join()
        try await waitUntil { host.players.count == 2 && human.lobby?.players.count == 2 && bot.session.layout != nil }

        // Messages to each player go out on the transport they came from.
        let botID = try #require(bot.session.playerID)
        host.showLayout(ControllerLayout(id: "only-bot", content: .waiting(.init())), to: botID)
        try await waitUntil { bot.session.layout?.id == "only-bot" }
        #expect(human.layout?.id != "only-bot")

        bot.leave()
        try await waitUntil { host.players.count == 1 }
    }

    @Test func silentPhoneIsTreatedAsDroppedThenRejoins() async throws {
        let host = HostSession(transport: hub.makeHost(), roomName: "Test Room")
        host.unresponsiveTimeout = .milliseconds(300)
        await host.start()
        let hub = self.hub
        let latest = TransportBox()
        let phone = ControllerSession(name: "Ada", color: .blue, appVersion: "test") {
            let transport = hub.makeClient()
            latest.transport = transport
            return transport
        }
        await phone.connect()
        try await waitUntil { phone.status == .joined }
        let originalID = try #require(phone.playerID)

        // Locked phone: the connection stays open, but it stops answering pings.
        latest.transport?.isMuted = true
        try await waitUntil(timeout: .seconds(2)) { host.players.first?.isConnected == false }
        #expect(host.players.count == 1, "Slot is held")

        // The TV closed the dead connection, so the phone reconnects as the same player.
        try await waitUntil(timeout: .seconds(4)) { phone.status == .joined && host.players.first?.isConnected == true }
        #expect(phone.playerID == originalID)
    }

    @Test func leaderCanRemoveAPlayer() async throws {
        let host = await makeHost()
        let ada = makePhone("Ada")
        let bo = makePhone("Bo", color: .red)
        await ada.connect()
        await bo.connect()
        try await waitUntil { host.players.count == 2 && bo.lobby?.players.count == 2 }
        let adaID = try #require(ada.playerID)
        let boID = try #require(bo.playerID)

        // Only the leader can: Bo's request to remove Ada is ignored.
        bo.removePlayer(adaID)
        try await Task.sleep(for: .milliseconds(50))
        #expect(host.players.count == 2)

        ada.removePlayer(boID)
        try await waitUntil { host.players.count == 1 }
        #expect(host.players.first?.id == adaID)
        try await waitUntil {
            if case .kicked = bo.status { return true }
            return false
        }
    }

    @Test func sameNameOnANewDeviceTakesOverTheStaleSlot() async throws {
        let host = await makeHost()
        let hub = self.hub
        let latest = TransportBox()
        // The browser tab: joins, then goes quiet when its owner switches to the app.
        let browser = ControllerSession(name: "Ada", color: .blue, appVersion: "web-1") {
            let transport = hub.makeClient()
            latest.transport = transport
            return transport
        }
        await browser.connect()
        try await waitUntil { browser.status == .joined }
        let originalID = try #require(browser.playerID)
        host.setScores([originalID: 7])

        latest.transport?.stop()
        try await waitUntil { host.players.first?.isConnected == false }

        // The app joins under the same name (case and spaces don't matter) before the tab retries.
        let app = makePhone(" ada ", color: .green)
        await app.connect()
        try await waitUntil { app.status == .joined }
        #expect(app.playerID == originalID)
        #expect(host.players.count == 1)
        #expect(host.players.first?.isConnected == true)
        #expect(host.players.first?.score == 7)
        #expect(host.players.first?.isVIP == true)

        // When the old tab reconnects with its token, it's signed out instead of rejoining.
        try await waitUntil(timeout: .seconds(4)) {
            if case .kicked = browser.status { return true }
            return false
        }
        #expect(host.players.count == 1)
        #expect(host.players.first?.isConnected == true)
    }

    @Test func sameNameWhileConnectedIsASecondPlayer() async throws {
        let host = await makeHost()
        let one = makePhone("Sam")
        let two = makePhone("Sam", color: .red)
        await one.connect()
        await two.connect()
        try await waitUntil { host.players.count == 2 }
        #expect(one.playerID != two.playerID)
    }

    @Test func givesUpOnATVThatNeverAnswers() async throws {
        // A TV whose connection opens but never welcomes anyone (a dead listener).
        let silentTV = hub.makeHost()
        try await silentTV.start()
        let phone = makePhone("Ada")
        phone.attemptTimeout = .milliseconds(300)
        await phone.connect()
        #expect(phone.status == .connecting)
        try await waitUntil(timeout: .seconds(3)) { phone.status == .disconnected("The TV didn't answer.") }
    }

    @Test func reconnectsWhenAJoinedTVGoesSilent() async throws {
        let host = await makeHost()
        let phone = makePhone("Ada")
        phone.silenceTimeout = .milliseconds(400)
        await phone.connect()
        try await waitUntil { phone.status == .joined }
        let originalID = try #require(phone.playerID)

        // The TV goes quiet for longer than the phone's limit (slow 2 s pings stand in for a
        // half-open connection that delivers nothing).
        host.setFastPing(false)
        try await waitUntil(timeout: .seconds(3)) {
            if case .reconnecting = phone.status { return true }
            return false
        }
        // It rejoins as the same player once the TV answers again.
        host.setFastPing(true)
        try await waitUntil(timeout: .seconds(4)) { phone.status == .joined }
        #expect(phone.playerID == originalID)
    }

    @Test func reconnectsAfterDropAsSamePlayer() async throws {
        let host = await makeHost()
        let hub = self.hub
        let latest = TransportBox()
        let phone = ControllerSession(name: "Ada", color: .blue, appVersion: "test") {
            let transport = hub.makeClient()
            latest.transport = transport
            return transport
        }
        await phone.connect()
        try await waitUntil { phone.status == .joined }
        let originalID = try #require(phone.playerID)

        // Simulate the screen locking: the connection drops without a `bye`.
        latest.transport?.stop()
        try await waitUntil { host.players.first?.isConnected == false }
        #expect(host.players.count == 1, "Slot is held during the grace period")

        // The phone retries after ~1 s and resumes with its rejoin token.
        try await waitUntil(timeout: .seconds(4)) { phone.status == .joined && host.players.first?.isConnected == true }
        #expect(phone.playerID == originalID)
        #expect(host.players.count == 1)
    }
}

final class TransportBox: @unchecked Sendable {
    var transport: LoopbackClientTransport?
}

struct TimedOut: Error {}

@MainActor
func waitUntil(
    timeout: Duration = .seconds(2),
    _ condition: @MainActor () -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else { throw TimedOut() }
        try await Task.sleep(for: .milliseconds(5))
    }
}
