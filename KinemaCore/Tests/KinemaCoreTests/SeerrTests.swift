import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import KinemaCore

final class SeerrTests: XCTestCase {
    func testReadsSearchResultsAndLeavesPeopleOut() throws {
        let json = #"""
        {"page":1,"totalPages":3,"totalResults":42,"results":[
          {"id":603,"mediaType":"movie","title":"The Matrix","releaseDate":"1999-03-31","posterPath":"/f89U3ADr1oiB1s9GkdPOEpXUk5H.jpg","overview":"A hacker…","voteAverage":8.2,
           "mediaInfo":{"id":12,"tmdbId":603,"status":5,"seasons":[]}},
          {"id":1399,"mediaType":"tv","name":"Game of Thrones","firstAirDate":"2011-04-17","posterPath":"/u3bZgnGQ9T01sWNhyveQz0wH0Hl.jpg",
           "mediaInfo":{"status":4,"seasons":[{"seasonNumber":1,"status":5},{"seasonNumber":2,"status":2}]}},
          {"id":6384,"mediaType":"person","name":"Keanu Reeves","profilePath":"/x.jpg"},
          {"id":2,"mediaType":"tv","name":"No info yet"}
        ]}
        """#
        struct Page: Decodable { let results: [Lenient<SeerrTitle>] }
        let titles = try JSONDecoder().decode(Page.self, from: Data(json.utf8)).results.compactMap(\.value)
        XCTAssertEqual(titles.map(\.name), ["The Matrix", "Game of Thrones", "No info yet"])
        let matrix = titles[0]
        XCTAssertEqual(matrix.kind, .movie)
        XCTAssertEqual(matrix.tmdbId, 603)
        XCTAssertEqual(matrix.year, "1999")
        XCTAssertEqual(matrix.status, .available)
        XCTAssertFalse(matrix.status.requestable)
        XCTAssertEqual(matrix.posterURL()?.absoluteString, "https://image.tmdb.org/t/p/w342/f89U3ADr1oiB1s9GkdPOEpXUk5H.jpg")
        XCTAssertEqual(matrix.id, "movie-603")
        let got = titles[1]
        XCTAssertEqual(got.kind, .tv)
        XCTAssertEqual(got.status, .partiallyAvailable)
        XCTAssertTrue(got.status.requestable)
        XCTAssertEqual(got.mediaInfo?.seasons.map(\.status), [.available, .pending])
        XCTAssertEqual(titles[2].status, .unknown)
        XCTAssertNil(titles[2].posterURL())
        XCTAssertNil(titles[2].year)
    }

    func testReadsAShowsSeasons() throws {
        let json = #"""
        {"id":1399,"name":"Game of Thrones","firstAirDate":"2011-04-17",
         "seasons":[{"seasonNumber":0,"episodeCount":5,"name":"Specials"},{"seasonNumber":2,"episodeCount":10,"name":"Season 2"},{"seasonNumber":1,"episodeCount":10,"name":"Season 1"},{"seasonNumber":3,"episodeCount":10}],
         "mediaInfo":{"status":4,"seasons":[{"seasonNumber":1,"status":5},{"seasonNumber":2,"status":3},{"seasonNumber":3,"status":1}]}}
        """#
        let show = try JSONDecoder().decode(SeerrShow.self, from: Data(json.utf8))
        XCTAssertEqual(show.title.kind, .tv)
        XCTAssertEqual(show.title.name, "Game of Thrones")
        XCTAssertEqual(show.seasons.map(\.seasonNumber), [1, 2, 3])
        XCTAssertNil(show.seasons[2].name)
        XCTAssertEqual(show.unavailableSeasons, [1, 2])

        let movie = try JSONDecoder().decode(SeerrTitle.self, from: Data(#"{"id":603,"title":"The Matrix","releaseDate":"1999-03-31"}"#.utf8))
        XCTAssertEqual(movie.kind, .movie)
    }

    func testReadsRequests() throws {
        let json = #"""
        {"pageInfo":{"pages":1,"results":3},"results":[
          {"id":7,"status":1,"createdAt":"2026-12-13T10:00:00.000Z","type":"movie","media":{"id":1,"tmdbId":603,"mediaType":"movie","status":2},"seasons":[]},
          {"id":8,"status":2,"createdAt":"2026-12-12T10:00:00.000Z","type":"tv","media":{"tmdbId":1399,"mediaType":"tv","status":3},"seasons":[{"id":1,"seasonNumber":3,"status":2},{"id":2,"seasonNumber":2,"status":2}]},
          {"id":9,"status":2,"media":{"tmdbId":5,"mediaType":"movie","status":5}}
        ]}
        """#
        struct Page: Decodable { let results: [SeerrRequest] }
        let requests = try JSONDecoder().decode(Page.self, from: Data(json.utf8)).results
        XCTAssertEqual(requests.map(\.id), [7, 8, 9])
        XCTAssertEqual(requests[0].kind, .movie)
        XCTAssertEqual(requests[0].tmdbId, 603)
        XCTAssertEqual(requests[0].label, "Waiting for approval")
        XCTAssertNotNil(requests[0].createdAt)
        XCTAssertEqual(requests[1].kind, .tv)
        XCTAssertEqual(requests[1].seasons, [2, 3])
        XCTAssertEqual(requests[1].label, "Approved, on its way")
        XCTAssertEqual(requests[2].label, "Available")
    }

    func testEncodesQueriesTheWaySeerrWantsThem() throws {
        let client = SeerrClient(baseURL: URL(string: "https://requests.example.org/")!)
        let url = try XCTUnwrap(client.url("/search", [("query", "Amélie & Co: (2001)!"), ("page", "1")]))
        XCTAssertEqual(url.absoluteString, "https://requests.example.org/api/v1/search?query=Am%C3%A9lie%20%26%20Co%3A%20%282001%29%21&page=1")
    }

    func testTriesTheLikelyAddresses() {
        XCTAssertEqual(SeerrClient.candidates("requests.example.org").map(\.absoluteString), [
            "https://requests.example.org", "http://requests.example.org", "http://requests.example.org:5055",
        ])
        XCTAssertEqual(SeerrClient.candidates("192.168.1.10:5055/").map(\.absoluteString), ["https://192.168.1.10:5055", "http://192.168.1.10:5055"])
        XCTAssertEqual(SeerrClient.candidates("https://seerr.example.org/").map(\.absoluteString), ["https://seerr.example.org"])
        XCTAssertEqual(SeerrClient.candidates("  "), [])
    }

    func testKeepsTheSessionCookie() throws {
        let url = URL(string: "https://requests.example.org/api/v1/auth/jellyfin")!
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Set-Cookie": "connect.sid=s%3Aabc.def; Path=/; Expires=Sun, 12 Jan 2027 10:00:00 GMT; HttpOnly; SameSite=Lax",
        ]))
        XCTAssertEqual(SeerrClient.sessionCookie(response), "connect.sid=s%3Aabc.def")
        let none = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:]))
        XCTAssertNil(SeerrClient.sessionCookie(none))
    }

    func testReadsTheUser() throws {
        let user = try JSONDecoder().decode(SeerrUser.self, from: Data(#"{"id":3,"displayName":"","jellyfinUsername":"ana","email":"a@example.org"}"#.utf8))
        XCTAssertEqual(user.id, 3)
        XCTAssertEqual(user.displayName, "ana")
    }
}
