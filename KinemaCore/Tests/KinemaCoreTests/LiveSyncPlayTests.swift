#if canImport(Darwin)
import XCTest
@testable import KinemaCore

/**
 * A watch party on a real server, between two "devices" signed in as the
 * same user: only when KINEMA_LIVE_SERVER is set (see LiveServerTests).
 * Walks the whole SyncPlay handshake the app relies on: start, join, set a
 * title, both ready, play, pause, seek, ready again, leave.
 */
final class LiveSyncPlayTests: XCTestCase {
    private struct TimedOut: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /** One device: a signed-in client and its WebSocket, collecting what arrives. */
    private final class Device: @unchecked Sendable {
        let client: JellyfinClient
        let socket: URLSessionWebSocketTask
        private let lock = NSLock()
        private var messages: [SocketMessage] = []

        init(client: JellyfinClient) throws {
            self.client = client
            var request = URLRequest(url: try XCTUnwrap(client.socketURL()))
            request.setValue(client.authorization, forHTTPHeaderField: "Authorization")
            socket = URLSession.shared.webSocketTask(with: request)
            socket.resume()
            listen()
        }

        private func listen() {
            socket.receive { [weak self] result in
                guard let self, case .success(let message) = result else { return }
                if case .string(let text) = message, let parsed = SocketMessage.parse(Data(text.utf8)) {
                    self.lock.lock()
                    self.messages.append(parsed)
                    self.lock.unlock()
                    print("[\(self.client.info.deviceId)] \(text.prefix(400))")
                }
                self.listen()
            }
        }

        /** The first message (since the last one taken) that [match] accepts, waiting up to [timeout]. */
        func next<T>(_ what: String, timeout: Double = 15, _ match: (SocketMessage) -> T?) async throws -> T {
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                lock.lock()
                if let index = messages.firstIndex(where: { match($0) != nil }) {
                    let found = match(messages[index])
                    messages.removeFirst(index + 1)
                    lock.unlock()
                    if let found { return found }
                } else {
                    lock.unlock()
                }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            throw TimedOut(message: "\(client.info.deviceId) never got \(what)")
        }

        func command(_ kind: SyncPlayCommand.Kind) async throws -> SyncPlayCommand {
            try await next("a \(kind.rawValue) command") {
                if case .syncPlayCommand(let command) = $0, command.command == kind { return command }
                return nil
            }
        }

        func queue() async throws -> SyncPlayQueue {
            try await next("the play queue") {
                if case .syncPlayGroupUpdate(let update) = $0, case .playQueue(let queue) = update.kind { return queue }
                return nil
            }
        }

        func joined() async throws -> SyncPlayGroup {
            try await next("GroupJoined") {
                if case .syncPlayGroupUpdate(let update) = $0, case .groupJoined(let group) = update.kind { return group }
                return nil
            }
        }

        func ready(_ queue: SyncPlayQueue, at ticks: Int64) async throws {
            let entry = try XCTUnwrap(queue.current)
            try await client.syncPlayReady(SyncPlayReport(when: Date(), positionTicks: ticks, isPlaying: false, playlistItemId: entry.playlistItemId))
        }
    }

    private func device(_ id: String) async throws -> Device {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["KINEMA_LIVE_SERVER"], !server.isEmpty else { throw XCTSkip("KINEMA_LIVE_SERVER not set") }
        let info = ClientInfo(version: "1.0.0", deviceName: "Kinema SyncPlay test \(id)", deviceId: "kinema-syncplay-\(id)")
        let (url, _) = try await JellyfinClient.probe(server, info: info)
        let anonymous = JellyfinClient(baseURL: url, info: info)
        let auth = try await anonymous.authenticate(username: env["KINEMA_LIVE_USER"] ?? "demo", password: env["KINEMA_LIVE_PASS"] ?? "")
        return try Device(client: anonymous.signedIn(token: auth.accessToken, userId: auth.user.id))
    }

    func testWatchPartyHandshake() async throws {
        let a = try await device("a")
        let b = try await device("b")
        // Let both sockets come up.
        try await Task.sleep(nanoseconds: 2_000_000_000)

        let clock = try await a.client.measureTime()
        print("Clock offset \(clock.offset) s, ping \(clock.ping) s")
        XCTAssertLessThan(abs(clock.offset), 60)

        let me = try await a.client.me()
        print("SyncPlay access: \(me.policy?.syncPlayAccess ?? "not said")")
        do {
            try await a.client.syncPlayCreate(name: "Kinema test \(Int(Date().timeIntervalSince1970))")
        } catch JellyfinError.forbidden {
            throw XCTSkip("This server doesn't let the user start watch parties")
        }
        let group = try await a.joined()
        XCTAssertFalse(group.id.isEmpty)
        defer {
            Task {
                try? await a.client.syncPlayLeave()
                try? await b.client.syncPlayLeave()
            }
        }

        let list = try await b.client.syncPlayGroups()
        XCTAssertTrue(list.contains { JellyfinId.same($0.id, group.id) }, "\(list)")
        try await b.client.syncPlayJoin(group.id)
        let joined = try await b.joined()
        XCTAssertTrue(JellyfinId.same(joined.id, group.id))

        var movies = ItemQuery(includeTypes: ["Movie"])
        movies.limit = 1
        movies.sortBy = ["SortName"]
        let first = try await a.client.items(movies).items.first
        let movie = try XCTUnwrap(first)
        try await a.client.syncPlaySetQueue([movie.id], position: 0, startTicks: 0)
        let queueA = try await a.queue()
        let queueB = try await b.queue()
        XCTAssertEqual(queueA.reason, "NewPlaylist")
        XCTAssertTrue(JellyfinId.same(queueA.current?.itemId, movie.id))
        XCTAssertEqual(queueA.current, queueB.current)

        // Both loaded and at the start: the group starts, a moment from now, for both.
        try await a.ready(queueA, at: 0)
        try await b.ready(queueB, at: 0)
        let unpauseA = try await a.command(.unpause)
        let unpauseB = try await b.command(.unpause)
        XCTAssertEqual(unpauseA.when, unpauseB.when)
        XCTAssertTrue(JellyfinId.same(unpauseA.groupId, group.id))
        print("Unpause scheduled \(unpauseA.when.timeIntervalSince(Date().addingTimeInterval(clock.offset))) s ahead at \(Ticks.seconds(unpauseA.positionTicks)) s")

        try await Task.sleep(nanoseconds: 2_000_000_000)
        try await b.client.syncPlayPause()
        let pause = try await a.command(.pause)
        _ = try await b.command(.pause)
        XCTAssertGreaterThan(Ticks.seconds(pause.positionTicks), 0.5)

        // Seek: everyone goes there, says so, and (paused before) stays paused.
        try await a.client.syncPlaySeek(ticks: 60 * ticksPerSecond)
        let seek = try await a.command(.seek)
        _ = try await b.command(.seek)
        XCTAssertEqual(Ticks.seconds(seek.positionTicks), 60, accuracy: 0.01)
        try await a.ready(queueA, at: 60 * ticksPerSecond)
        try await b.ready(queueB, at: 60 * ticksPerSecond)
        let settled = try await a.command(.pause)
        XCTAssertEqual(Ticks.seconds(settled.positionTicks), 60, accuracy: 0.5)

        try await a.client.syncPlayStop()
        _ = try await b.command(.stop)
        try await b.client.syncPlayLeave()
        try await a.client.syncPlayLeave()
    }
}
#endif
