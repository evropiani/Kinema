import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Requests for films and shows the server doesn't have, through Seerr
// (Jellyseerr and Overseerr merged into Seerr in 2026; all three speak the
// same /api/v1). Jellyfin has no requests of its own. Kinema signs in to
// Seerr with the Jellyfin account (or an API key) and keeps Seerr's session
// cookie, then searches, requests and lists the user's requests.

enum SeerrError: LocalizedError, Equatable {
    case invalidAddress
    case notSeerr
    case signInFailed
    case notAllowed(String?)
    case signedOut
    case server(Int, String?)
    case network(String)
    case decoding

    var errorDescription: String? {
        switch self {
        case .invalidAddress: return "That doesn't look like an address."
        case .notSeerr: return "There's a server there, but it doesn't answer like Jellyseerr or Seerr."
        case .signInFailed: return "Seerr didn't accept the sign-in. Check the username and password."
        case .notAllowed(let message): return message.map { "Seerr says: \($0)" } ?? "Your account isn't allowed to do that on Seerr."
        case .signedOut: return "Seerr signed you out. Sign in again in Settings → Requests."
        case .server(let status, let message):
            if let message, !message.isEmpty { return "Seerr answered with an error (\(status)): \(message)" }
            return "Seerr answered with an error (\(status))."
        case .network(let message): return message
        case .decoding: return "Seerr's answer couldn't be read."
        }
    }
}

/** How Kinema signs in to Seerr. */
enum SeerrCredential: Equatable {
    /** The session cookie from signing in with a Jellyfin (or Seerr) account. */
    case session(String)
    /** An API key from Seerr's settings (acts as its owner, usually the admin). */
    case apiKey(String)
}

/** Whether a title is there, coming or asked for (Seerr's media status). */
enum SeerrMediaStatus: Int, Codable, Hashable {
    case unknown = 1, pending, processing, partiallyAvailable, available, blocklisted, deleted

    var label: String? {
        switch self {
        case .unknown, .deleted: return nil
        case .pending: return "Requested"
        case .processing: return "Coming soon"
        case .partiallyAvailable: return "Partly available"
        case .available: return "Available"
        case .blocklisted: return "Blocked"
        }
    }

    /** Whether it can still be asked for. */
    var requestable: Bool {
        switch self {
        case .unknown, .deleted, .partiallyAvailable: return true
        default: return false
        }
    }
}

/** A request's own state (Seerr's request status). */
enum SeerrRequestStatus: Int, Codable, Hashable {
    case pending = 1, approved, declined, failed, completed

    var label: String {
        switch self {
        case .pending: return "Waiting for approval"
        case .approved: return "Approved"
        case .declined: return "Declined"
        case .failed: return "Failed"
        case .completed: return "Available"
        }
    }
}

struct SeerrSeasonStatus: Decodable, Hashable {
    var seasonNumber: Int
    var status: SeerrMediaStatus

    enum CodingKeys: String, CodingKey { case seasonNumber, status }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seasonNumber = c.int(.seasonNumber) ?? 0
        status = c.int(.status).flatMap(SeerrMediaStatus.init(rawValue:)) ?? .unknown
    }
}

/** What Seerr knows of a title on the media server: its status, and per season for shows. */
struct SeerrMediaInfo: Decodable, Hashable {
    var id: Int?
    var tmdbId: Int?
    var mediaType: String?
    var status: SeerrMediaStatus
    var seasons: [SeerrSeasonStatus]

    enum CodingKeys: String, CodingKey { case id, tmdbId, mediaType, status, seasons }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.int(.id)
        tmdbId = c.int(.tmdbId)
        mediaType = c.lenient(String.self, .mediaType)
        status = c.int(.status).flatMap(SeerrMediaStatus.init(rawValue:)) ?? .unknown
        seasons = c.lenient([SeerrSeasonStatus].self, .seasons) ?? []
    }
}

/** A film or show from Seerr's search (TMDB's data). */
struct SeerrTitle: Decodable, Hashable, Identifiable {
    enum Kind: String, Hashable { case movie, tv }

    var tmdbId: Int
    var kind: Kind
    var name: String
    var date: String?
    var posterPath: String?
    var backdropPath: String?
    var overview: String?
    var rating: Double?
    var mediaInfo: SeerrMediaInfo?

    var id: String { "\(kind.rawValue)-\(tmdbId)" }

    enum CodingKeys: String, CodingKey {
        case id, mediaType, title, name, releaseDate, firstAirDate, posterPath, backdropPath, overview, voteAverage, mediaInfo
    }

    init(tmdbId: Int, kind: Kind, name: String, date: String? = nil, posterPath: String? = nil, mediaInfo: SeerrMediaInfo? = nil) {
        self.tmdbId = tmdbId
        self.kind = kind
        self.name = name
        self.date = date
        self.posterPath = posterPath
        self.mediaInfo = mediaInfo
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = c.int(.id) else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "No id")
        }
        tmdbId = id
        let type = c.lenient(String.self, .mediaType)
        let title = c.lenient(String.self, .title)
        let showName = c.lenient(String.self, .name)
        // Search results say what they are; details pages don't, but films have a title and shows a name.
        switch type {
        case "movie": kind = .movie
        case "tv": kind = .tv
        case nil: kind = title != nil ? .movie : .tv
        default:
            throw DecodingError.dataCorruptedError(forKey: .mediaType, in: c, debugDescription: "Not a film or show")
        }
        name = (kind == .movie ? title : showName) ?? title ?? showName ?? ""
        date = c.lenient(String.self, kind == .movie ? .releaseDate : .firstAirDate)
        posterPath = c.lenient(String.self, .posterPath)
        backdropPath = c.lenient(String.self, .backdropPath)
        overview = c.lenient(String.self, .overview)
        rating = c.number(.voteAverage)
        mediaInfo = c.lenient(SeerrMediaInfo.self, .mediaInfo)
    }

    var year: String? {
        guard let date, date.count >= 4 else { return nil }
        return String(date.prefix(4))
    }

    var status: SeerrMediaStatus { mediaInfo?.status ?? .unknown }

    /** A poster from TMDB, [width] pixels wide (92, 154, 185, 342, 500, 780). */
    func posterURL(width: Int = 342) -> URL? {
        guard let posterPath, !posterPath.isEmpty else { return nil }
        return URL(string: "https://image.tmdb.org/t/p/w\(width)\(posterPath.hasPrefix("/") ? "" : "/")\(posterPath)")
    }
}

/** A list of search or discover results. */
private struct SeerrPage: Decodable {
    var results: [SeerrTitle]
    var totalPages: Int?

    enum CodingKeys: String, CodingKey { case results, totalPages }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // People and collections come in the same list; they're left out.
        let raw = (try? c.decode([Lenient<SeerrTitle>].self, forKey: .results)) ?? []
        results = raw.compactMap(\.value)
        totalPages = c.int(.totalPages)
    }
}

/** One element of a list that may fail to decode on its own, without failing the list. */
struct Lenient<T: Decodable>: Decodable {
    var value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

/** A show's seasons, for choosing which to request. */
struct SeerrShow: Decodable {
    struct Season: Decodable, Hashable {
        var seasonNumber: Int
        var episodeCount: Int
        var name: String?

        enum CodingKeys: String, CodingKey { case seasonNumber, episodeCount, name }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            seasonNumber = c.int(.seasonNumber) ?? 0
            episodeCount = c.int(.episodeCount) ?? 0
            name = c.lenient(String.self, .name)
        }
    }

    var title: SeerrTitle
    var seasons: [Season]

    enum CodingKeys: String, CodingKey { case seasons }

    init(from decoder: Decoder) throws {
        title = try SeerrTitle(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Specials (season 0) aren't requested.
        seasons = (c.lenient([Season].self, .seasons) ?? []).filter { $0.seasonNumber > 0 }.sorted { $0.seasonNumber < $1.seasonNumber }
    }

    /** Seasons already there, coming or asked for. */
    var unavailableSeasons: Set<Int> {
        Set((title.mediaInfo?.seasons ?? []).filter { !$0.status.requestable }.map(\.seasonNumber))
    }
}

struct SeerrUser: Decodable, Hashable {
    var id: Int
    var displayName: String

    enum CodingKeys: String, CodingKey { case id, displayName, username, jellyfinUsername, email }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.int(.id) ?? 0
        displayName = [c.lenient(String.self, .displayName), c.lenient(String.self, .jellyfinUsername), c.lenient(String.self, .username), c.lenient(String.self, .email)]
            .compactMap { $0 }.first { !$0.isEmpty } ?? "Seerr user"
    }
}

/** One of the user's requests. */
struct SeerrRequest: Decodable, Hashable, Identifiable {
    var id: Int
    var status: SeerrRequestStatus
    var createdAt: Date?
    var tmdbId: Int?
    var kind: SeerrTitle.Kind
    var mediaStatus: SeerrMediaStatus
    var seasons: [Int]

    enum CodingKeys: String, CodingKey { case id, status, createdAt, media, seasons, type }
    private enum MediaKeys: String, CodingKey { case tmdbId, mediaType, status }
    private enum SeasonKeys: String, CodingKey { case seasonNumber }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.int(.id) ?? 0
        status = c.int(.status).flatMap(SeerrRequestStatus.init(rawValue:)) ?? .pending
        createdAt = ServerDate.parse(c.lenient(String.self, .createdAt))
        let media = try? c.nestedContainer(keyedBy: MediaKeys.self, forKey: .media)
        tmdbId = media?.int(.tmdbId)
        let type = media?.lenient(String.self, .mediaType) ?? c.lenient(String.self, .type)
        kind = type == "tv" ? .tv : .movie
        mediaStatus = media?.int(.status).flatMap(SeerrMediaStatus.init(rawValue:)) ?? .unknown
        var numbers: [Int] = []
        if var list = try? c.nestedUnkeyedContainer(forKey: .seasons) {
            while !list.isAtEnd {
                if let season = try? list.nestedContainer(keyedBy: SeasonKeys.self), let number = season.int(.seasonNumber) {
                    numbers.append(number)
                } else {
                    _ = try? list.decode(Lenient<Int>.self)
                }
            }
        }
        seasons = numbers.sorted()
    }

    /** What to show: available once it's there, else the request's own state. */
    var label: String {
        if mediaStatus == .available { return "Available" }
        if status == .approved && mediaStatus == .processing { return "Approved, on its way" }
        if status == .approved && mediaStatus == .partiallyAvailable { return "Partly available" }
        return status.label
    }
}

private struct SeerrRequestPage: Decodable {
    var results: [SeerrRequest]

    enum CodingKeys: String, CodingKey { case results }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        results = ((try? c.decode([Lenient<SeerrRequest>].self, forKey: .results)) ?? []).compactMap(\.value)
    }
}

/** Seerr's status: it's there, and which version. */
struct SeerrStatus: Decodable {
    var version: String?

    enum CodingKeys: String, CodingKey { case version }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.lenient(String.self, .version)
    }
}

/** Seerr's API, as much of it as Kinema uses. */
final class SeerrClient: @unchecked Sendable {
    let baseURL: URL
    let credential: SeerrCredential?
    let session: URLSession

    init(baseURL: URL, credential: SeerrCredential? = nil, session: URLSession = SeerrClient.makeSession()) {
        self.baseURL = baseURL
        self.credential = credential
        self.session = session
    }

    /** Cookies are handled by hand, so one account's session never leaks into another's. */
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }

    func with(_ credential: SeerrCredential) -> SeerrClient {
        SeerrClient(baseURL: baseURL, credential: credential, session: session)
    }

    // ------------------------------------------------------------ plumbing --

    /** RFC 3986's unreserved characters: Seerr refuses queries with anything else left as it is. */
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    func url(_ path: String, _ query: [(String, String)] = []) -> URL? {
        var base = baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        var text = base + "/api/v1" + path
        if !query.isEmpty {
            text += "?" + query.map { name, value in
                "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: Self.unreserved) ?? value)"
            }.joined(separator: "&")
        }
        return URL(string: text)
    }

    private func send(_ method: String, _ path: String, query: [(String, String)] = [], body: [String: Any]? = nil) async throws -> (Data, HTTPURLResponse) {
        guard let url = url(path, query) else { throw SeerrError.invalidAddress }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        switch credential {
        case .session(let cookie): request.setValue(cookie, forHTTPHeaderField: "Cookie")
        case .apiKey(let key): request.setValue(key, forHTTPHeaderField: "X-Api-Key")
        case nil: break
        }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .notConnectedToInternet: throw SeerrError.network("You're offline.")
            case .timedOut: throw SeerrError.network("Seerr took too long to answer.")
            case .cannotFindHost, .dnsLookupFailed: throw SeerrError.network("Couldn't find that server. Check the address.")
            case .cannotConnectToHost: throw SeerrError.network("Couldn't connect. Is Seerr running, and is the port right (usually 5055)?")
            case .cancelled: throw CancellationError()
            default: throw SeerrError.network(error.localizedDescription)
            }
        }
        guard let http = response as? HTTPURLResponse else { throw SeerrError.decoding }
        return (data, http)
    }

    private static func message(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (object["message"] as? String) ?? (object["error"] as? String)
    }

    private func checked(_ method: String, _ path: String, query: [(String, String)] = [], body: [String: Any]? = nil) async throws -> Data {
        let (data, http) = try await send(method, path, query: query, body: body)
        switch http.statusCode {
        case 200..<300: return data
        case 401: throw SeerrError.signedOut
        case 403:
            // Seerr answers 403 both when the session is gone and when the
            // user may not do this; asking who we are tells them apart.
            if path == "/auth/me" { throw SeerrError.signedOut }
            if let answer = try? await send("GET", "/auth/me"), answer.1.statusCode == 401 || answer.1.statusCode == 403 {
                throw SeerrError.signedOut
            }
            throw SeerrError.notAllowed(Self.message(data))
        default: throw SeerrError.server(http.statusCode, Self.message(data))
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw SeerrError.decoding }
    }

    // ------------------------------------------------------- finding it --

    /** The addresses worth trying for what was typed: as written with a scheme, else HTTPS, HTTP, and HTTP on Seerr's port. */
    static func candidates(_ input: String) -> [URL] {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return [] }
        while text.hasSuffix("/") { text.removeLast() }
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return URL(string: text).map { [$0] } ?? []
        }
        var result: [URL] = []
        if let https = URL(string: "https://" + text) { result.append(https) }
        if let http = URL(string: "http://" + text) { result.append(http) }
        let host = text.split(separator: "/").first.map(String.init) ?? text
        if !host.contains(":"), let port = URL(string: "http://" + host + ":5055" + text.dropFirst(host.count)) {
            result.append(port)
        }
        return result
    }

    func status() async throws -> SeerrStatus {
        let (data, http) = try await send("GET", "/status")
        guard http.statusCode == 200, let status = try? JSONDecoder().decode(SeerrStatus.self, from: data), status.version != nil else {
            throw SeerrError.notSeerr
        }
        return status
    }

    /** Find Seerr at [input], trying the likely addresses in turn. */
    static func probe(_ input: String) async throws -> (URL, SeerrStatus) {
        let candidates = candidates(input)
        guard !candidates.isEmpty else { throw SeerrError.invalidAddress }
        var firstError: Error?
        for url in candidates {
            do {
                let status = try await SeerrClient(baseURL: url).status()
                return (url, status)
            } catch {
                if error is CancellationError { throw error }
                if firstError == nil || (firstError as? SeerrError) == .notSeerr { firstError = error }
            }
        }
        throw firstError ?? SeerrError.notSeerr
    }

    // ------------------------------------------------------------- signing in --

    /**
     * Sign in with a Jellyfin account (Jellyseerr and Seerr). Returns the
     * user and the session cookie to keep.
     */
    func signIn(jellyfinUser username: String, password: String) async throws -> (SeerrUser, SeerrCredential) {
        let (data, http) = try await send("POST", "/auth/jellyfin", body: ["username": username, "password": password])
        switch http.statusCode {
        case 200..<300: break
        case 401: throw SeerrError.signInFailed
        case 403: throw SeerrError.notAllowed(Self.message(data) ?? "This Jellyfin account can't sign in to Seerr. An admin can import it under Users, or allow new Jellyfin sign-ins.")
        default: throw SeerrError.server(http.statusCode, Self.message(data))
        }
        guard let cookie = Self.sessionCookie(http) else { throw SeerrError.signInFailed }
        return (try decode(SeerrUser.self, data), .session(cookie))
    }

    /** The "connect.sid=…" pair from a sign-in answer. */
    static func sessionCookie(_ http: HTTPURLResponse) -> String? {
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let key = key as? String, let value = value as? String { headers[key] = value }
        }
        guard let url = http.url else { return nil }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: url)
        if let session = cookies.first(where: { $0.name == "connect.sid" }) ?? cookies.first {
            return "\(session.name)=\(session.value)"
        }
        return nil
    }

    /** Who this is signed in as; throws `signedOut` when the session ended. */
    func me() async throws -> SeerrUser {
        try decode(SeerrUser.self, try await checked("GET", "/auth/me"))
    }

    func signOut() async {
        _ = try? await send("POST", "/auth/logout")
    }

    // ---------------------------------------------------------- searching --

    func search(_ query: String, page: Int = 1, language: String? = nil) async throws -> [SeerrTitle] {
        var q = [("query", query), ("page", String(page))]
        if let language { q.append(("language", language)) }
        return try decode(SeerrPage.self, try await checked("GET", "/search", query: q)).results
    }

    /** What's popular now, to request from. */
    func trending(page: Int = 1) async throws -> [SeerrTitle] {
        try decode(SeerrPage.self, try await checked("GET", "/discover/trending", query: [("page", String(page))])).results
    }

    func movie(_ tmdbId: Int) async throws -> SeerrTitle {
        try decode(SeerrTitle.self, try await checked("GET", "/movie/\(tmdbId)"))
    }

    func show(_ tmdbId: Int) async throws -> SeerrShow {
        try decode(SeerrShow.self, try await checked("GET", "/tv/\(tmdbId)"))
    }

    func title(_ kind: SeerrTitle.Kind, _ tmdbId: Int) async throws -> SeerrTitle {
        kind == .movie ? try await movie(tmdbId) : try await show(tmdbId).title
    }

    // ---------------------------------------------------------- requesting --

    /** Ask for a film, or for [seasons] of a show (empty: all of them). */
    func request(_ title: SeerrTitle, seasons: [Int] = []) async throws {
        var body: [String: Any] = ["mediaType": title.kind.rawValue, "mediaId": title.tmdbId, "is4k": false]
        if title.kind == .tv { body["seasons"] = seasons.isEmpty ? ("all" as Any) : (seasons.sorted() as Any) }
        _ = try await checked("POST", "/request", body: body)
    }

    /** The user's requests, newest first. */
    func requests(of userId: Int?, take: Int = 50) async throws -> [SeerrRequest] {
        var q = [("take", String(take)), ("skip", "0"), ("sort", "added"), ("filter", "all")]
        if let userId { q.append(("requestedBy", String(userId))) }
        return try decode(SeerrRequestPage.self, try await checked("GET", "/request", query: q)).results
    }

    /** Withdraw a request still waiting for approval. */
    func cancel(_ requestId: Int) async throws {
        _ = try await checked("DELETE", "/request/\(requestId)")
    }
}
