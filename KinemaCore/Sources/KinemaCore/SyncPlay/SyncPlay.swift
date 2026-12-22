import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// SyncPlay: watching together, in step, with others signed in to the same
// Jellyfin server (in Kinema, the Jellyfin web app or its Android apps).
//
// The server keeps a group with a play queue and its state (idle, waiting,
// paused, playing). Members ask it to play, pause or seek over REST; it
// answers everyone over the WebSocket with a command and the server time to
// carry it out at. Each member tells it when it is ready (loaded and at the
// right place) and when it is buffering, and keeps its clock in step with
// the server's, so "play at 18:02:03.500" means the same moment everywhere.

// ------------------------------------------------------------------ dates --

/** Jellyfin's dates: ISO 8601 in UTC, with up to seven decimals ("2026-12-13T15:48:54.1234567Z"). */
enum ServerDate {
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    static func parse(_ text: String?) -> Date? {
        guard var s = text?.trimmingCharacters(in: .whitespaces), s.count >= 19 else { return nil }
        var zoneOffset: TimeInterval = 0
        if s.hasSuffix("Z") || s.hasSuffix("z") {
            s.removeLast()
        } else if let sign = s.lastIndex(where: { $0 == "+" || $0 == "-" }), s.distance(from: s.startIndex, to: sign) >= 19 {
            let digits = s[s.index(after: sign)...].filter(\.isNumber)
            guard digits.count == 4, let hours = Int(digits.prefix(2)), let minutes = Int(digits.suffix(2)) else { return nil }
            zoneOffset = TimeInterval(hours * 3600 + minutes * 60) * (s[sign] == "-" ? -1 : 1)
            s = String(s[..<sign])
        }
        var fraction: TimeInterval = 0
        if let dot = s.firstIndex(of: ".") {
            let digits = s[s.index(after: dot)...]
            guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return nil }
            fraction = Double("0." + String(digits)) ?? 0
            s = String(s[..<dot])
        }
        let parts = s.split(whereSeparator: { "-:Tt ".contains($0) }).compactMap { Int($0) }
        guard parts.count == 6 else { return nil }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        components.hour = parts[3]
        components.minute = parts[4]
        components.second = parts[5]
        guard let date = utc.date(from: components) else { return nil }
        return date.addingTimeInterval(fraction - zoneOffset)
    }

    /** As the server reads it, to the millisecond: "2026-12-13T15:48:54.123Z". */
    static func format(_ date: Date) -> String {
        // Whole milliseconds first, so 05.678 isn't written as 05.677.
        let total = Whole.int64((date.timeIntervalSince1970 * 1000).rounded())
        var seconds = total / 1000
        var millis = Int(total % 1000)
        if millis < 0 { millis += 1000; seconds -= 1 }
        let c = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: TimeInterval(seconds)))
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ",
            c.year ?? 1970, c.month ?? 1, c.day ?? 1, c.hour ?? 0, c.minute ?? 0, c.second ?? 0, millis
        )
    }
}

/** Jellyfin writes ids with or without dashes, in either case; these compare them. */
enum JellyfinId {
    static func same(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return false }
        return normal(a) == normal(b)
    }

    static func normal(_ id: String) -> String {
        id.replacingOccurrences(of: "-", with: "").lowercased()
    }
}

// ----------------------------------------------------------------- models --

/** The group's state on the server. */
enum SyncPlayState: String, Codable, Hashable {
    case idle = "Idle"
    case waiting = "Waiting"
    case paused = "Paused"
    case playing = "Playing"

    var label: String {
        switch self {
        case .idle: return "Nothing playing"
        case .waiting: return "Waiting for everyone"
        case .paused: return "Paused"
        case .playing: return "Playing"
        }
    }
}

/** A watch party: its name, who's in it and what it's doing. */
struct SyncPlayGroup: Decodable, Hashable, Identifiable {
    var id: String
    var name: String
    var state: SyncPlayState
    var participants: [String]
    var lastUpdatedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id = "GroupId", name = "GroupName", state = "State", participants = "Participants", lastUpdatedAt = "LastUpdatedAt"
    }

    init(id: String, name: String, state: SyncPlayState = .idle, participants: [String] = [], lastUpdatedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.state = state
        self.participants = participants
        self.lastUpdatedAt = lastUpdatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenient(String.self, .id) ?? ""
        name = c.lenient(String.self, .name) ?? ""
        state = c.lenient(SyncPlayState.self, .state) ?? .idle
        participants = c.lenient([String].self, .participants) ?? []
        lastUpdatedAt = ServerDate.parse(c.lenient(String.self, .lastUpdatedAt))
    }
}

/** What the server tells every member to do, and when (server time). */
struct SyncPlayCommand: Decodable, Equatable {
    enum Kind: String, Decodable {
        case unpause = "Unpause", pause = "Pause", stop = "Stop", seek = "Seek"
    }

    var groupId: String
    var playlistItemId: String?
    var when: Date
    var positionTicks: Int64?
    var command: Kind
    var emittedAt: Date?

    enum CodingKeys: String, CodingKey {
        case groupId = "GroupId", playlistItemId = "PlaylistItemId", when = "When", positionTicks = "PositionTicks"
        case command = "Command", emittedAt = "EmittedAt"
    }

    init(groupId: String, playlistItemId: String?, when: Date, positionTicks: Int64?, command: Kind, emittedAt: Date?) {
        self.groupId = groupId
        self.playlistItemId = playlistItemId
        self.when = when
        self.positionTicks = positionTicks
        self.command = command
        self.emittedAt = emittedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let kind = c.lenient(Kind.self, .command) else {
            throw DecodingError.dataCorruptedError(forKey: .command, in: c, debugDescription: "Unknown SyncPlay command")
        }
        command = kind
        groupId = c.lenient(String.self, .groupId) ?? ""
        playlistItemId = c.lenient(String.self, .playlistItemId)
        when = ServerDate.parse(c.lenient(String.self, .when)) ?? Date()
        positionTicks = c.int64(.positionTicks)
        emittedAt = ServerDate.parse(c.lenient(String.self, .emittedAt))
    }

    /** The same command sent again (the server repeats them to members that fell behind). */
    func isRepeat(of other: SyncPlayCommand?) -> Bool {
        guard let other else { return false }
        return other.command == command && other.when == when && other.positionTicks == positionTicks && other.playlistItemId == playlistItemId
    }
}

/** The group's play queue: what's playing, what comes next, and where it started. */
struct SyncPlayQueue: Decodable, Equatable {
    struct Entry: Decodable, Equatable {
        var itemId: String
        var playlistItemId: String

        enum CodingKeys: String, CodingKey {
            case itemId = "ItemId", playlistItemId = "PlaylistItemId"
        }

        init(itemId: String, playlistItemId: String) {
            self.itemId = itemId
            self.playlistItemId = playlistItemId
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            itemId = c.lenient(String.self, .itemId) ?? ""
            playlistItemId = c.lenient(String.self, .playlistItemId) ?? ""
        }
    }

    var reason: String
    var lastUpdate: Date?
    var playlist: [Entry]
    var playingItemIndex: Int
    var startPositionTicks: Int64
    var isPlaying: Bool

    enum CodingKeys: String, CodingKey {
        case reason = "Reason", lastUpdate = "LastUpdate", playlist = "Playlist", playingItemIndex = "PlayingItemIndex"
        case startPositionTicks = "StartPositionTicks", isPlaying = "IsPlaying"
    }

    init(reason: String, lastUpdate: Date?, playlist: [Entry], playingItemIndex: Int, startPositionTicks: Int64, isPlaying: Bool) {
        self.reason = reason
        self.lastUpdate = lastUpdate
        self.playlist = playlist
        self.playingItemIndex = playingItemIndex
        self.startPositionTicks = startPositionTicks
        self.isPlaying = isPlaying
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reason = c.lenient(String.self, .reason) ?? ""
        lastUpdate = ServerDate.parse(c.lenient(String.self, .lastUpdate))
        playlist = c.lenient([Entry].self, .playlist) ?? []
        playingItemIndex = c.int(.playingItemIndex) ?? 0
        startPositionTicks = c.int64(.startPositionTicks) ?? 0
        isPlaying = c.lenient(Bool.self, .isPlaying) ?? false
    }

    var current: Entry? { playlist.indices.contains(playingItemIndex) ? playlist[playingItemIndex] : nil }
    var next: Entry? { playlist.indices.contains(playingItemIndex + 1) ? playlist[playingItemIndex + 1] : nil }
    var previous: Entry? { playlist.indices.contains(playingItemIndex - 1) ? playlist[playingItemIndex - 1] : nil }

    /** Where the group is now (server time [now]): the start, plus the time since if it was playing. */
    func position(at now: Date) -> Double {
        let start = Ticks.seconds(startPositionTicks)
        guard isPlaying, let lastUpdate else { return start }
        return start + max(0, now.timeIntervalSince(lastUpdate))
    }
}

/** News about the group: who came and went, its state, its queue. */
struct SyncPlayGroupUpdate: Equatable {
    enum Kind: Equatable {
        case groupJoined(SyncPlayGroup)
        case groupLeft
        case userJoined(String)
        case userLeft(String)
        case notInGroup
        case groupDoesNotExist
        case libraryAccessDenied
        case state(SyncPlayState, reason: String?)
        case playQueue(SyncPlayQueue)
        case other(String)
    }

    var groupId: String?
    var kind: Kind
}

/** A message from the server's WebSocket that Kinema cares about. */
enum SocketMessage: Equatable {
    /** Send a keep-alive at least this often (seconds), or the server drops the connection. */
    case forceKeepAlive(Int)
    case keepAlive
    case syncPlayCommand(SyncPlayCommand)
    case syncPlayGroupUpdate(SyncPlayGroupUpdate)
    case other(String)

    static func parse(_ data: Data) -> SocketMessage? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["MessageType"] as? String
        else { return nil }
        let payload = object["Data"]
        switch type {
        case "ForceKeepAlive":
            let seconds = (payload as? NSNumber)?.intValue ?? (payload as? String).flatMap { Int($0) } ?? 60
            return .forceKeepAlive(seconds)
        case "KeepAlive":
            return .keepAlive
        case "SyncPlayCommand":
            guard let command = decode(SyncPlayCommand.self, payload) else { return nil }
            return .syncPlayCommand(command)
        case "SyncPlayGroupUpdate":
            guard let update = payload as? [String: Any], let kind = update["Type"] as? String else { return nil }
            let groupId = update["GroupId"] as? String
            let inner = update["Data"]
            switch kind {
            case "GroupJoined":
                guard var group = decode(SyncPlayGroup.self, inner) else { return nil }
                if group.id.isEmpty { group.id = groupId ?? "" }
                return .syncPlayGroupUpdate(SyncPlayGroupUpdate(groupId: groupId, kind: .groupJoined(group)))
            case "GroupLeft":
                return .syncPlayGroupUpdate(SyncPlayGroupUpdate(groupId: groupId, kind: .groupLeft))
            case "UserJoined":
                return .syncPlayGroupUpdate(SyncPlayGroupUpdate(groupId: groupId, kind: .userJoined(inner as? String ?? "")))
            case "UserLeft":
                return .syncPlayGroupUpdate(SyncPlayGroupUpdate(groupId: groupId, kind: .userLeft(inner as? String ?? "")))
            case "NotInGroup":
                return .syncPlayGroupUpdate(SyncPlayGroupUpdate(groupId: groupId, kind: .notInGroup))
            case "GroupDoesNotExist":
                return .syncPlayGroupUpdate(SyncPlayGroupUpdate(groupId: groupId, kind: .groupDoesNotExist))
            case "LibraryAccessDenied":
                return .syncPlayGroupUpdate(SyncPlayGroupUpdate(groupId: groupId, kind: .libraryAccessDenied))
            case "StateUpdate":
                let body = inner as? [String: Any]
                guard let raw = body?["State"] as? String, let state = SyncPlayState(rawValue: raw) else { return nil }
                return .syncPlayGroupUpdate(SyncPlayGroupUpdate(groupId: groupId, kind: .state(state, reason: body?["Reason"] as? String)))
            case "PlayQueue":
                guard let queue = decode(SyncPlayQueue.self, inner) else { return nil }
                return .syncPlayGroupUpdate(SyncPlayGroupUpdate(groupId: groupId, kind: .playQueue(queue)))
            default:
                return .syncPlayGroupUpdate(SyncPlayGroupUpdate(groupId: groupId, kind: .other(kind)))
            }
        default:
            return .other(type)
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ value: Any?) -> T? {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value)
        else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /** What Kinema sends to keep the connection. */
    static let keepAliveText = #"{"MessageType":"KeepAlive"}"#
}

// ------------------------------------------------------------- the clocks --

/**
 * The server's clock as seen from here, measured the NTP way: the time a
 * request left, when the server got it and answered (its clock), and when
 * the answer came back. Of the last few measurements, the one with the
 * shortest round trip is the most trustworthy.
 */
struct TimeSync {
    struct Measurement: Equatable {
        /** Local: the request left. */
        var sent: Date
        /** Server: the request arrived. */
        var received: Date
        /** Server: the answer left. */
        var replied: Date
        /** Local: the answer arrived. */
        var answered: Date

        /** The server's clock minus this phone's. */
        var offset: TimeInterval { (received.timeIntervalSince(sent) + replied.timeIntervalSince(answered)) / 2 }
        /** The round trip, less the time the server took. */
        var delay: TimeInterval { answered.timeIntervalSince(sent) - replied.timeIntervalSince(received) }
        /** One way. */
        var ping: TimeInterval { max(0, delay / 2) }
    }

    static let kept = 8

    private(set) var measurements: [Measurement] = []

    mutating func add(_ measurement: Measurement) {
        measurements.append(measurement)
        if measurements.count > Self.kept { measurements.removeFirst(measurements.count - Self.kept) }
    }

    mutating func reset() { measurements = [] }

    var best: Measurement? { measurements.min { $0.delay < $1.delay } }

    var offset: TimeInterval { best?.offset ?? 0 }

    var ping: TimeInterval { best?.ping ?? 0 }

    func toLocal(_ server: Date) -> Date { server.addingTimeInterval(-offset) }

    func toServer(_ local: Date) -> Date { local.addingTimeInterval(offset) }
}

/** How to catch up with the group (or let it catch up) when playback drifts. */
enum SyncCorrection: Equatable {
    case none
    /** Play at [rate] for [seconds], then at 1× again. */
    case speed(rate: Double, seconds: Double)
    /** Jump to where the group is. */
    case seek

    /** Drift under this is not noticeable (seconds). */
    static let tolerance = 0.1
    /** Drift over this is too much to play away; jump instead. */
    static let speedLimit = 3.0
    /** Without speed changes, drift over this is worth a jump. */
    static let seekThreshold = 0.4

    /**
     * [behind] is how far this player is behind the group in seconds
     * (negative: ahead). Speeds stay between 0.5× and 1.5×, so voices don't
     * sound off for long; anything bigger jumps.
     */
    static func decide(behind: Double, canChangeSpeed: Bool = true) -> SyncCorrection {
        let gap = abs(behind)
        guard behind.isFinite, gap >= tolerance else { return .none }
        if canChangeSpeed && gap < speedLimit {
            let seconds = max(1, gap * 2)
            return .speed(rate: 1 + behind / seconds, seconds: seconds)
        }
        return gap >= seekThreshold ? .seek : .none
    }

    /** Where a group that started at [ticks] at server time [when] is at server time [now]. */
    static func groupPosition(ticks: Int64?, when: Date, now: Date) -> Double {
        Ticks.seconds(ticks ?? 0) + now.timeIntervalSince(when)
    }
}

// --------------------------------------------------------------------- API --

private struct GroupName: Encodable {
    let name: String
    enum CodingKeys: String, CodingKey { case name = "GroupName" }
}

private struct GroupRef: Encodable {
    let id: String
    enum CodingKeys: String, CodingKey { case id = "GroupId" }
}

private struct NewQueue: Encodable {
    let queue: [String]
    let position: Int
    let startTicks: Int64
    enum CodingKeys: String, CodingKey { case queue = "PlayingQueue", position = "PlayingItemPosition", startTicks = "StartPositionTicks" }
}

private struct PositionBody: Encodable {
    let ticks: Int64
    enum CodingKeys: String, CodingKey { case ticks = "PositionTicks" }
}

private struct PlaylistItemBody: Encodable {
    let id: String
    enum CodingKeys: String, CodingKey { case id = "PlaylistItemId" }
}

private struct PingBody: Encodable {
    let ping: Int64
    enum CodingKeys: String, CodingKey { case ping = "Ping" }
}

/** Ready or buffering: where this player is, at server time [when]. */
struct SyncPlayReport: Encodable, Equatable {
    var when: Date
    var positionTicks: Int64
    var isPlaying: Bool
    var playlistItemId: String

    enum CodingKeys: String, CodingKey {
        case when = "When", positionTicks = "PositionTicks", isPlaying = "IsPlaying", playlistItemId = "PlaylistItemId"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ServerDate.format(when), forKey: .when)
        try c.encode(positionTicks, forKey: .positionTicks)
        try c.encode(isPlaying, forKey: .isPlaying)
        try c.encode(playlistItemId, forKey: .playlistItemId)
    }
}

struct UtcTime: Decodable {
    var received: Date?
    var replied: Date?

    enum CodingKeys: String, CodingKey {
        case received = "RequestReceptionTime", replied = "ResponseTransmissionTime"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        received = ServerDate.parse(c.lenient(String.self, .received))
        replied = ServerDate.parse(c.lenient(String.self, .replied))
    }
}

extension JellyfinClient {
    /** The watch parties on the server that this user can join. */
    func syncPlayGroups() async throws -> [SyncPlayGroup] {
        try await get([SyncPlayGroup].self, "/SyncPlay/List", timeout: 15)
    }

    func syncPlayCreate(name: String) async throws {
        try await data("POST", "/SyncPlay/New", body: try JSONEncoder().encode(GroupName(name: name)), timeout: 15)
    }

    func syncPlayJoin(_ groupId: String) async throws {
        try await data("POST", "/SyncPlay/Join", body: try JSONEncoder().encode(GroupRef(id: groupId)), timeout: 15)
    }

    func syncPlayLeave() async throws {
        try await data("POST", "/SyncPlay/Leave", timeout: 15)
    }

    /** Play [ids] for everyone, from the one at [position], [startTicks] in. */
    func syncPlaySetQueue(_ ids: [String], position: Int, startTicks: Int64) async throws {
        try await data("POST", "/SyncPlay/SetNewQueue", body: try JSONEncoder().encode(NewQueue(queue: ids, position: position, startTicks: startTicks)), timeout: 15)
    }

    func syncPlayUnpause() async throws {
        try await data("POST", "/SyncPlay/Unpause", timeout: 15)
    }

    func syncPlayPause() async throws {
        try await data("POST", "/SyncPlay/Pause", timeout: 15)
    }

    func syncPlayStop() async throws {
        try await data("POST", "/SyncPlay/Stop", timeout: 15)
    }

    func syncPlaySeek(ticks: Int64) async throws {
        try await data("POST", "/SyncPlay/Seek", body: try JSONEncoder().encode(PositionBody(ticks: max(0, ticks))), timeout: 15)
    }

    func syncPlayNext(after playlistItemId: String) async throws {
        try await data("POST", "/SyncPlay/NextItem", body: try JSONEncoder().encode(PlaylistItemBody(id: playlistItemId)), timeout: 15)
    }

    func syncPlayPrevious(before playlistItemId: String) async throws {
        try await data("POST", "/SyncPlay/PreviousItem", body: try JSONEncoder().encode(PlaylistItemBody(id: playlistItemId)), timeout: 15)
    }

    func syncPlaySetItem(_ playlistItemId: String) async throws {
        try await data("POST", "/SyncPlay/SetPlaylistItem", body: try JSONEncoder().encode(PlaylistItemBody(id: playlistItemId)), timeout: 15)
    }

    func syncPlayReady(_ report: SyncPlayReport) async throws {
        try await data("POST", "/SyncPlay/Ready", body: try JSONEncoder().encode(report), timeout: 15)
    }

    func syncPlayBuffering(_ report: SyncPlayReport) async throws {
        try await data("POST", "/SyncPlay/Buffering", body: try JSONEncoder().encode(report), timeout: 15)
    }

    /** Tell the server how long messages take to get here (milliseconds), so it schedules with room for them. */
    func syncPlayPing(milliseconds: Int64) async throws {
        try await data("POST", "/SyncPlay/Ping", body: try JSONEncoder().encode(PingBody(ping: max(0, milliseconds))), timeout: 15)
    }

    /** One measurement of the server's clock. */
    func measureTime() async throws -> TimeSync.Measurement {
        let sent = Date()
        let data = try await data("GET", "/GetUtcTime", timeout: 10)
        let answered = Date()
        let time = try Self.decode(UtcTime.self, data)
        guard let received = time.received, let replied = time.replied else {
            throw JellyfinError.decoding("The server's time couldn't be read.")
        }
        return TimeSync.Measurement(sent: sent, received: received, replied: replied, answered: answered)
    }

    /** The server's WebSocket, for this device and sign-in: where SyncPlay's commands arrive. */
    func socketURL() -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = components.scheme?.lowercased() == "https" ? "wss" : "ws"
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        components.path = path + "/socket"
        var query = [URLQueryItem(name: "deviceId", value: info.deviceId)]
        if let token { query.append(URLQueryItem(name: "ApiKey", value: token)) }
        components.queryItems = query
        return components.url
    }
}
