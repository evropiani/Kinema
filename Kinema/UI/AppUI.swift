import Foundation
import Observation
import SwiftUI

/** The tabs. Search is last: it sits beside the bar as its own round button. */
enum MainTab: String, CaseIterable, Hashable {
    case home, library, downloads, settings, search

    /** The tabs inside the bar; search sits beside it. */
    static let bar: [MainTab] = [.home, .library, .downloads, .settings]

    var label: String {
        switch self {
        case .home: return "Home"
        case .library: return "Library"
        case .downloads: return "Downloads"
        case .search: return "Search"
        case .settings: return "Settings"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .library: return "square.stack.fill"
        case .downloads: return "arrow.down.circle.fill"
        case .search: return "magnifyingglass"
        case .settings: return "gearshape.fill"
        }
    }
}

/** A list of things the home page can show in full. */
enum ShelfKind: Hashable {
    case continueWatching
    case nextUp
    case latest(libraryId: String, name: String)
    case favorites
}

/** The pages a tab can open on top of its start page. */
enum Route: Hashable {
    case item(Item)
    case person(id: String, name: String)
    case library(Item)
    case genre(name: String, parentId: String?, types: [String])
    case shelf(ShelfKind)
    case downloadedSeries(seriesId: String, name: String)
    case downloadedSeason(seriesId: String, seasonId: String, name: String)
    case settings(SettingsPage)
}

enum SettingsPage: String, Hashable, CaseIterable {
    case accounts, general, appearance, home, playback, gestures, subtitles, capture, downloads, storage, requests, about
}

/** Playing on mobile data, waiting to be confirmed. */
struct PendingPlay: Identifiable {
    let id = UUID()
    let item: Item
    let startTicks: Int64
    let mediaSourceId: String?
}

/** The watch-together sheet, maybe with a title to start the party with. */
struct WatchTogetherRequest: Identifiable {
    let id = UUID()
    var item: Item?
}

/** Where the sign-in screen should start when it is opened over the app. */
struct LoginRequest: Equatable {
    var url = ""
    var user = ""
}

/** Navigation and the sheets any screen can ask for; the root view shows them. */
@MainActor
@Observable
final class AppUI {
    var tab: MainTab = .home
    /** Each tab keeps its own stack of pages, like any iOS app. */
    var paths: [MainTab: [Route]] = [:]
    var playerOpen = false
    /** What is typed in the search field, kept while you look at other tabs. */
    var searchQuery = ""
    /** The tab you came to search from; the collapsed tab bar goes back to it. */
    var previousTab: MainTab = .home
    /** Signing in to another server, over the app. */
    var login: LoginRequest?
    /** The new version being looked at, on the update page. */
    var update: AppRelease?
    /** Asking whether to resume or start over. */
    var resumePrompt: Item?
    /** Choosing what to download (quality) for these items. */
    var downloadPrompt: [Item]?
    /** The download asked for replaces the one there (another language). */
    var downloadReplaces = false
    /** About to stream on mobile data (Settings → General). */
    var cellularPrompt: PendingPlay?
    /** Watching together: the parties to join, or the one you're in. */
    var watchTogether: WatchTogetherRequest?
    /** Requesting a film or show through Seerr. */
    var requesting: SeerrTitle?

    /** The K turning into the play button, once on a fresh start. */
    var opening = false
    /** Who just signed in, while Kinema says welcome. */
    var greeting: String?

    /** Waits until the opening and the welcome are over: a page that opens now would come up over them. */
    func settled() async {
        while (opening || greeting != nil) && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /** Whether the welcome has been seen. */
    private(set) var welcomed = UserDefaults.standard.bool(forKey: "ui.welcomed")

    /** [newcomer]: someone new, with nothing to compare this version with. */
    func finishWelcome(newcomer: Bool = true) {
        UserDefaults.standard.set(true, forKey: "ui.welcomed")
        if newcomer { UserDefaults.standard.set(appVersion, forKey: Self.whatsNewKey) }
        welcomed = true
    }

    private static let whatsNewKey = "ui.whatsNewSeen"

    /** The version that ran before this one, read before this launch writes over it. */
    private static let previousVersion: String? = {
        let previous = UserDefaults.standard.string(forKey: "ui.lastVersion")
        UserDefaults.standard.set(appVersion, forKey: "ui.lastVersion")
        return previous
    }()

    /**
     * The version whose news this person has seen: as recorded, or the last
     * one that ran, or, for an update from a version that recorded neither
     * (1.6.0 and older), 1.6.0.
     */
    var whatsNewSeen: String? {
        if let seen = UserDefaults.standard.string(forKey: Self.whatsNewKey) { return seen }
        if let previous = Self.previousVersion, previous != appVersion { return previous }
        return welcomed ? "1.6.0" : nil
    }

    /** What's new: open on the first start after an update, with everything since the version last seen. */
    var whatsNew = false

    func checkWhatsNew() {
        _ = Self.previousVersion
        #if DEBUG
        // CI's screenshots open it only for their own "whatsnew" picture.
        if ProcessInfo.processInfo.environment["KINEMA_SCREEN"] != nil { return }
        #endif
        let seen = whatsNewSeen
        guard welcomed, seen != appVersion else { return }
        if WhatsNew.pages(since: seen).isEmpty {
            UserDefaults.standard.set(appVersion, forKey: Self.whatsNewKey)
        } else {
            whatsNew = true
        }
    }

    func finishWhatsNew() {
        UserDefaults.standard.set(appVersion, forKey: Self.whatsNewKey)
        whatsNew = false
    }

    /** What the Downloads tab shows: everything, or only what's watched or not; until Kinema is closed. */
    var downloadFilter: DownloadFilter = .all

    /** The pages open on top of the current tab's start page. */
    var path: [Route] {
        get { paths[tab] ?? [] }
        set { paths[tab] = newValue }
    }

    func path(for tab: MainTab) -> [Route] { paths[tab] ?? [] }

    func setPath(_ path: [Route], for tab: MainTab) { paths[tab] = path }

    /** Forget every open page, in every tab (a different server has a different library). */
    func resetPaths() { paths = [:] }
}

/**
 * Everything a screen can ask the app to do: navigate, play, change the
 * library. Screens reach it as `graph.actions`.
 */
@MainActor
final class AppActions {
    private unowned let graph: AppGraph

    init(graph: AppGraph) {
        self.graph = graph
    }

    private var ui: AppUI { graph.ui }
    private var messages: UiMessages { graph.messages }

    // --------------------------------------------------------- navigation --

    func navigate(_ route: Route) {
        if ui.path.last == route { return }
        ui.path.append(route)
    }

    func back() {
        if !ui.path.isEmpty { ui.path.removeLast() }
    }

    /** Switch tabs; choosing the tab you are on goes back to its start page. */
    func selectTab(_ tab: MainTab) {
        if ui.tab == tab {
            ui.setPath([], for: tab)
        } else {
            if tab == .search { ui.previousTab = ui.tab }
            ui.tab = tab
        }
    }

    /** Open a title's page (an episode opens its own page too). */
    func open(_ item: Item) {
        switch item.kind {
        case .person:
            navigate(.person(id: item.id, name: item.name))
        case .collectionFolder, .userView:
            navigate(.library(item))
        default:
            navigate(.item(item))
        }
    }

    func openSeries(of episode: Item) {
        guard let id = episode.seriesId else { return }
        navigate(.item(Item(id: id, name: episode.seriesName ?? "", type: "Series")))
    }

    // ------------------------------------------------------------ playing --

    /**
     * Play [item]: a movie or episode itself, a series from its next episode,
     * a season or collection from its first unwatched item. [fromStart]
     * ignores where it was left.
     */
    func play(_ item: Item, fromStart: Bool? = nil, mediaSourceId: String? = nil) {
        Task {
            let found: Item?
            do {
                found = try await playable(for: item)
            } catch {
                messages.error("Couldn't play this. \(JellyfinError.from(error).localizedDescription)")
                return
            }
            guard let target = found else {
                messages.show("Nothing to play here yet.")
                return
            }
            let current = graph.library.current(target)
            let position = graph.library.resumeTicks(current)
            if fromStart == nil, position > 0, graph.settings.settings.resume == .ask {
                ui.resumePrompt = current
                return
            }
            let start: Int64
            if fromStart == true || graph.settings.settings.resume == .restart && fromStart == nil {
                start = 0
            } else {
                start = position
            }
            let settings = graph.settings.settings
            if settings.askOnCellular, graph.network.metered, graph.downloads.record(current.id)?.isDone != true {
                ui.cellularPrompt = PendingPlay(item: current, startTicks: start, mediaSourceId: mediaSourceId)
                return
            }
            self.startPlaying(current, at: start, mediaSourceId: mediaSourceId)
        }
    }

    /** Play on mobile data after all. */
    func playConfirmed(_ pending: PendingPlay) {
        startPlaying(pending.item, at: pending.startTicks, mediaSourceId: pending.mediaSourceId)
    }

    /** In a watch party, everyone plays it; otherwise just this phone. */
    private func startPlaying(_ item: Item, at ticks: Int64, mediaSourceId: String?) {
        if graph.syncPlay.isActive {
            graph.syncPlay.play(item, startTicks: ticks)
        } else {
            graph.player.open(item, startTicks: ticks, mediaSourceId: mediaSourceId)
        }
    }

    /** Open the watch-together sheet, with [item] to start a party with. */
    func watchTogether(_ item: Item? = nil) {
        ui.watchTogether = WatchTogetherRequest(item: item)
    }

    /** What playing [item] means: itself, or the right episode or film inside it. */
    private func playable(for item: Item) async throws -> Item? {
        if item.isPlayable { return item }
        guard let client = graph.auth.client else { throw JellyfinError.network("You're not signed in.") }
        switch item.kind {
        case .series:
            if let next = try? await client.nextUp(seriesId: item.id, limit: 1).first { return next }
            return try await client.episodes(seriesId: item.id, limit: 1).first
        case .season:
            let episodes = try await client.episodes(seriesId: item.seriesId ?? item.parentId ?? "", seasonId: item.id)
            return episodes.first { !graph.library.isPlayed($0) } ?? episodes.first
        default:
            var query = ItemQuery(parentId: item.id, includeTypes: ["Movie", "Episode", "Video"])
            query.sortBy = ["SortName"]
            query.limit = 50
            let children = try await client.items(query).items
            return children.first { !graph.library.isPlayed($0) } ?? children.first
        }
    }

    func playTrailer(_ item: Item) {
        if graph.syncPlay.isActive, (item.localTrailerCount ?? 0) > 0 {
            messages.show("Trailers play outside the watch party. Leave it first to watch one.")
            return
        }
        Task {
            if let client = graph.auth.client, (item.localTrailerCount ?? 0) > 0,
               let trailer = try? await client.localTrailers(item.id).first {
                graph.player.open(trailer, startTicks: 0, mediaSourceId: nil)
                return
            }
            if let remote = item.remoteTrailers?.first?.url, let url = URL(string: remote) {
                _ = await UIApplication.shared.open(url)
            } else {
                messages.show("No trailer for this one.")
            }
        }
    }

    // ------------------------------------------------------------ library --

    func setPlayed(_ item: Item, _ played: Bool) {
        Haptics.tap()
        Task {
            if let error = await graph.library.setPlayed(item, played) {
                messages.error(error)
            }
        }
    }

    func setFavorite(_ item: Item, _ favorite: Bool) {
        Haptics.tap()
        Task {
            if let error = await graph.library.setFavorite(item, favorite) {
                messages.error(error)
            } else if favorite {
                messages.show("Added to Favorites", .success)
            }
        }
    }

    /**
     * Download [items] (a film, episodes, a season), asking for the quality
     * and language first; with [replacing], instead of the download there.
     */
    func download(_ items: [Item], replacing: Bool = false) {
        guard !items.isEmpty else { return }
        guard graph.auth.canDownload else {
            messages.error("Your account isn't allowed to download from this server.")
            return
        }
        ui.downloadReplaces = replacing
        ui.downloadPrompt = items
    }

    /** Delete downloads, and leave the page of a show or season with nothing left in it. */
    func removeDownloads(_ ids: [String]) {
        graph.downloads.remove(ids)
        let episodes = graph.downloads.finished(.all).filter { $0.item.kind == .episode }
        let path = ui.path(for: .downloads)
        let kept = path.prefix { route in
            switch route {
            case .downloadedSeries(let show, _):
                return episodes.contains { DownloadShelf.showId($0) == show }
            case .downloadedSeason(let show, let season, _):
                return episodes.contains { DownloadShelf.showId($0) == show && DownloadShelf.seasonId($0) == season }
            default:
                return true
            }
        }
        if kept.count < path.count { ui.setPath(Array(kept), for: .downloads) }
    }

    /**
     * Download every episode of a season or series, or with [onlyUnwatched]
     * the ones not watched yet that aren't downloaded already.
     */
    func downloadAll(in item: Item, onlyUnwatched: Bool = false) {
        Task {
            guard let client = graph.auth.client else { return }
            var episodes: [Item] = []
            do {
                switch item.kind {
                case .series: episodes = try await client.episodes(seriesId: item.id)
                case .season: episodes = try await client.episodes(seriesId: item.seriesId ?? item.parentId ?? "", seasonId: item.id)
                default: episodes = [item]
                }
            } catch {
                messages.error("Couldn't load the episodes. \(JellyfinError.from(error).localizedDescription)")
                return
            }
            episodes = episodes.filter { $0.locationType != "Virtual" }
            if onlyUnwatched {
                episodes = episodes.filter { !graph.library.isPlayed($0) && graph.downloads.record($0.id) == nil }
                if episodes.isEmpty {
                    messages.show("Every episode you haven't watched is downloaded already.")
                    return
                }
            }
            download(episodes)
        }
    }
}
