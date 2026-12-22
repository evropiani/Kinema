import XCTest
@testable import KinemaCore

/** The Downloads tab: its folders and order, picking, and what's told to the server about watching. */
final class DownloadTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func film(_ id: String, _ name: String, bytes: Int64 = 0, added: Double = 0, played: Bool = false) -> DownloadRecord {
        var item = Item(id: id, name: name, type: "Movie")
        item.userData = UserData(played: played)
        return record(item, bytes, added)
    }

    private func episode(_ id: String, show: String, season: Int?, number: Int?, bytes: Int64 = 0, added: Double = 0) -> DownloadRecord {
        var item = Item(id: id, name: "Episode \(number ?? 0)", type: "Episode")
        item.seriesId = "id-\(show)"
        item.seriesName = show
        item.parentIndexNumber = season
        item.indexNumber = number
        return record(item, bytes, added)
    }

    private func record(_ item: Item, _ bytes: Int64, _ added: Double) -> DownloadRecord {
        var record = DownloadRecord(id: item.id, profileId: "me", item: item, mediaSourceId: nil, kind: .original, quality: .original)
        record.state = .done
        record.bytes = bytes
        record.createdAt = start.addingTimeInterval(added)
        return record
    }

    // ------------------------------------------------------------- folders --

    func testPutsShowsInFoldersBySeason() {
        var named = episode("p", show: "Pilot", season: 3, number: 1)
        named.item.seasonName = "The Last Season"
        let records = [
            episode("d", show: "Dark", season: 2, number: 1), episode("c", show: "Dark", season: 1, number: 10),
            episode("b", show: "Dark", season: 1, number: 2), episode("x", show: "Dark", season: 0, number: 1),
            episode("n", show: "Dark", season: nil, number: nil), named, film("f", "A Film"),
        ]
        let shows = DownloadShelf.shows(records, sort: .name)
        XCTAssertEqual(shows.map(\.name), ["Dark", "Pilot"])
        XCTAssertEqual(shows[0].id, "id-Dark")
        XCTAssertEqual(shows[0].seasons.map(\.name), ["Season 1", "Season 2", "Specials", "Other Episodes"])
        XCTAssertEqual(shows[0].seasons[0].records.map(\.id), ["b", "c"], "by number, not by text")
        XCTAssertEqual(shows[0].records.count, 5)
        XCTAssertEqual(shows[1].seasons.map(\.name), ["The Last Season"])
        XCTAssertEqual(DownloadShelf.films(records, sort: .newest).map(\.id), ["f"])
    }

    func testSortsByNewestNameAndSize() {
        let films = [
            film("1", "The Zebra", bytes: 10, added: 3), film("2", "An Apple", bytes: 30, added: 1), film("3", "Movie 10", bytes: 20, added: 2),
            film("4", "Movie 9", bytes: 20, added: 2),
        ]
        XCTAssertEqual(DownloadShelf.films(films, sort: .newest).map(\.id), ["1", "4", "3", "2"])
        XCTAssertEqual(DownloadShelf.films(films, sort: .name).map(\.id), ["2", "4", "3", "1"], "articles left out, numbers as numbers")
        XCTAssertEqual(DownloadShelf.films(films, sort: .size).map(\.id), ["2", "4", "3", "1"])
        // A show is as big as all its episodes, and as new as the last one.
        let shows = [
            episode("a", show: "Small", season: 1, number: 1, bytes: 15, added: 9),
            episode("b", show: "Big", season: 1, number: 1, bytes: 10, added: 1), episode("c", show: "Big", season: 2, number: 1, bytes: 10, added: 2),
        ]
        XCTAssertEqual(DownloadShelf.shows(shows, sort: .size).map(\.name), ["Big", "Small"])
        XCTAssertEqual(DownloadShelf.shows(shows, sort: .newest).map(\.name), ["Small", "Big"])
        XCTAssertEqual(DownloadShelf.sortName("The "), "the ")
    }

    func testFiltersByWatched() {
        XCTAssertTrue(DownloadFilter.all.allows(watched: true) && DownloadFilter.all.allows(watched: false))
        XCTAssertTrue(DownloadFilter.unwatched.allows(watched: false))
        XCTAssertFalse(DownloadFilter.unwatched.allows(watched: true))
        XCTAssertFalse(DownloadFilter.watched.allows(watched: false))
    }

    func testPicksWholeFolders() {
        var selection = DownloadSelection()
        let season = ["1", "2", "3"]
        XCTAssertEqual(selection.mark(season), .none)
        selection.toggle(["2"])
        XCTAssertEqual(selection.mark(season), .some)
        selection.toggle(season)
        XCTAssertEqual(selection.mark(season), .all, "picking a folder picks the rest of it")
        selection.toggle(["9"])
        selection.toggle(season)
        XCTAssertEqual(selection.ids, ["9"])
        XCTAssertEqual(selection.mark([]), .none)
    }

    func testRemembersTheOrder() {
        XCTAssertEqual(try? JSONDecoder().decode(Settings.self, from: Data(#"{"downloadSort":"size"}"#.utf8)).downloadSort, .size)
        XCTAssertEqual(try? JSONDecoder().decode(Settings.self, from: Data(#"{"downloadSort":"sideways"}"#.utf8)).downloadSort, .newest)
    }

    // ------------------------------------------------------------- watched --

    func testCountsAsWatchedLikeTheServer() {
        let duration = 1000.0
        XCTAssertEqual(WatchedNote.isWatched(ticks: Ticks.from(950), duration: duration), true)
        XCTAssertEqual(WatchedNote.isWatched(ticks: Ticks.from(500), duration: duration), false)
        XCTAssertNil(WatchedNote.isWatched(ticks: Ticks.from(20), duration: duration), "only a look")
        XCTAssertNil(WatchedNote.isWatched(ticks: 0, duration: 0))
    }

    func testKeepsWatchingUntilTheServerKnows() throws {
        var download = film("1", "A Film")
        XCTAssertFalse(download.isWatched)
        XCTAssertNil(download.watchedNote)
        download.watched(ticks: 500, played: false, at: start)
        XCTAssertEqual(download.resumeTicks, 500)
        XCTAssertEqual(download.watchedNote, WatchedNote(id: "1", profileId: "me", positionTicks: 500, played: false, at: start))
        download.watched(ticks: 990, played: true, marked: true, at: start)
        XCTAssertTrue(download.isWatched)
        XCTAssertEqual(download.resumeTicks, 0)
        XCTAssertEqual(download.watchedNote?.marked, true)

        // It survives being written down, dates as the app writes them.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(DownloadRecord.self, from: encoder.encode(download)).watchedNote, download.watchedNote)

        // The server has the last word once told.
        download.settled(UserData(playbackPositionTicks: 700))
        XCTAssertFalse(download.isWatched)
        XCTAssertEqual(download.resumeTicks, 700)
        XCTAssertNil(download.watchedNote)
    }

    func testReadsDownloadsFromOlderVersions() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var download = film("1", "A Film")
        download.watched(ticks: 0, played: true, at: start)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(download)) as? [String: Any])
        json["localWatchedAt"] = nil
        json["localMarked"] = nil
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let old = try decoder.decode(DownloadRecord.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(old.isWatched)
        let note = try XCTUnwrap(old.watchedNote)
        XCTAssertNil(note.at)
        // Not known when, so it's told whatever the server has.
        XCTAssertFalse(note.isOutdated(by: UserData(played: false)))
    }

    func testLeavesWhatWasWatchedLaterElsewhere() {
        let note = WatchedNote(id: "1", profileId: "me", positionTicks: 500, played: false, at: start)
        func server(_ later: TimeInterval) -> UserData {
            var data = UserData(played: true)
            data.lastPlayedDate = ISO8601DateFormatter().string(from: start.addingTimeInterval(later))
            return data
        }
        XCTAssertTrue(note.isOutdated(by: server(3600)))
        XCTAssertFalse(note.isOutdated(by: server(-3600)))
        XCTAssertFalse(note.isOutdated(by: server(60)), "clocks differ a little")
        XCTAssertFalse(note.isOutdated(by: UserData()), "never watched there")
    }

    func testTellsTheServerWhenItWasWatched() {
        let note = WatchedNote(id: "1", profileId: "me", positionTicks: 990, played: true, at: start)
        XCTAssertEqual(note.update.played, true)
        XCTAssertEqual(note.update.playbackPositionTicks, 0)
        XCTAssertEqual(note.update.lastPlayedDate, "2023-11-14T22:13:20Z")
        var before = UserData(playbackPositionTicks: 300, isFavorite: true)
        before.playedPercentage = 30
        let after = note.applied(to: before)
        XCTAssertTrue(after.played && after.isFavorite)
        XCTAssertEqual(after.playbackPositionTicks, 0)
        XCTAssertNil(after.playedPercentage)
        XCTAssertEqual(after.lastPlayedDate, "2023-11-14T22:13:20Z")
    }
}
