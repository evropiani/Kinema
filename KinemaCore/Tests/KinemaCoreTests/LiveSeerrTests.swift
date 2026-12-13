import XCTest
@testable import KinemaCore

/**
 * Requests against a real Seerr. CI starts Jellyfin and Seerr in containers,
 * sets Seerr up with Jellyfin's admin and makes a second Jellyfin user, then
 * runs this as that user. Set KINEMA_SEERR_SERVER, KINEMA_SEERR_USER and
 * KINEMA_SEERR_PASSWORD to run it yourself.
 */
final class LiveSeerrTests: XCTestCase {
    func testRequestsAsAJellyfinUser() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["KINEMA_SEERR_SERVER"], let user = env["KINEMA_SEERR_USER"], let password = env["KINEMA_SEERR_PASSWORD"] else {
            throw XCTSkip("Set KINEMA_SEERR_SERVER, KINEMA_SEERR_USER and KINEMA_SEERR_PASSWORD")
        }

        // The address as someone would type it, without http:// or the port.
        let typed = address.replacingOccurrences(of: "http://", with: "").replacingOccurrences(of: ":5055", with: "")
        let (url, status) = try await SeerrClient.probe(typed)
        print("Seerr \(status.version ?? "?") at \(url)")

        do {
            _ = try await SeerrClient(baseURL: url).signIn(jellyfinUser: user, password: password + "x")
            XCTFail("A wrong password signed in")
        } catch {
            print("Wrong password: \(error.localizedDescription)")
        }

        let (me, credential) = try await SeerrClient(baseURL: url).signIn(jellyfinUser: user, password: password)
        print("Signed in as \(me.displayName) (\(me.id))")
        let client = SeerrClient(baseURL: url, credential: credential)
        let again = try await client.me()
        XCTAssertEqual(again.id, me.id)

        // A film, found the way Search finds it.
        let films = try await client.search("Amélie", language: "en")
        print("Search: " + films.prefix(5).map { "\($0.kind.rawValue) \($0.tmdbId) \($0.name) \($0.year ?? "")" }.joined(separator: ", "))
        let found = try XCTUnwrap(films.first { $0.kind == .movie })
        XCTAssertNotNil(found.posterURL())
        let film = try await client.movie(found.tmdbId)
        XCTAssertEqual(film.tmdbId, found.tmdbId)
        XCTAssertTrue(film.status.requestable)

        // A show and its seasons.
        let shows = try await client.search("Severance")
        let showHit = try XCTUnwrap(shows.first { $0.kind == .tv })
        let show = try await client.show(showHit.tmdbId)
        print("\(show.title.name): seasons \(show.seasons.map(\.seasonNumber)), missing \(show.unavailableSeasons.sorted())")
        XCTAssertFalse(show.seasons.isEmpty)
        XCTAssertFalse(show.seasons.contains { $0.seasonNumber == 0 })

        let trending = try await client.trending()
        XCTAssertFalse(trending.isEmpty)

        // Request both, see them in the list, then withdraw them.
        try await client.request(film)
        try await client.request(show.title, seasons: [1])
        let mine = try await client.requests(of: me.id)
        print("Requests: " + mine.map { "\($0.id) \($0.kind.rawValue) \($0.tmdbId ?? 0) \($0.status.label) seasons \($0.seasons)" }.joined(separator: "; "))
        XCTAssertTrue(mine.contains { $0.kind == .movie && $0.tmdbId == film.tmdbId })
        XCTAssertTrue(mine.contains { $0.kind == .tv && $0.tmdbId == show.title.tmdbId && $0.seasons == [1] })

        let requested = try await client.movie(film.tmdbId)
        print("After the request the film is \(requested.status) (\(requested.status.label ?? "-"))")
        XCTAssertFalse(requested.status.requestable)

        for request in mine { try await client.cancel(request.id) }
        let left = try await client.requests(of: me.id)
        XCTAssertTrue(left.isEmpty, "Still there: \(left.map(\.id))")

        await client.signOut()
        do {
            _ = try await client.me()
            XCTFail("Still signed in after signing out")
        } catch {
            XCTAssertEqual(error as? SeerrError, .signedOut)
        }
    }
}
