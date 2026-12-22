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

    // ----------------------------------------------- tasks, files, the list --

    func testNamesTasksByAccountAndRun() {
        let key = DownloadKey(profileId: "server|anna", id: "abc")
        let name = DownloadTaskName(key, token: "run-1")
        XCTAssertEqual(DownloadTaskName(name.text), name)
        var mine = film("abc", "A Film")
        mine.profileId = "server|anna"
        mine.taskToken = "run-1"
        XCTAssertTrue(name.belongs(to: mine))
        var other = mine
        other.profileId = "server|ben"
        XCTAssertFalse(name.belongs(to: other), "the same film, but another account's")
        mine.taskToken = "run-2"
        XCTAssertFalse(name.belongs(to: mine), "started again since")
        mine.startOver()
        XCTAssertFalse(name.belongs(to: mine), "given up, and not started again yet")
        XCTAssertNil(mine.file)
    }

    func testStillKnowsTasksOfOlderVersions() {
        var record = film("abc", "A Film")
        record.taskToken = "run-1"
        XCTAssertEqual(DownloadTaskName("abc\nrun-1")?.belongs(to: record), true)
        XCTAssertEqual(DownloadTaskName("abc")?.belongs(to: record), false)
        record.taskToken = nil
        XCTAssertEqual(DownloadTaskName("abc")?.belongs(to: record), true)
        XCTAssertNil(DownloadTaskName(""))
        XCTAssertNil(DownloadTaskName(nil))
    }

    func testFileNamesStayInTheFolder() {
        XCTAssertEqual(DownloadFiles.stem("0f1e2d", token: "AB12-CD34-EF56-0000"), "0f1e2d-ab12cd34ef56")
        XCTAssertEqual(DownloadFiles.stem("../../etc/x", token: "a"), "etcx-a")
        XCTAssertEqual(DownloadFiles.safe("///"), "item")
        XCTAssertEqual(DownloadFiles.ending(of: "A Film (2020).MP4"), "mp4")
        XCTAssertEqual(DownloadFiles.ending(of: "clip.mov"), "mov")
        XCTAssertEqual(DownloadFiles.ending(of: "login.html"), "mp4")
        XCTAssertEqual(DownloadFiles.ending(of: nil), "mp4")
    }

    func testTellsAFilmFromASignInPage() {
        XCTAssertTrue(DownloadFiles.looksLikeVideo(Data([0, 0, 0, 0x20]) + Data("ftypisom".utf8)))
        XCTAssertTrue(DownloadFiles.looksLikeVideo(Data([0, 0, 0, 8]) + Data("wide".utf8)))
        XCTAssertFalse(DownloadFiles.looksLikeVideo(Data("<!DOCTYPE html><html>".utf8)))
        XCTAssertFalse(DownloadFiles.looksLikeVideo(Data("{\"error\":1}".utf8)))
        XCTAssertFalse(DownloadFiles.looksLikeVideo(Data()))
        XCTAssertTrue(DownloadFiles.isWhole(bytes: 100, announced: 100, library: 5000))
        XCTAssertFalse(DownloadFiles.isWhole(bytes: 99, announced: 100, library: nil))
        XCTAssertFalse(DownloadFiles.isWhole(bytes: 100, announced: -1, library: 5000))
        XCTAssertTrue(DownloadFiles.isWhole(bytes: 100, announced: -1, library: nil))
        XCTAssertFalse(DownloadFiles.isWhole(bytes: 0, announced: 0, library: nil))
    }

    func testOneBrokenDownloadDoesNotTakeTheListWithIt() throws {
        let data = try XCTUnwrap(DownloadIndex.write([film("1", "One"), film("2", "Two")]))
        let read = try XCTUnwrap(DownloadIndex.read(data))
        XCTAssertEqual(read.records.map(\.id), ["1", "2"])
        XCTAssertTrue(read.whole)
        var list = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        list[0]["state"] = "something new"
        let damaged = try XCTUnwrap(DownloadIndex.read(try JSONSerialization.data(withJSONObject: list)))
        XCTAssertEqual(damaged.records.map(\.id), ["2"])
        XCTAssertFalse(damaged.whole)
        XCTAssertNil(DownloadIndex.read(data.prefix(data.count / 2)), "cut off in the middle")
        XCTAssertNil(DownloadIndex.read(Data()))
    }

    func testTheCopyBeforeComesBackWithWhatWasWatchedSince() {
        var old = film("1", "One", bytes: 700)
        old.file = "1.mp4"
        var again = film("1", "One")
        again.state = .downloading
        XCTAssertNil(again.before)
        again.replaces = [old]
        again.watched(ticks: 5, played: false, at: start)
        let back = again.before
        XCTAssertEqual(back?.file, "1.mp4")
        XCTAssertEqual(back?.bytes, 700)
        XCTAssertEqual(back?.isDone, true)
        XCTAssertEqual(back?.localPositionTicks, 5)
        XCTAssertEqual(back?.pendingSync, true)
    }

    func testAbsurdNumbersDoNotStopTheApp() throws {
        XCTAssertEqual(Whole.int64(1e300), .max)
        XCTAssertEqual(Whole.int64(-1e300), .min)
        XCTAssertEqual(Whole.int64(.nan), 0)
        XCTAssertEqual(Whole.int(12.9), 12)
        XCTAssertEqual(Whole.nanoseconds(1.5), 1_500_000_000)
        XCTAssertEqual(Whole.nanoseconds(-3), 0)
        XCTAssertEqual(Whole.nanoseconds(1e30), 86_400_000_000_000)
        XCTAssertEqual(Ticks.from(1e300), .max)
        let item = try JellyfinClient.decode(Item.self, Data(#"{"Id":"1","Name":"x","RunTimeTicks":1e40,"IndexNumber":-1e99}"#.utf8))
        XCTAssertEqual(item.runTimeTicks, .max)
        XCTAssertFalse(Format.runtime(ticks: item.runTimeTicks).isEmpty)
        let tiles = try JellyfinClient.decode(TrickplayInfo.self, Data(#"{"Width":1e30,"Height":9,"TileWidth":1e30,"TileHeight":1e30,"ThumbnailCount":5,"Interval":1}"#.utf8))
        XCTAssertEqual(tiles.perTile, 1_000_000)
        XCTAssertEqual(tiles.locate(1e300)?.column, 4)
    }
}
