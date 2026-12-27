#if DEBUG
import AVFoundation
import Foundation
import SwiftUI

/**
 * For CI's simulator screenshots only (Debug builds). With KINEMA_DEMO_SERVER
 * set in the environment, Kinema signs in to that server, opens the screen
 * named by KINEMA_SCREEN and then drops a marker file in Documents so the
 * script knows when to take the picture. Release builds leave this out.
 */
@MainActor
enum ScreenshotDriver {
    nonisolated private static var env: [String: String] { ProcessInfo.processInfo.environment }

    private static var screen: String? {
        guard env["KINEMA_DEMO_SERVER"]?.isEmpty == false else { return nil }
        return env["KINEMA_SCREEN"]
    }

    /** How far the sign-in card has got, for "signin", "signin-user", "signin-password" and "signin-code". */
    static var signIn: (url: String, user: String, step: String)? {
        guard let screen, screen.hasPrefix("signin"), let server = env["KINEMA_DEMO_SERVER"] else { return nil }
        let step = screen == "signin" ? "server" : String(screen.dropFirst("signin-".count))
        return (server, step == "password" ? "demo" : "", step)
    }

    /** Which step of the opening's drawing stays for the picture: "opening-0" is the K, "opening-14" the play button. */
    static var openingStep: Int? {
        guard let screen, screen.hasPrefix("opening-") else { return nil }
        return Int(screen.dropFirst("opening-".count))
    }

    /** Things that go by themselves stay for the picture. */
    static var holds: Bool { screen == "greeting" }

    /** For the "lens" screenshot: a finger held on the tab bar, between Home and Library. */
    nonisolated static var lensFinger: CGFloat? {
        ProcessInfo.processInfo.environment["KINEMA_SCREEN"] == "lens" ? 120 : nil
    }

    /** For the "-select" screenshots: the Downloads pages open with a few picked. */
    static var selects: Bool { screen?.hasSuffix("-select") == true }

    private static var loaded: Set<String> = []

    /** A screen has its content. */
    static func noteLoaded(_ name: String) {
        loaded.insert(name)
    }

    /** What a detail page has, for "pages-check". */
    static var detail: String?

    static func start() {
        guard let server = env["KINEMA_DEMO_SERVER"], let screen else { return }
        AppGraph.shared.ui.opening = openingStep != nil
        Task { @MainActor in
            let graph = AppGraph.shared
            let look: ThemeMode = env["KINEMA_LOOK"] == "light" ? .light : .dark
            if graph.settings.settings.theme != look { graph.settings.update { $0.theme = look } }
            if screen == "welcome" || signIn != nil || openingStep != nil {
                if signIn != nil { await waitFor("signin", seconds: 30) }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                mark(screen, "ok")
                return
            }
            graph.ui.finishWelcome()
            if graph.auth.client == nil {
                do {
                    let (url, system) = try await JellyfinClient.probe(server, info: graph.auth.info)
                    let result = try await graph.auth.anonymousClient(url).authenticate(username: env["KINEMA_DEMO_USER"] ?? "demo", password: env["KINEMA_DEMO_PASS"] ?? "")
                    graph.auth.signedIn(result, server: url, system: system)
                } catch {
                    mark(screen, "login failed: \(error)")
                    return
                }
            }
            let expected = await open(screen, graph)
            if let expected { await waitFor(expected, seconds: 40) }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if screen == "player" { graph.player.controlsVisible = false }
            try? await Task.sleep(nanoseconds: 500_000_000)
            mark(screen, expected.map { loaded.contains($0) ? "ok" : "content not loaded: \($0)" } ?? "ok")
        }
    }

    private static func waitFor(_ name: String, seconds: Int) async {
        for _ in 0..<(seconds * 4) {
            if loaded.contains(name) { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    /** Go to [screen]; returns what has to load before the picture is taken. */
    private static func open(_ screen: String, _ graph: AppGraph) async -> String? {
        let actions = graph.actions
        let client = graph.auth.client
        func first(_ types: [String], backdrop: Bool = false) async -> Item? {
            guard let client else { return nil }
            var query = ItemQuery(includeTypes: types)
            query.sortBy = ["DateCreated"]
            query.descending = true
            if backdrop { query.imageTypes = ["Backdrop"] }
            // With only free films allowed (KINEMA_ONLY), look further down the
            // list, and KINEMA_FEATURE picks the one to show.
            query.limit = ScreenshotContent.titles == nil ? 5 : 200
            let items = (try? await client.items(query).items) ?? []
            if let feature = env["KINEMA_FEATURE"]?.lowercased(), !feature.isEmpty,
               let pick = items.first(where: { $0.name.lowercased().contains(feature) }) {
                return pick
            }
            return items.first
        }
        switch screen {
        case "home", "lens":
            actions.selectTab(.home)
            return "home"
        case "library":
            actions.selectTab(.library)
            return "library"
        case "movie":
            actions.selectTab(.home)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if let movie = await first(["Movie"], backdrop: true) { actions.open(movie) }
            return "movie"
        case "series":
            actions.selectTab(.home)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if let series = await first(["Series"]) { actions.open(series) }
            return "series"
        case "episodes":
            actions.selectTab(.home)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if let series = await first(["Series"]), let episode = try? await client?.episodes(seriesId: series.id, limit: 2).last {
                actions.open(episode)
            }
            return "episode"
        case "badges", "badges-series":
            // Some films and episodes shown as downloaded, for the badges: the
            // newest films whole, the show's next episode whole, the show itself in part.
            var movieQuery = ItemQuery(includeTypes: ["Movie"])
            movieQuery.limit = 50
            let movies = (try? await client?.items(movieQuery).items) ?? []
            var pretend = movies
            if let series = await first(["Series"]), let episodes = try? await client?.episodes(seriesId: series.id) {
                pretend += Array(episodes.prefix(2))
                if let next = try? await client?.nextUp(seriesId: series.id, limit: 1).first { pretend.append(next) }
                if screen == "badges-series" {
                    graph.downloads.pretendDownloaded(pretend)
                    actions.selectTab(.home)
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    actions.open(series)
                    return "series"
                }
            }
            graph.downloads.pretendDownloaded(pretend)
            actions.selectTab(.home)
            return "home"
        case "search":
            actions.selectTab(.search)
            return nil
        case "found":
            actions.selectTab(.search)
            try? await Task.sleep(nanoseconds: 800_000_000)
            graph.ui.searchQuery = "the"
            return "found"
        case "settings":
            actions.selectTab(.settings)
            return nil
        case "greeting":
            graph.ui.greeting = "Mia"
            return "greeting"
        case "whatsnew":
            graph.ui.whatsNew = true
            return nil
        case "settings-general", "settings-appearance", "settings-playback", "settings-player", "settings-accounts", "settings-requests":
            actions.selectTab(.settings)
            try? await Task.sleep(nanoseconds: 600_000_000)
            let page: SettingsPage = switch screen {
            case "settings-general": .general
            case "settings-appearance": .appearance
            case "settings-playback": .playback
            case "settings-accounts": .accounts
            case "settings-requests": .requests
            default: .gestures
            }
            actions.navigate(.settings(page))
            return nil
        case "downloads":
            actions.selectTab(.downloads)
            return nil
        case "downloads-paused":
            // Two downloads paused and one going, for the pause buttons.
            var query = ItemQuery(includeTypes: ["Movie"])
            query.limit = ScreenshotContent.titles == nil ? 3 : 200
            let movies = (try? await client?.items(query).items) ?? []
            graph.downloads.pretendDownloaded(Array(movies.prefix(1)), state: .downloading, progress: 0.42)
            graph.downloads.pretendDownloaded(Array(movies.dropFirst().prefix(2)), state: .paused, progress: 0.17)
            actions.selectTab(.downloads)
            return nil
        case "downloads-library", "downloads-select", "downloads-show", "downloads-season", "downloads-season-select":
            let show = await pretendLibrary(graph)
            actions.selectTab(.downloads)
            guard screen.hasPrefix("downloads-s"), screen != "downloads-select" else { return nil }
            try? await Task.sleep(nanoseconds: 800_000_000)
            actions.navigate(.downloadedSeries(seriesId: show, name: "Caminandes"))
            guard screen.hasPrefix("downloads-season") else { return nil }
            try? await Task.sleep(nanoseconds: 800_000_000)
            actions.navigate(.downloadedSeason(seriesId: show, seasonId: "1", name: "Season 1"))
            return nil
        case "downloads-check":
            actions.selectTab(.downloads)
            note = await checkDownloads(graph)
            return nil
        case "pages-check":
            // A show's and an episode's page. Their pictures aren't free, so
            // only what they hold is noted, and the picture shows Settings.
            var report: [String] = []
            actions.selectTab(.home)
            if let series = await first(["Series"]) {
                actions.open(series)
                await waitFor("series", seconds: 40)
                report.append("series: \(detail ?? "not loaded")")
                detail = nil
                if let episode = try? await client?.episodes(seriesId: series.id, limit: 2).last {
                    actions.open(episode)
                    await waitFor("episode", seconds: 40)
                    report.append("episode: \(detail ?? "not loaded")")
                }
            }
            actions.selectTab(.settings)
            note = report.isEmpty ? "no show on the server" : report.joined(separator: "; ")
            return nil
        case "player-check":
            actions.selectTab(.home)
            note = await checkPlace(graph)
            return nil
        case "downloads-real":
            actions.selectTab(.downloads)
            note = await checkRealDownload(graph)
            return nil
        case "player-portrait":
            actions.selectTab(.home)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if let movie = await first(["Movie"], backdrop: true) {
                graph.player.open(movie, startTicks: Ticks.from(startSeconds), mediaSourceId: nil)
            }
            Task { @MainActor in
                await waitFor("player", seconds: 40)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                graph.player.toggleOrientation()
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                graph.player.pause()
                graph.player.controlsVisible = true
            }
            return "player"
        case "watch":
            actions.selectTab(.home)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            actions.watchTogether(await first(["Movie"], backdrop: true))
            return nil
        case "party", "party-panel":
            // A watch party of one, started with a film: the group starts it, then the player shows it.
            actions.selectTab(.home)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if let movie = await first(["Movie"], backdrop: true) {
                await graph.syncPlay.create(startingWith: movie, startTicks: Ticks.from(startSeconds))
            }
            Task { @MainActor in
                await waitFor("player", seconds: 40)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                let sync = graph.syncPlay
                note = "group=\(sync.group?.name ?? "none") state=\(sync.group?.state.rawValue ?? "-") following=\(graph.player.inGroup) playing=\(graph.player.isPlaying) at=\(Int(graph.player.clock.position))s"
                graph.player.controlsVisible = true
                if screen == "party-panel" { graph.player.panel = .watchTogether }
            }
            return "player"
        case "player", "player-controls":
            actions.selectTab(.home)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if let movie = await first(["Movie"], backdrop: true) {
                graph.player.open(movie, startTicks: Ticks.from(startSeconds), mediaSourceId: nil)
            }
            if screen == "player-controls" {
                Task { @MainActor in
                    await waitFor("player", seconds: 40)
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    graph.player.pause()
                    graph.player.controlsVisible = true
                }
            }
            return "player"
        default:
            actions.selectTab(.home)
            return "home"
        }
    }

    /**
     * Films and a made-up show in two seasons on the phone, some watched and
     * one started: the Caminandes films (Creative Commons) stand in for its
     * episodes, as the demo server has no free show. The show's id.
     */
    private static func pretendLibrary(_ graph: AppGraph) async -> String {
        var query = ItemQuery(includeTypes: ["Movie"])
        query.limit = 200
        query.sortBy = ["PremiereDate"]
        let movies = (try? await graph.auth.client?.items(query).items) ?? []
        for (index, movie) in movies.enumerated() {
            var film = movie
            film.userData = UserData(played: index == 0)
            if index == 1 { film.userData?.playbackPositionTicks = (film.runTimeTicks ?? 0) * 2 / 5 }
            graph.downloads.pretendDownloaded([film], bytes: 412_000_000 + Int64(index) * 87_000_000)
        }
        let shorts = movies.filter { $0.name.hasPrefix("Caminandes") }
        guard let first = shorts.first else { return "" }
        for index in 0..<7 {
            let short = shorts[index % shorts.count]
            var episode = short
            episode.id = "caminandes-\(index)"
            episode.type = "Episode"
            episode.name = short.name.replacingOccurrences(of: "Caminandes: ", with: "")
            episode.imageTags = nil
            episode.backdropImageTags = nil
            episode.parentBackdropItemId = short.id
            episode.parentBackdropImageTags = short.backdropImageTags
            episode.seriesId = first.id
            episode.seriesName = "Caminandes"
            episode.seriesPrimaryImageTag = first.imageTags?["Primary"]
            episode.parentIndexNumber = index < 4 ? 1 : 2
            episode.indexNumber = index < 4 ? index + 1 : index - 3
            episode.userData = UserData(played: index < 2)
            if index == 2 { episode.userData?.playbackPositionTicks = (episode.runTimeTicks ?? 0) / 4 }
            graph.downloads.pretendDownloaded([episode], bytes: 230_000_000 + Int64(index) * 51_000_000)
        }
        return first.id
    }

    /**
     * Not a picture but a check on the real thing: mark a download as
     * watched, watch some of it, and delete it, and see that the server and
     * the phone agree after each step; then that an emptied folder closes.
     */
    private static func checkDownloads(_ graph: AppGraph) async -> String {
        guard let client = graph.auth.client else { return "check failed: not signed in" }
        let downloads = graph.downloads
        var query = ItemQuery(includeTypes: ["Movie"])
        query.limit = 200
        guard var film = (try? await client.items(query).items)?.first(where: { $0.name.hasPrefix("Caminandes") }) else {
            return "check failed: no film"
        }
        let id = film.id
        var problems: [String] = []
        func expect(_ fine: Bool, _ problem: String) {
            if !fine { problems.append(problem) }
        }
        func until(_ seconds: Int, _ done: () async -> Bool) async -> Bool {
            for _ in 0..<(seconds * 2) {
                if await done() { return true }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            return false
        }
        func server() async -> UserData? { (try? await client.userData([id]))?[id] }
        func isWatched() -> Bool? { downloads.record(id).map { downloads.isWatched($0) } }
        func told() -> Bool { downloads.record(id)?.pendingSync == false }
        // The demo account is shared: start from "not watched", there and here.
        _ = try? await client.setPlayed(id, false)
        film.userData = UserData()
        // Left by another check.
        downloads.removeAll()
        downloads.placeForCheck(film)

        downloads.setWatched([id], true)
        expect(isWatched() == true, "marked: not shown as watched")
        expect(await until(10, told), "marked: still waiting to be sent")
        expect(await server()?.played == true, "marked: the server doesn't have it")
        // Taken back on another device.
        _ = try? await client.setPlayed(id, false)
        await downloads.refreshWatched()
        expect(isWatched() == false, "not brought up to date from the server")
        // Half of it watched.
        let half = (film.runTimeTicks ?? 0) / 2
        downloads.noteWatched(film, ticks: half, duration: film.runtime)
        expect(await until(10, told), "started: still waiting to be sent")
        let answer = await server()
        expect(answer?.played == false && abs((answer?.playbackPositionTicks ?? 0) - half) < 10_000_000,
               "started: the server says \(answer?.playbackPositionTicks ?? -1) of \(half), played \(answer?.played ?? false)")
        // Opened again for a moment: it keeps its place.
        downloads.noteWatched(film, ticks: 0, duration: film.runtime)
        expect(downloads.record(id).map { abs(downloads.startedTicks($0) - half) < 10_000_000 } == true, "lost its place")
        // Watched to the end, and deleted before the server knew.
        downloads.noteWatched(film, ticks: (film.runTimeTicks ?? 0) / 100 * 97, duration: film.runtime, stopped: false)
        expect(isWatched() == true && downloads.deletableWatched.map(\.id) == [id], "watched to the end: not shown as watched")
        graph.actions.removeDownloads([id])
        expect(downloads.record(id) == nil, "not deleted")
        expect(await until(10, { await server()?.played == true }), "deleted before it was synced: the server doesn't have it")
        _ = try? await client.setPlayed(id, false)

        // A show with one episode in each of two seasons: a folder closes once it's empty.
        var episodes: [Item] = []
        for season in 1...2 {
            var episode = Item(id: UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(), name: "Episode", type: "Episode")
            episode.seriesId = "check"
            episode.parentIndexNumber = season
            episode.indexNumber = 1
            episodes.append(episode)
            downloads.placeForCheck(episode)
        }
        graph.actions.navigate(.downloadedSeries(seriesId: "check", name: "Check"))
        graph.actions.navigate(.downloadedSeason(seriesId: "check", seasonId: "1", name: "Season 1"))
        graph.actions.removeDownloads([episodes[0].id])
        expect(graph.ui.path(for: .downloads).count == 1, "an empty season stays open")
        graph.actions.removeDownloads([episodes[1].id])
        expect(graph.ui.path(for: .downloads).isEmpty && downloads.records.isEmpty, "an empty show stays open")
        return problems.isEmpty ? "check passed" : "check failed: " + problems.joined(separator: "; ")
    }

    /**
     * The place in a film on the server: kept when the player is closed
     * before the film has loaded, and moved along once some of it was played.
     */
    private static func checkPlace(_ graph: AppGraph) async -> String {
        guard let client = graph.auth.client else { return "check failed: not signed in" }
        var query = ItemQuery(includeTypes: ["Movie"])
        query.limit = 200
        // Jellyfin keeps no place in films shorter than five minutes.
        guard let film = (try? await client.items(query).items)?.first(where: { $0.runtime > 600 && $0.isPlayable }) else { return "check failed: no film" }
        func place() async -> Double { Ticks.seconds((try? await client.userData([film.id]))?[film.id]?.playbackPositionTicks ?? -1) }
        // The demo account is shared: set it first.
        let half = (film.runtime / 2).rounded()
        _ = try? await client.setPlayed(film.id, false)
        try? await client.updateUserData(film.id, UserDataUpdate(playbackPositionTicks: Ticks.from(half), played: false))
        var said = ["set \(Int(half)), has \(Int(await place()))"]
        for wait in [50, 400, 1200] {
            graph.player.open(film, startTicks: Ticks.from(half), mediaSourceId: nil)
            try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000)
            let playing = graph.player.isPlaying && graph.player.clock.position > half
            graph.player.close()
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            said.append("closed after \(wait) ms\(playing ? " (playing)" : ""): \(Int(await place()))")
        }
        graph.player.open(film, startTicks: Ticks.from(half), mediaSourceId: nil)
        for _ in 0..<160 where graph.player.clock.position < half + 6 { try? await Task.sleep(nanoseconds: 250_000_000) }
        let left = graph.player.clock.position
        graph.player.close()
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        said.append("left at \(Int(left)): \(Int(await place()))")
        _ = try? await client.setPlayed(film.id, false)
        return said.joined(separator: ", ")
    }

    /**
     * A film really downloaded: it comes down whole, once more while the copy
     * there stays, cancelled and started again, and is gone once it's deleted.
     */
    private static func checkRealDownload(_ graph: AppGraph) async -> String {
        guard let client = graph.auth.client else { return "check failed: not signed in" }
        let downloads = graph.downloads
        var query = ItemQuery(includeTypes: ["Movie"])
        query.limit = 40
        // The smallest film that's downloaded as it is.
        var film: Item?
        var size = Int64.max
        for one in (try? await client.items(query).items) ?? [] {
            guard let full = try? await client.item(one.id), let source = full.primarySource, StreamResolver.offlinePlayable(source),
                  let bytes = source.size, bytes > 0, bytes < size else { continue }
            film = full
            size = bytes
        }
        guard let film else { return "check failed: no film to download" }
        var problems: [String] = []
        func expect(_ fine: Bool, _ problem: String) {
            if !fine { problems.append(problem) }
        }
        func ended() async -> DownloadRecord? {
            for _ in 0..<240 {
                if let record = downloads.record(film.id), record.isDone || record.state == .failed { return record }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            return downloads.record(film.id)
        }
        func videos() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: DownloadManager.folder.path)) ?? [])
                .filter { $0.hasPrefix(film.id) && !$0.hasSuffix(".jpg") && !$0.hasSuffix(".srt") }
        }
        func check(_ step: String) async -> URL? {
            guard let record = await ended(), record.isDone, let url = downloads.fileURL(for: record) else {
                let record = downloads.record(film.id)
                problems.append("\(step): \(record?.state.rawValue ?? "no download") at \(Int((record?.progress ?? 0) * 100))% \(record?.error ?? "")")
                return nil
            }
            expect(record.bytes == size, "\(step): \(record.bytes) of \(size) bytes")
            expect((try? await AVURLAsset(url: url).load(.isPlayable)) == true, "\(step): it doesn't play")
            expect(record.replaces == nil && videos() == [url.lastPathComponent], "\(step): files \(videos())")
            return url
        }
        downloads.remove(film.id)
        downloads.download([film], quality: .original)
        let first = await check("first")
        if let first {
            // Again: the copy there stays until the new one has arrived.
            downloads.download([film], quality: .original, replacing: true)
            expect(FileManager.default.fileExists(atPath: first.path), "again: the old copy went at once")
            let second = await check("again")
            expect(second != nil && second != first, "again: the same file")
            // And once more, but cancelled: the copy there comes back.
            downloads.download([film], quality: .original, replacing: true)
            try? await Task.sleep(nanoseconds: 700_000_000)
            if downloads.record(film.id)?.isDone == false { downloads.remove(film.id) }
            expect(await check("cancelled") == second, "cancelled: not the copy that was there")
        }
        // Cancelled and started again right away: one download, one file.
        downloads.remove(film.id)
        expect(videos().isEmpty, "deleted: files \(videos())")
        downloads.download([film], quality: .original)
        try? await Task.sleep(nanoseconds: 700_000_000)
        downloads.remove(film.id)
        downloads.download([film], quality: .original)
        _ = await check("started again")
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        _ = await check("a moment later")
        let what = "\(film.name), \(size / 1_000_000) MB"
        return problems.isEmpty ? "check passed: \(what)" : "check failed (\(what)): " + problems.joined(separator: "; ")
    }

    /** Where the player starts, in seconds: KINEMA_START, or five minutes in. */
    private static var startSeconds: Double { Double(env["KINEMA_START"] ?? "") ?? 300 }

    /** More to say about the screen, written with its mark. */
    private static var note: String?

    private static func mark(_ screen: String, _ text: String) {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let full = [text, note].compactMap { $0 }.joined(separator: " · ")
        try? full.write(to: documents.appendingPathComponent("kinema-ready-\(screen)"), atomically: true, encoding: .utf8)
    }
}
#endif
