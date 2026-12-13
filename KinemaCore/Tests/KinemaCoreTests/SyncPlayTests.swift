import XCTest
@testable import KinemaCore

final class SyncPlayTests: XCTestCase {
    private func date(_ text: String) throws -> Date {
        try XCTUnwrap(ServerDate.parse(text), text)
    }

    func testReadsTheServersDates() throws {
        let plain = try date("2026-12-13T15:48:54Z")
        XCTAssertEqual(plain.timeIntervalSince1970, 1_797_176_934, accuracy: 0.0001)
        // Seven decimals, as .NET writes them.
        let precise = try date("2026-12-13T15:48:54.1234567Z")
        XCTAssertEqual(precise.timeIntervalSince(plain), 0.1234567, accuracy: 0.000001)
        // An offset instead of Z, and no zone at all (read as UTC).
        XCTAssertEqual(try date("2026-12-13T16:48:54.5+01:00").timeIntervalSince(plain), 0.5, accuracy: 0.0001)
        XCTAssertEqual(try date("2026-12-13T15:48:54").timeIntervalSince(plain), 0, accuracy: 0.0001)
        XCTAssertNil(ServerDate.parse("yesterday"))
        XCTAssertNil(ServerDate.parse(nil))
    }

    func testWritesDatesTheServerReads() throws {
        let when = try date("2026-01-02T03:04:05.678Z")
        XCTAssertEqual(ServerDate.format(when), "2026-01-02T03:04:05.678Z")
        XCTAssertEqual(ServerDate.format(try date("2026-12-31T23:59:59Z")), "2026-12-31T23:59:59.000Z")
        let back = try date(ServerDate.format(when))
        XCTAssertEqual(back.timeIntervalSince(when), 0, accuracy: 0.001)
    }

    func testComparesIdsWithAndWithoutDashes() {
        XCTAssertTrue(JellyfinId.same("8A3C1A5E-0D4B-4C6F-9C0E-1F2A3B4C5D6E", "8a3c1a5e0d4b4c6f9c0e1f2a3b4c5d6e"))
        XCTAssertFalse(JellyfinId.same("a", "b"))
        XCTAssertFalse(JellyfinId.same(nil, "a"))
    }

    func testReadsCommands() throws {
        let json = #"{"MessageType":"SyncPlayCommand","MessageId":"m1","Data":{"GroupId":"g1","PlaylistItemId":"p1","When":"2026-12-13T15:48:55.5Z","PositionTicks":600000000,"Command":"Unpause","EmittedAt":"2026-12-13T15:48:54.9Z"}}"#
        guard case .syncPlayCommand(let command)? = SocketMessage.parse(Data(json.utf8)) else { return XCTFail("not a command") }
        XCTAssertEqual(command.command, .unpause)
        XCTAssertEqual(command.groupId, "g1")
        XCTAssertEqual(command.playlistItemId, "p1")
        XCTAssertEqual(command.positionTicks, 600_000_000)
        XCTAssertEqual(command.when.timeIntervalSince(try date("2026-12-13T15:48:55Z")), 0.5, accuracy: 0.0001)
        XCTAssertNotNil(command.emittedAt)
        XCTAssertTrue(command.isRepeat(of: command))
        var other = command
        other.positionTicks = 1
        XCTAssertFalse(command.isRepeat(of: other))
        XCTAssertFalse(command.isRepeat(of: nil))

        // A command Kinema doesn't know is left alone rather than misread.
        let unknown = #"{"MessageType":"SyncPlayCommand","Data":{"GroupId":"g1","When":"2026-12-13T15:48:55Z","Command":"Dance"}}"#
        XCTAssertNil(SocketMessage.parse(Data(unknown.utf8)))
    }

    func testReadsGroupUpdates() throws {
        func update(_ type: String, _ data: String) -> SyncPlayGroupUpdate.Kind? {
            let json = #"{"MessageType":"SyncPlayGroupUpdate","Data":{"GroupId":"g1","Type":"\#(type)","Data":\#(data)}}"#
            guard case .syncPlayGroupUpdate(let update)? = SocketMessage.parse(Data(json.utf8)) else { return nil }
            XCTAssertEqual(update.groupId, "g1")
            return update.kind
        }
        guard case .groupJoined(let group)? = update("GroupJoined", #"{"GroupId":"g1","GroupName":"Movie night","State":"Idle","Participants":["ana","ben"],"LastUpdatedAt":"2026-12-13T15:00:00Z"}"#) else {
            return XCTFail("no group")
        }
        XCTAssertEqual(group.name, "Movie night")
        XCTAssertEqual(group.participants, ["ana", "ben"])
        XCTAssertEqual(group.state, .idle)
        XCTAssertNotNil(group.lastUpdatedAt)
        XCTAssertEqual(update("UserJoined", #""carla""#), .userJoined("carla"))
        XCTAssertEqual(update("UserLeft", #""ben""#), .userLeft("ben"))
        XCTAssertEqual(update("GroupLeft", #""g1""#), .groupLeft)
        XCTAssertEqual(update("NotInGroup", #""""#), .notInGroup)
        XCTAssertEqual(update("GroupDoesNotExist", #""g1""#), .groupDoesNotExist)
        XCTAssertEqual(update("LibraryAccessDenied", #""""#), .libraryAccessDenied)
        XCTAssertEqual(update("StateUpdate", #"{"State":"Waiting","Reason":"Seek"}"#), .state(.waiting, reason: "Seek"))

        let queueJSON = #"{"Reason":"NewPlaylist","LastUpdate":"2026-12-13T15:00:00Z","Playlist":[{"ItemId":"a","PlaylistItemId":"pa"},{"ItemId":"b","PlaylistItemId":"pb"}],"PlayingItemIndex":0,"StartPositionTicks":100000000,"IsPlaying":true,"ShuffleMode":"Sorted","RepeatMode":"RepeatNone"}"#
        guard case .playQueue(let queue)? = update("PlayQueue", queueJSON) else { return XCTFail("no queue") }
        XCTAssertEqual(queue.reason, "NewPlaylist")
        XCTAssertEqual(queue.current, SyncPlayQueue.Entry(itemId: "a", playlistItemId: "pa"))
        XCTAssertEqual(queue.next?.itemId, "b")
        XCTAssertNil(queue.previous)
        // Playing since 15:00:00 from 10 s in: 30 s later it's at 40 s.
        XCTAssertEqual(queue.position(at: try date("2026-12-13T15:00:30Z")), 40, accuracy: 0.0001)
        var paused = queue
        paused.isPlaying = false
        XCTAssertEqual(paused.position(at: try date("2026-12-13T15:00:30Z")), 10, accuracy: 0.0001)
    }

    func testReadsKeepAliveAndIgnoresTheRest() {
        XCTAssertEqual(SocketMessage.parse(Data(#"{"MessageType":"ForceKeepAlive","Data":60}"#.utf8)), .forceKeepAlive(60))
        XCTAssertEqual(SocketMessage.parse(Data(#"{"MessageType":"KeepAlive"}"#.utf8)), .keepAlive)
        XCTAssertEqual(SocketMessage.parse(Data(#"{"MessageType":"UserDataChanged","Data":{}}"#.utf8)), .other("UserDataChanged"))
        XCTAssertNil(SocketMessage.parse(Data("not json".utf8)))
    }

    func testDecodesTheGroupList() throws {
        let json = #"[{"GroupId":"g1","GroupName":"Ana's group","State":"Playing","Participants":["ana"],"LastUpdatedAt":"2026-12-13T15:00:00.0000000Z"},{"GroupId":"g2","GroupName":"Odd","State":"Dancing"}]"#
        let groups = try JSONDecoder().decode([SyncPlayGroup].self, from: Data(json.utf8))
        XCTAssertEqual(groups.map(\.name), ["Ana's group", "Odd"])
        XCTAssertEqual(groups[0].state, .playing)
        XCTAssertEqual(groups[1].state, .idle)
        XCTAssertEqual(groups[1].participants, [])
    }

    func testWritesReadyReports() throws {
        let report = SyncPlayReport(when: try date("2026-12-13T15:00:00.25Z"), positionTicks: 42, isPlaying: false, playlistItemId: "p1")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any])
        XCTAssertEqual(object["When"] as? String, "2026-12-13T15:00:00.250Z")
        XCTAssertEqual((object["PositionTicks"] as? NSNumber)?.int64Value, 42)
        XCTAssertEqual((object["IsPlaying"] as? NSNumber)?.boolValue, false)
        XCTAssertEqual(object["PlaylistItemId"] as? String, "p1")
    }

    func testMeasuresTheServersClock() throws {
        let t0 = try date("2026-12-13T15:00:00Z")
        var sync = TimeSync()
        XCTAssertEqual(sync.offset, 0)
        // The server's clock is 2 s ahead; 100 ms each way, 10 ms to answer.
        sync.add(TimeSync.Measurement(
            sent: t0,
            received: t0.addingTimeInterval(2.1),
            replied: t0.addingTimeInterval(2.11),
            answered: t0.addingTimeInterval(0.21)
        ))
        XCTAssertEqual(sync.offset, 2, accuracy: 0.0001)
        XCTAssertEqual(sync.ping, 0.1, accuracy: 0.0001)
        // A slow, lopsided measurement doesn't spoil it: the quickest round trip wins.
        sync.add(TimeSync.Measurement(
            sent: t0,
            received: t0.addingTimeInterval(2.9),
            replied: t0.addingTimeInterval(2.9),
            answered: t0.addingTimeInterval(1)
        ))
        XCTAssertEqual(sync.offset, 2, accuracy: 0.0001)
        let server = t0.addingTimeInterval(10)
        XCTAssertEqual(sync.toLocal(server).timeIntervalSince(t0), 8, accuracy: 0.0001)
        XCTAssertEqual(sync.toServer(t0).timeIntervalSince(t0), 2, accuracy: 0.0001)
        for _ in 0..<20 {
            sync.add(TimeSync.Measurement(sent: t0, received: t0, replied: t0, answered: t0.addingTimeInterval(5)))
        }
        XCTAssertEqual(sync.measurements.count, TimeSync.kept)
        sync.reset()
        XCTAssertNil(sync.best)
    }

    func testDecidesHowToCatchUp() {
        XCTAssertEqual(SyncCorrection.decide(behind: 0.05), .none)
        XCTAssertEqual(SyncCorrection.decide(behind: -0.05), .none)
        XCTAssertEqual(SyncCorrection.decide(behind: .nan), .none)
        // Behind a little: a touch faster for a second.
        guard case .speed(let rate, let seconds) = SyncCorrection.decide(behind: 0.3) else { return XCTFail("no speed") }
        XCTAssertEqual(rate, 1.3, accuracy: 0.0001)
        XCTAssertEqual(seconds, 1, accuracy: 0.0001)
        // Ahead by two seconds: slower, never under half speed.
        guard case .speed(let slow, let longer) = SyncCorrection.decide(behind: -2) else { return XCTFail("no speed") }
        XCTAssertEqual(slow, 0.5, accuracy: 0.0001)
        XCTAssertEqual(longer, 4, accuracy: 0.0001)
        // Far off: jump.
        XCTAssertEqual(SyncCorrection.decide(behind: 5), .seek)
        XCTAssertEqual(SyncCorrection.decide(behind: -12), .seek)
        // Without speed changes, small drift waits and bigger drift jumps.
        XCTAssertEqual(SyncCorrection.decide(behind: 0.2, canChangeSpeed: false), .none)
        XCTAssertEqual(SyncCorrection.decide(behind: 0.5, canChangeSpeed: false), .seek)
        // Where the group is now.
        let when = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(SyncCorrection.groupPosition(ticks: 50 * ticksPerSecond, when: when, now: when.addingTimeInterval(2.5)), 52.5, accuracy: 0.0001)
    }

    func testBuildsTheSocketAddress() throws {
        let client = JellyfinClient(baseURL: URL(string: "https://media.example.org/jellyfin/")!, info: ClientInfo(version: "1", deviceName: "T", deviceId: "dev1"), token: "tok", userId: "u")
        let url = try XCTUnwrap(client.socketURL())
        XCTAssertEqual(url.absoluteString, "wss://media.example.org/jellyfin/socket?deviceId=dev1&ApiKey=tok")
        let local = JellyfinClient(baseURL: URL(string: "http://192.168.1.10:8096")!, info: ClientInfo(version: "1", deviceName: "T", deviceId: "dev1"))
        XCTAssertEqual(local.socketURL()?.absoluteString, "ws://192.168.1.10:8096/socket?deviceId=dev1")
    }
}
