import Foundation
import Observation

/** A server outside the home network that only answers without HTTPS: a password would go there readable. */
struct PlainConnection: Error {
    let host: String

    static let title = "This connection isn't encrypted"
    var message: String {
        "Kinema can only reach \(host) without HTTPS. On the way there, others could read your password and what you watch. Better: set up HTTPS for the server, or connect through a VPN."
    }
}

/** The Seerr (or Jellyseerr) server set up for one Jellyfin account. */
struct RequestServer: Codable, Hashable {
    var url: String
    var userName: String
    var userId: Int?
    var version: String?
    var usesApiKey: Bool
}

/**
 * Requests for films and shows the Jellyfin server doesn't have, through
 * Seerr. Set up per Jellyfin account: the address and who it's signed in
 * as in UserDefaults, the session cookie (or API key) in the Keychain.
 */
@MainActor
@Observable
final class RequestsStore {
    @ObservationIgnored private unowned let graph: AppGraph

    /** The Seerr server for the account in use, if set up. */
    private(set) var server: RequestServer?
    /** Seerr ended the session: sign in again. */
    private(set) var needsSignIn = false
    /** Bumped after a request, so lists load again. */
    private(set) var version = 0

    init(graph: AppGraph) {
        self.graph = graph
        reload()
    }

    private var profileId: String? { graph.auth.active?.id }
    private func defaultsKey(_ id: String) -> String { "requests.server.\(id)" }
    private func keychainKey(_ id: String) -> String { "seerr|\(id)" }

    /** Read the setup for the account in use (after switching accounts too). */
    func reload() {
        needsSignIn = false
        guard let id = profileId, let data = UserDefaults.standard.data(forKey: defaultsKey(id)),
              let stored = try? JSONDecoder().decode(RequestServer.self, from: data)
        else {
            server = nil
            return
        }
        server = stored
        needsSignIn = Keychain.get(keychainKey(id)) == nil
    }

    var isSetUp: Bool { server != nil && !needsSignIn }

    var client: SeerrClient? {
        guard let server, let id = profileId, let url = URL(string: server.url), let secret = Keychain.get(keychainKey(id)) else { return nil }
        return SeerrClient(baseURL: url, credential: server.usesApiKey ? .apiKey(secret) : .session(secret))
    }

    // ---------------------------------------------------------- setting up --

    /** Find Seerr at [address] and sign in with the Jellyfin account [username]. */
    func signIn(address: String, username: String, password: String, allowPlain: Bool = false) async throws {
        guard let id = profileId else { return }
        let (url, status) = try await SeerrClient.probe(address)
        guard allowPlain || LocalAddress.isSafe(url) else { throw PlainConnection(host: url.host ?? address) }
        let (user, credential) = try await SeerrClient(baseURL: url).signIn(jellyfinUser: username, password: password)
        guard case .session(let cookie) = credential else { return }
        save(RequestServer(url: url.absoluteString, userName: user.displayName, userId: user.id, version: status.version, usesApiKey: false), secret: cookie, for: id)
    }

    /** Find Seerr at [address] and use an API key from its settings. */
    func useApiKey(address: String, key: String, allowPlain: Bool = false) async throws {
        guard let id = profileId else { return }
        let (url, status) = try await SeerrClient.probe(address)
        guard allowPlain || LocalAddress.isSafe(url) else { throw PlainConnection(host: url.host ?? address) }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = try await SeerrClient(baseURL: url, credential: .apiKey(trimmed)).me()
        save(RequestServer(url: url.absoluteString, userName: user.displayName, userId: user.id, version: status.version, usesApiKey: true), secret: trimmed, for: id)
    }

    private func save(_ server: RequestServer, secret: String, for id: String) {
        // Another account was chosen while Seerr answered: this stays with its own.
        defer { if id != profileId { reload() } }
        Keychain.set(secret, for: keychainKey(id))
        if let data = try? JSONEncoder().encode(server) { UserDefaults.standard.set(data, forKey: defaultsKey(id)) }
        self.server = server
        needsSignIn = false
        version += 1
    }

    /** Forget Seerr for this account (the session is ended there too). */
    func signOut() {
        guard let id = profileId else { return }
        forget(id)
        version += 1
    }

    /** Forget Seerr for the account [id], in use or not, and end the session there. */
    func forget(_ id: String) {
        if let data = UserDefaults.standard.data(forKey: defaultsKey(id)), let stored = try? JSONDecoder().decode(RequestServer.self, from: data),
           !stored.usesApiKey, let url = URL(string: stored.url), let cookie = Keychain.get(keychainKey(id)) {
            let client = SeerrClient(baseURL: url, credential: .session(cookie))
            Task { await client.signOut() }
        }
        Keychain.delete(keychainKey(id))
        UserDefaults.standard.removeObject(forKey: defaultsKey(id))
        if id == profileId {
            server = nil
            needsSignIn = false
        }
    }

    /** Seerr said the session is over: keep the address, ask to sign in again. */
    private func sessionEnded() {
        guard let id = profileId else { return }
        Keychain.delete(keychainKey(id))
        needsSignIn = true
    }

    /** Run [work] against Seerr, noticing when the session has ended. */
    func run<T>(_ work: (SeerrClient) async throws -> T) async throws -> T {
        guard let client else { throw SeerrError.signedOut }
        do {
            return try await work(client)
        } catch SeerrError.signedOut {
            sessionEnded()
            throw SeerrError.signedOut
        }
    }

    // ------------------------------------------------------------ requests --

    func search(_ query: String) async throws -> [SeerrTitle] {
        try await run { try await $0.search(query, language: Self.language) }
    }

    func request(_ title: SeerrTitle, seasons: [Int] = []) async throws {
        try await run { try await $0.request(title, seasons: seasons) }
        version += 1
    }

    func myRequests() async throws -> [SeerrRequest] {
        let userId = server?.userId
        return try await run { try await $0.requests(of: userId) }
    }

    func cancel(_ request: SeerrRequest) async throws {
        try await run { try await $0.cancel(request.id) }
        version += 1
    }

    /** The phone's language for titles and overviews, as TMDB names it ("de", "pt-BR"). */
    static var language: String? {
        guard let code = Locale.preferredLanguages.first else { return nil }
        let parts = code.split(separator: "-")
        guard let first = parts.first else { return nil }
        if parts.count > 1, let region = parts.last, region.count == 2 { return "\(first)-\(region)" }
        return String(first)
    }
}
