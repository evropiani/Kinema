import AVFoundation
import Foundation
import Observation
import UIKit

/** How much of a film, show or season is downloaded (Home's and the Library's badges). */
enum DownloadCoverage {
    case none, partial, full
}

/**
 * Downloads for watching offline. A file that iOS plays as it is (MP4 or
 * MOV with H.264/HEVC) is downloaded untouched; anything else is fetched as
 * HLS from the server (repackaged, or converted at the chosen quality) and
 * kept as an AVFoundation movie package. Both keep going in the background.
 *
 * Each download keeps the item's details, its poster and its text
 * subtitles, so it can be listed and played with no connection. Watching
 * offline is remembered and sent to the server the next time it's reachable.
 */
@MainActor
@Observable
final class DownloadManager: NSObject {
    @ObservationIgnored private unowned let graph: AppGraph

    /** The downloads of the account in use. */
    private(set) var records: [DownloadRecord] = []
    @ObservationIgnored private var all: [DownloadRecord] = []
    /** What to call once a session has told everything it did while Kinema was closed, by the session's name. */
    @ObservationIgnored private var backgroundCompletions: [String: () -> Void] = [:]

    @ObservationIgnored private var fileSession: URLSession!
    @ObservationIgnored private var hlsSession: AVAssetDownloadURLSession!
    /** The downloads with a background task, running or held. */
    @ObservationIgnored private var liveTasks: Set<DownloadKey> = []
    @ObservationIgnored private var started = false
    /** The tasks still running from before are known. Nothing new is started until then, or it would be started twice. */
    @ObservationIgnored private var attached = false
    /** The list is there but can't be opened yet (the iPhone wasn't unlocked since it started): nothing is saved over it. */
    @ObservationIgnored private var locked = false
    /** Every download in the list could be read, so a file it doesn't know is a leftover. */
    @ObservationIgnored private var indexWhole = false

    private static let indexName = "downloads.json"
    /** The list as it was when Kinema last started, in case it can't be read one day. */
    private static let copyName = "downloads-copy.json"
    /** One that couldn't be read, kept instead of written over. */
    private static let damagedName = "downloads-damaged.json"
    private static let notesName = "watched.json"

    /** Watched, and not told to the server yet, for what has no download (any more). */
    @ObservationIgnored private var notes: [WatchedNote] = []

    init(graph: AppGraph) {
        self.graph = graph
        super.init()
    }

    /** The folder downloads live in (kept out of iCloud backups). */
    nonisolated static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var url = base.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()

    func start() {
        guard !started else { return }
        started = true
        #if DEBUG && targetEnvironment(simulator)
        // The simulator has no service for downloads in the background: CI's check uses an ordinary session.
        let fileConfig = URLSessionConfiguration.default
        #else
        let fileConfig = URLSessionConfiguration.background(withIdentifier: "app.kinema.ios.downloads")
        #endif
        fileConfig.sessionSendsLaunchEvents = true
        fileConfig.isDiscretionary = false
        fileConfig.allowsCellularAccess = true
        fileSession = URLSession(configuration: fileConfig, delegate: self, delegateQueue: .main)
        let hlsConfig = URLSessionConfiguration.background(withIdentifier: "app.kinema.ios.downloads.hls")
        hlsConfig.sessionSendsLaunchEvents = true
        hlsSession = AVAssetDownloadURLSession(configuration: hlsConfig, assetDownloadDelegate: self, delegateQueue: .main)
        loadIndex()
        loadNotes()
        reload()
        reattach()
        graph.network.observe { [weak self] in self?.connectionChanged() }
        NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.locked else { return }
                self.loadIndex()
                self.loadNotes()
                self.reload()
                self.reattach()
            }
        }
    }

    /** iOS woke Kinema for [session]; [done] is to be called once its news has been dealt with. */
    func woken(for session: String, done: @escaping () -> Void) {
        backgroundCompletions[session] = done
    }

    // ------------------------------------------------------------ the index --

    private var indexURL: URL { Self.folder.appendingPathComponent(Self.indexName) }

    private func loadIndex() {
        let fm = FileManager.default
        let copy = Self.folder.appendingPathComponent(Self.copyName)
        let data = try? Data(contentsOf: indexURL)
        locked = data == nil && fm.fileExists(atPath: indexURL.path) && !UIApplication.shared.isProtectedDataAvailable
        guard !locked else { return }
        if let data, let read = DownloadIndex.read(data) {
            all = read.records
            indexWhole = read.whole
            if read.whole {
                try? data.write(to: copy, options: .atomic)
                return
            }
        } else {
            all = (try? Data(contentsOf: copy)).flatMap(DownloadIndex.read)?.records ?? []
        }
        // Kept for a closer look, instead of being written over.
        if fm.fileExists(atPath: indexURL.path) {
            let damaged = Self.folder.appendingPathComponent(Self.damagedName)
            try? fm.removeItem(at: damaged)
            try? fm.copyItem(at: indexURL, to: damaged)
        }
    }

    private var notesURL: URL { Self.folder.appendingPathComponent(Self.notesName) }

    private func loadNotes() {
        guard let data = try? Data(contentsOf: notesURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        notes = (try? decoder.decode([WatchedNote].self, from: data)) ?? []
    }

    private func saveNotes() {
        guard !locked else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(notes) { try? data.write(to: notesURL, options: .atomic) }
    }

    private func save() {
        guard !locked, let data = DownloadIndex.write(all) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    /** Show the downloads of the account now in use. */
    func reload() {
        let profile = graph.auth.activeId
        records = all.filter { $0.profileId == profile }.sorted { $0.createdAt > $1.createdAt }
    }

    #if DEBUG
    /** For CI's screenshots only: show [items] as downloaded (or in [state]), in memory (no files, nothing saved). */
    func pretendDownloaded(_ items: [Item], state: DownloadState = .done, progress: Double = 1, bytes: Int64 = 0) {
        guard let profile = graph.auth.activeId else { return }
        for item in items where !records.contains(where: { $0.id == item.id }) {
            var record = DownloadRecord(id: item.id, profileId: profile, item: item, mediaSourceId: nil, kind: .original, quality: .original)
            record.state = state
            record.progress = progress
            record.bytes = state == .done ? bytes : Int64(progress * 900_000_000)
            records.append(record)
        }
    }

    /**
     * For CI's check only: [item] as downloaded, kept like a real download but
     * with an empty file (its simulator can't download in the background).
     */
    func placeForCheck(_ item: Item) {
        guard let profile = graph.auth.activeId else { return }
        var record = DownloadRecord(id: item.id, profileId: profile, item: item, mediaSourceId: nil, kind: .original, quality: .original)
        record.state = .done
        record.file = "\(item.id).mp4"
        try? Data([0]).write(to: Self.folder.appendingPathComponent("\(item.id).mp4"))
        all.append(record)
        save()
        reload()
    }
    #endif

    private func index(_ key: DownloadKey) -> Int? {
        all.firstIndex { $0.id == key.id && $0.profileId == key.profileId }
    }

    /** The download of [id] for the account in use. */
    private func key(_ id: String) -> DownloadKey? {
        graph.auth.activeId.map { DownloadKey(profileId: $0, id: id) }
    }

    private func update(_ key: DownloadKey, _ change: (inout DownloadRecord) -> Void) {
        guard let index = index(key) else { return }
        change(&all[index])
        save()
        reload()
    }

    func record(_ id: String) -> DownloadRecord? {
        records.first { $0.id == id }
    }

    var usedBytes: Int64 {
        all.reduce(0) { sum, record in
            sum + (record.isDone ? record.bytes : 0) + (record.replaces ?? []).reduce(0) { $0 + $1.bytes }
        }
    }

    var active: [DownloadRecord] { records.filter { !$0.isDone } }

    /** What's on the phone, or the watched or unwatched part of it. */
    func finished(_ filter: DownloadFilter) -> [DownloadRecord] {
        records.filter { $0.isDone && filter.allows(watched: isWatched($0)) }
    }

    /** The ones of [records] that Delete Watched lets go of: not what's playing right now. */
    func deletableWatched(in records: [DownloadRecord]) -> [DownloadRecord] {
        let playing = graph.player.item?.id
        return records.filter { $0.isDone && $0.id != playing && isWatched($0) }
    }

    var deletableWatched: [DownloadRecord] { deletableWatched(in: records) }

    /**
     * How much of [item] is on this phone. A film or an episode is whole or
     * not; a show or a season is whole when every episode not watched yet is
     * downloaded, and partly when only some of its episodes are.
     */
    func coverage(of item: Item) -> DownloadCoverage {
        switch item.kind {
        case .series, .season:
            let episodes = records.filter { record in
                record.isDone && (item.kind == .series ? record.item.seriesId == item.id : record.item.seasonId == item.id)
            }
            guard !episodes.isEmpty else { return .none }
            let unwatched = item.unplayedCount ?? 0
            let downloadedUnwatched = episodes.filter { !isWatched($0) }.count
            return unwatched > 0 && downloadedUnwatched >= unwatched ? .full : .partial
        default:
            return record(item.id)?.isDone == true ? .full : .none
        }
    }

    // -------------------------------------------------------------- files --

    func fileURL(for record: DownloadRecord) -> URL? {
        guard let file = record.file else { return nil }
        let url: URL
        if record.kind == .hls {
            // Movie packages are kept where AVFoundation put them, relative to the app's home.
            url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(file)
        } else {
            url = Self.folder.appendingPathComponent(file)
        }
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func subtitleURL(_ record: DownloadRecord, _ subtitle: DownloadedSubtitle) -> URL? {
        let url = Self.folder.appendingPathComponent(subtitle.file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func imageURL(_ file: String?) -> URL? {
        guard let file else { return nil }
        let url = Self.folder.appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // ---------------------------------------------------------- downloading --

    /**
     * Download [items] at [quality], in [audioLanguage] where the server
     * makes a copy ("": the usual one). With [replacing], again and instead
     * of the copy there, which stays until the new one has arrived.
     */
    func download(_ items: [Item], quality: DownloadQuality, audioLanguage: String = "", replacing: Bool = false) {
        if graph.network.metered && !graph.settings.settings.downloadOnCellular {
            graph.messages.show("Downloads wait for Wi-Fi (change this in Settings → Downloads).")
        }
        // Asked for by hand: no longer one that was deleted by hand.
        unwanted.subtract(items.compactMap { key($0.id) })
        let added = enqueue(items, quality: quality, automatic: false, audioLanguage: audioLanguage, replacing: replacing)
        if added > 0 {
            graph.messages.show(added == 1 ? "Downloading “\(items.first?.name ?? "")”" : "Downloading \(added) episodes", .success)
        } else {
            graph.messages.show("Already downloaded.")
        }
        // A show downloaded from now has its next episodes kept, too.
        Task { await keepNextEpisodes() }
    }

    /** Queue the ones of [items] not downloaded yet (all of them when [replacing]); how many were. */
    @discardableResult
    private func enqueue(_ items: [Item], quality: DownloadQuality, automatic: Bool, audioLanguage: String, replacing: Bool = false) -> Int {
        guard let profile = graph.auth.activeId, !locked else { return 0 }
        var added = 0
        for item in items where item.isPlayable {
            let there = index(DownloadKey(profileId: profile, id: item.id))
            if there != nil && !replacing { continue }
            var record = DownloadRecord(id: item.id, profileId: profile, item: item, mediaSourceId: item.primarySource?.id, kind: .original, quality: quality)
            record.state = .queued
            record.automatic = automatic ? true : nil
            record.audioLanguage = audioLanguage.isEmpty ? nil : audioLanguage
            if let there {
                // The copy there stays until the new one is here; one that isn't whole goes.
                let old = all[there]
                cancelTasks(of: [old.key])
                record.replaces = old.isDone ? [old] : old.replaces
                record.item.userData = old.item.userData ?? record.item.userData
                record.localPositionTicks = old.localPositionTicks
                record.localPlayed = old.localPlayed
                record.localWatchedAt = old.localWatchedAt
                record.localMarked = old.localMarked
                record.pendingSync = old.pendingSync
                if !old.isDone { deleteFiles(old) }
                all[there] = record
            } else {
                all.append(record)
            }
            added += 1
            // Its intro and credits, kept for watching offline.
            graph.onlineSegments.prefetch(item)
        }
        if added > 0 {
            save()
            reload()
            pump()
        }
        return added
    }

    // ------------------------------------------------- the next episodes --

    @ObservationIgnored private var keeping = false

    /** Deleted by hand before they were watched: not fetched again by themselves. */
    private var unwanted: Set<DownloadKey> {
        get {
            guard let data = UserDefaults.standard.data(forKey: "downloads.unwanted") else { return [] }
            return (try? JSONDecoder().decode(Set<DownloadKey>.self, from: data)) ?? []
        }
        set {
            guard newValue != unwanted else { return }
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: "downloads.unwanted") }
        }
    }

    /**
     * Settings → Downloads → Keep the next episodes: for every show with an
     * episode downloaded, have the next ones (after the last watched)
     * downloaded too, at the usual quality, and let go of the ones
     * downloaded that way once they're watched. Runs when Kinema comes to
     * the front, after watching, and when a download is added.
     */
    func keepNextEpisodes() async {
        let settings = graph.settings.settings
        guard settings.keepNextEpisodes > 0, !keeping, graph.network.online, graph.auth.canDownload,
              let client = graph.auth.client, let profile = graph.auth.activeId else { return }
        keeping = true
        defer { keeping = false }
        let shows = Set(records.compactMap { $0.item.kind == .episode ? $0.item.seriesId : nil })
        var wanted: [Item] = []
        let unwanted = self.unwanted
        for seriesId in shows.sorted() {
            guard let episodes = try? await client.episodes(seriesId: seriesId) else { continue }
            // Another account was chosen in the meantime: these aren't its episodes.
            guard graph.auth.activeId == profile else { return }
            // Watched here and not told to the server yet counts as watched.
            let isPlayed: (Item) -> Bool = { episode in
                self.graph.library.isPlayed(episode) || self.record(episode.id)?.localPlayed == true
            }
            let next = NextEpisodes.toKeep(episodes, count: settings.keepNextEpisodes, isPlayed: isPlayed)
            wanted += next.filter { record($0.id) == nil && !unwanted.contains(DownloadKey(profileId: profile, id: $0.id)) }
            if settings.removeWatchedDownloads {
                let watched = Set(episodes.filter(isPlayed).map(\.id))
                for record in records where record.automatic == true && watched.contains(record.id) && graph.player.item?.id != record.id {
                    remove([record.id], byHand: false)
                }
            }
        }
        enqueue(wanted, quality: settings.downloadQuality, automatic: true, audioLanguage: settings.downloadAudioLanguage)
    }

    /** Start queued downloads, as many at once as Settings → Downloads allows. */
    private func pump() {
        let limit = max(1, min(5, graph.settings.settings.concurrentDownloads))
        let running = all.filter { $0.state == .downloading }.count
        guard attached, running < limit, !pausedForPlayback, connectionAllows, graph.auth.client != nil else { return }
        let queued = all.filter { $0.state == .queued && $0.profileId == graph.auth.activeId }.prefix(limit - running)
        for record in queued {
            // Names this run: news from an earlier one, or this one once it's given up, isn't taken for it.
            let token = UUID().uuidString
            update(record.key) {
                $0.state = .downloading
                $0.error = nil
                $0.taskToken = token
            }
            Task { await begin(record.key, token) }
        }
    }

    /** Whether the run [token] of a download is still the one wanted. */
    private func isWanted(_ key: DownloadKey, _ token: String) -> Bool {
        index(key).map { all[$0].taskToken == token && !all[$0].isDone } ?? false
    }

    private func begin(_ key: DownloadKey, _ token: String) async {
        let id = key.id
        guard isWanted(key, token), let index = index(key) else { return }
        let record = all[index]
        guard graph.auth.activeId == key.profileId, let client = graph.auth.client else {
            // Another account was chosen just now: it waits for its own.
            update(key) { $0.state = .queued }
            return
        }
        let settings = graph.settings.settings
        let serverLanguage = graph.auth.user?.configuration?.audioLanguagePreference
        do {
            // Fresh details: the file's tracks, chapters and the user's progress.
            let item = (try? await client.item(id)) ?? record.item
            guard isWanted(key, token) else { return }
            let source = item.mediaSources?.first { $0.id == record.mediaSourceId } ?? item.primarySource
            update(key) {
                $0.item = item
                $0.mediaSourceId = source?.id
            }
            await saveExtras(item, source: source, key: key, token: token, client: client)
            guard isWanted(key, token) else { return }
            let original = record.quality == .original
            // Mobile data is also refused by the system itself, for when Kinema isn't running.
            let cellular = settings.downloadOnCellular
            update(key) { $0.cellularAllowed = cellular }
            let description = DownloadTaskName(key, token: token).text
            // The server's copy can hold one audio track: the language asked for, else the usual one.
            let language = DownloadAudio.wanted(record.audioLanguage, watching: settings.audioLanguage, server: serverLanguage)
            let audio = source.flatMap { StreamResolver.audioIndex($0, language: language) }
            if original, let source, StreamResolver.offlinePlayable(source), let url = originalURL(id, source, client) {
                update(key) {
                    $0.kind = .original
                    $0.expectedBytes = source.size
                    $0.audioIndex = nil
                }
                var request = client.request(for: url, timeout: 60)
                request.allowsCellularAccess = cellular
                request.allowsExpensiveNetworkAccess = cellular
                let task = fileSession.downloadTask(with: request)
                task.taskDescription = description
                launch(task, key)
            } else {
                // Repackaged (Original) or converted (the lower qualities) by the server, as HLS.
                let bitrate = record.quality.maxBitrate ?? StreamingQuality.maximum
                let profile = DeviceProfileBuilder.build(DeviceSupport.capabilities, maxBitrate: bitrate, allowDirectPlay: false)
                let response = try await client.playbackInfo(id, PlaybackInfoRequest(
                    userId: client.userId ?? "", maxStreamingBitrate: bitrate, startTimeTicks: 0,
                    audioStreamIndex: audio,
                    subtitleStreamIndex: -1, mediaSourceId: source?.id, deviceProfile: profile,
                    enableDirectPlay: false, enableDirectStream: true, enableTranscoding: true,
                    allowVideoStreamCopy: original, allowAudioStreamCopy: original, autoOpenLiveStream: true,
                    alwaysBurnInSubtitleWhenTranscoding: false
                ))
                guard isWanted(key, token) else { return }
                guard let stream = StreamResolver.resolve(response, itemId: id, sourceId: source?.id, client: client), stream.isHLS else {
                    throw JellyfinError.server(0, "The server didn't offer a stream to download.")
                }
                let asset = AVURLAsset(url: stream.url, options: [
                    AVURLAssetAllowsCellularAccessKey: cellular,
                    AVURLAssetAllowsExpensiveNetworkAccessKey: cellular,
                ])
                var options: [String: Any] = [:]
                options[AVAssetDownloadTaskMinimumRequiredMediaBitrateKey] = min(bitrate, 200_000_000)
                guard let task = hlsSession.makeAssetDownloadTask(asset: asset, assetTitle: item.name, assetArtworkData: nil, options: options) else {
                    throw JellyfinError.server(0, "Couldn't start the download.")
                }
                task.taskDescription = description
                update(key) {
                    $0.kind = .hls
                    $0.expectedBytes = Whole.int64(Double(bitrate) / 8 * item.runtime)
                    $0.audioIndex = audio
                }
                launch(task, key)
            }
        } catch {
            guard isWanted(key, token) else { return }
            gaveUp(key, JellyfinError.from(error).localizedDescription)
        }
    }

    private func originalURL(_ id: String, _ source: MediaSource, _ client: JellyfinClient) -> URL? {
        #if DEBUG && targetEnvironment(simulator)
        // For CI's check: Jellyfin's demo server lets nobody download, but hands out the same file to play.
        if !graph.auth.canDownload { return client.directStreamURL(itemId: id, source: source) }
        #endif
        return client.downloadURL(itemId: id)
    }

    /** The poster, backdrop and text subtitles, saved next to the video. */
    private func saveExtras(_ item: Item, source: MediaSource?, key: DownloadKey, token: String, client: JellyfinClient) async {
        let fm = FileManager.default
        let stem = DownloadFiles.stem(key.id, token: token)
        func fetch(_ url: URL?, as name: String) async -> String? {
            guard let url, let data = try? await client.file(url), !data.isEmpty else { return nil }
            return (try? data.write(to: Self.folder.appendingPathComponent(name), options: .atomic)) != nil ? name : nil
        }
        let poster = await fetch(item.posterImage.flatMap { client.imageURL($0, maxWidth: 540) }, as: "\(stem)-poster.jpg")
        let backdrop = await fetch((item.landscapeImage ?? item.backdropImage).flatMap { client.imageURL($0, maxWidth: 1080) }, as: "\(stem)-backdrop.jpg")
        var subtitles: [DownloadedSubtitle] = []
        if graph.settings.settings.downloadSubtitles, let source {
            for stream in source.subtitleStreams where !stream.isImageSubtitle {
                let name = "\(stem)-sub-\(stream.index).srt"
                if let saved = await fetch(client.subtitleURL(itemId: key.id, mediaSourceId: source.id, index: stream.index), as: name) {
                    subtitles.append(DownloadedSubtitle(index: stream.index, file: saved, language: stream.language, title: stream.label, isForced: stream.isForced, isDefault: stream.isDefault))
                }
            }
        }
        guard isWanted(key, token), let index = index(key) else {
            // Deleted or started again meanwhile: these belong to nothing.
            for name in [poster, backdrop].compactMap({ $0 }) + subtitles.map(\.file) {
                try? fm.removeItem(at: Self.folder.appendingPathComponent(name))
            }
            return
        }
        // From an attempt that didn't get far.
        let old = all[index].extraFiles
        update(key) {
            $0.posterFile = poster
            $0.backdropFile = backdrop
            $0.subtitles = subtitles
        }
        for name in old { try? fm.removeItem(at: Self.folder.appendingPathComponent(name)) }
    }

    /** Find the background tasks still running from before the app was closed. */
    private func reattach() {
        guard !locked else { return }
        forEachTask { tasks in
            for (task, name) in tasks {
                if let key = self.current(name) {
                    self.liveTasks.insert(key)
                } else {
                    // Left over from a download that was deleted or started again.
                    task.cancel()
                }
            }
            self.attached = true
            self.applyTaskStates()
            self.pump()
            self.requeueLost()
            self.clearLeftovers()
        }
    }

    /**
     * Anything "downloading" with no task is queued again. One that finished
     * while Kinema was closed has no task either, and its news comes just
     * after launch: wait for that first, or it would be downloaded twice.
     */
    private func requeueLost() {
        let lost = all.filter { $0.state == .downloading && !liveTasks.contains($0.key) }
        guard !lost.isEmpty else { return }
        Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            for before in lost {
                guard let index = index(before.key), all[index].state == .downloading,
                      all[index].taskToken == before.taskToken, !liveTasks.contains(before.key) else { continue }
                update(before.key) { $0.state = .queued }
            }
            pump()
        }
    }

    /** Delete files no download knows of (from one deleted while it was being saved), to give back their space. */
    private func clearLeftovers() {
        guard indexWhole else { return }
        let fm = FileManager.default
        let records = all + all.flatMap { $0.replaces ?? [] }
        let keep = Set(records.flatMap { $0.extraFiles + [$0.file].compactMap { $0 } }
            + [Self.indexName, Self.copyName, Self.damagedName, Self.notesName])
        let yesterday = Date().addingTimeInterval(-86_400)
        let files = (try? fm.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where !keep.contains(file.lastPathComponent) {
            guard let changed = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, changed < yesterday else { continue }
            try? fm.removeItem(at: file)
        }
    }

    /** The download that news from the task [name] is about, if it's about the download as it is now. */
    private func current(_ name: DownloadTaskName) -> DownloadKey? {
        all.first { !$0.isDone && name.belongs(to: $0) }?.key
    }

    /** Every background task of both sessions, with its name. */
    private func forEachTask(_ body: @escaping @MainActor ([(URLSessionTask, DownloadTaskName)]) -> Void) {
        let sessions = [fileSession as URLSession?, hlsSession as URLSession?].compactMap { $0 }
        Task {
            var found: [(URLSessionTask, DownloadTaskName)] = []
            for session in sessions {
                for task in await session.allTasks {
                    if let name = DownloadTaskName(task.taskDescription) { found.append((task, name)) }
                }
            }
            body(found)
        }
    }

    /** Set a new task going, unless it has to wait (paused, a video playing, or mobile data). */
    private func launch(_ task: URLSessionTask, _ key: DownloadKey) {
        liveTasks.insert(key)
        if connectionAllows && !pausedForPlayback && index(key).map({ all[$0].state }) == .downloading {
            task.resume()
        }
    }

    func remove(_ id: String) { remove([id]) }

    /**
     * Delete [ids] in one go (or cancel the ones still coming down). One that
     * was to replace a copy already here gives that copy back.
     */
    func remove(_ ids: [String], byHand: Bool = true) {
        guard let profile = graph.auth.activeId else { return }
        var gone: [DownloadRecord] = []
        var back = 0
        for id in Set(ids) {
            guard let index = index(DownloadKey(profileId: profile, id: id)) else { continue }
            gone.append(all[index])
            if let before = all[index].before {
                all[index] = before
                back += 1
            } else {
                all.remove(at: index)
            }
        }
        guard !gone.isEmpty else { return }
        cancelTasks(of: Set(gone.map(\.key)))
        for record in gone { deleteFiles(record) }
        let deleted = gone.filter { $0.before == nil }
        // Not fetched again by Keep the next episodes.
        if byHand { unwanted.formUnion(deleted.filter { $0.item.kind == .episode && !isWatched($0) }.map(\.key)) }
        // What was watched still reaches the server, without the download.
        let untold = deleted.compactMap(\.watchedNote)
        if !untold.isEmpty {
            for note in untold { remember(note) }
            syncWatched()
        }
        save()
        reload()
        if back > 0 { graph.messages.show(back == 1 ? "The copy you had is still here." : "The copies you had are still here.") }
        pump()
    }

    @ObservationIgnored private var pausedForPlayback = false

    /** Hold downloads while a video plays (Settings → Downloads), and carry on after. */
    func pauseForPlayback(_ paused: Bool) {
        guard paused != pausedForPlayback, started else { return }
        pausedForPlayback = paused
        applyTaskStates()
        if !paused { pump() }
    }

    // ---------------------------------------------------- pausing, mobile data --

    /** Whether downloads may use the connection there is now (Settings → Downloads → Download on mobile data). */
    var connectionAllows: Bool {
        let network = graph.network
        return network.known && network.online && (!network.metered || graph.settings.settings.downloadOnCellular)
    }

    /** Waiting for Wi-Fi: on mobile data with downloading on it turned off. */
    var waitingForWiFi: Bool {
        graph.network.known && graph.network.online && graph.network.metered && !graph.settings.settings.downloadOnCellular
    }

    /**
     * Run the tasks that should run and hold the rest: the ones paused, all
     * of them while a video plays (if so set) or on mobile data when that's
     * turned off.
     */
    private func applyTaskStates() {
        guard started else { return }
        forEachTask { tasks in
            let allowed = self.connectionAllows && !self.pausedForPlayback
            for (task, name) in tasks {
                guard let key = self.current(name), let index = self.index(key) else { continue }
                let run = allowed && self.all[index].state == .downloading
                if run, task.state == .suspended {
                    task.resume()
                } else if !run, task.state == .running {
                    task.suspend()
                }
            }
        }
    }

    /**
     * Stop the tasks of [keys], which the caller deletes or gives a new run
     * in the same breath: by the time the tasks are listed, theirs belong to
     * no download any more, and one started since does.
     */
    private func cancelTasks(of keys: Set<DownloadKey>) {
        liveTasks.subtract(keys)
        forEachTask { tasks in
            for (task, name) in tasks where self.current(name) == nil { task.cancel() }
        }
    }

    private func connectionChanged() {
        applyTaskStates()
        pump()
        syncWatched()
        Task { await keepNextEpisodes() }
    }

    /**
     * Settings → Downloads → Download on mobile data was changed. Downloads
     * started while it was off are refused mobile data by the system too, so
     * with it on, the ones waiting on mobile data now start again.
     */
    func cellularSettingChanged() {
        if graph.settings.settings.downloadOnCellular && graph.network.metered {
            for record in all where !record.isDone && record.state != .failed && record.cellularAllowed == false && liveTasks.contains(record.key) {
                cancelTasks(of: [record.key])
                update(record.key) {
                    if $0.state == .downloading { $0.state = .queued }
                    $0.startOver()
                }
            }
        }
        applyTaskStates()
        pump()
    }

    func pause(_ id: String) {
        guard let key = key(id) else { return }
        update(key) { if $0.state == .downloading || $0.state == .queued { $0.state = .paused } }
        applyTaskStates()
        pump()
    }

    func resume(_ id: String) {
        guard let key = key(id), record(id)?.state == .paused else { return }
        let hasTask = liveTasks.contains(key)
        update(key) { $0.state = hasTask ? .downloading : .queued }
        applyTaskStates()
        pump()
    }

    /** Whether every download not finished (and not failed) is paused. */
    var allPaused: Bool {
        let unfinished = active.filter { $0.state != .failed }
        return !unfinished.isEmpty && unfinished.allSatisfy { $0.state == .paused }
    }

    func pauseAll() {
        for record in active where record.state == .downloading || record.state == .queued {
            update(record.key) { $0.state = .paused }
        }
        applyTaskStates()
    }

    func resumeAll() {
        for record in active where record.state == .paused {
            let hasTask = liveTasks.contains(record.key)
            update(record.key) { $0.state = hasTask ? .downloading : .queued }
        }
        applyTaskStates()
        pump()
    }

    func retry(_ id: String) {
        guard let key = key(id), let index = index(key), !all[index].isDone else { return }
        cancelTasks(of: [key])
        deleteVideo(all[index])
        update(key) {
            $0.state = .queued
            $0.error = nil
            $0.startOver()
        }
        pump()
    }

    func removeAll() { remove(records.map(\.id)) }

    private func deleteVideo(_ record: DownloadRecord) {
        if let url = fileURL(for: record) { try? FileManager.default.removeItem(at: url) }
    }

    private func deleteFiles(_ record: DownloadRecord) {
        deleteVideo(record)
        for name in record.extraFiles {
            try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(name))
        }
    }

    /** Stop and forget everything stored for an account that is signed out. */
    func deleteDataFor(_ profileId: String) {
        let gone = all.filter { $0.profileId == profileId }
        cancelTasks(of: Set(gone.map(\.key)))
        all.removeAll { $0.profileId == profileId }
        for record in gone {
            deleteFiles(record)
            for old in record.replaces ?? [] { deleteFiles(old) }
        }
        save()
        // The copy lists them too.
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(Self.copyName))
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(Self.damagedName))
        reload()
        if notes.contains(where: { $0.profileId == profileId }) {
            notes.removeAll { $0.profileId == profileId }
            saveNotes()
        }
        unwanted = unwanted.filter { $0.profileId != profileId }
    }

    // --------------------------------------------------- subtitles added later --

    /**
     * Save the text subtitles the server has for a finished download that
     * weren't there when it was downloaded (found online in the player, or
     * added on the server since), when Settings → Downloads says so or with
     * [force]. The download as it is afterwards, and how many were added.
     */
    @discardableResult
    func refreshSubtitles(_ id: String, force: Bool = false) async -> (record: DownloadRecord, added: Int)? {
        guard force || graph.settings.settings.saveNewSubtitles, let client = graph.auth.client, graph.network.online,
              let record = record(id), record.isDone, let fresh = try? await client.item(id), graph.auth.client === client,
              let source = fresh.mediaSources?.first(where: { $0.id == record.mediaSourceId }) ?? fresh.primarySource
        else { return nil }
        // The server numbers tracks again when a subtitle is added: carry the kept ones over first.
        let before = record.item.mediaSources?.first(where: { $0.id == record.mediaSourceId }) ?? record.item.primarySource
        let map = StreamRemap.indexMap(from: before?.streams ?? [], to: source.streams)
        let kept = record.subtitles.map { subtitle -> DownloadedSubtitle in
            var moved = subtitle
            moved.index = map[subtitle.index] ?? subtitle.index
            return moved
        }
        let have = Set(kept.map(\.index))
        var added: [DownloadedSubtitle] = []
        for stream in source.subtitleStreams where !stream.isImageSubtitle && !have.contains(stream.index) {
            // Numbered by the server, which numbers again: a name of its own each time.
            let name = "\(DownloadFiles.stem(id, token: UUID().uuidString))-sub-\(stream.index).srt"
            guard let url = client.subtitleURL(itemId: id, mediaSourceId: source.id, index: stream.index),
                  let data = try? await client.file(url), !data.isEmpty,
                  (try? data.write(to: Self.folder.appendingPathComponent(name), options: .atomic)) != nil
            else { continue }
            added.append(DownloadedSubtitle(index: stream.index, file: name, language: stream.language, title: stream.label, isForced: stream.isForced, isDefault: stream.isDefault))
        }
        // Deleted (or being downloaded again) while the subtitles came.
        guard let there = self.index(record.key), all[there].isDone, all[there].file == record.file else {
            for subtitle in added { try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(subtitle.file)) }
            return nil
        }
        // The fresh details list the new tracks, so the player offers them.
        update(record.key) {
            $0.item = fresh
            $0.subtitles = kept + added
            $0.audioIndex = $0.audioIndex.map { map[$0] ?? $0 }
        }
        guard let updated = self.record(id) else { return nil }
        return (updated, added.count)
    }

    // ------------------------------------------------------------- watched --

    /** Watched: as just seen or marked here, else as the server last said. */
    func isWatched(_ record: DownloadRecord) -> Bool {
        if record.pendingSync { return record.isWatched }
        return graph.library.playedOverrides[record.id] ?? record.isWatched
    }

    /** Where to carry on with a download that was started and not finished (ticks), or 0. */
    func startedTicks(_ record: DownloadRecord) -> Int64 {
        if isWatched(record) { return 0 }
        if !record.pendingSync, let ticks = graph.library.positionOverrides[record.id] { return ticks }
        return record.resumeTicks
    }

    /** Mark downloads as watched or not, with or without a connection. */
    func setWatched(_ ids: [String], _ watched: Bool) {
        let wanted = Set(ids)
        let now = Date()
        for index in all.indices where all[index].profileId == graph.auth.activeId && wanted.contains(all[index].id) {
            guard isWatched(all[index]) != watched || startedTicks(all[index]) > 0 else { continue }
            all[index].watched(ticks: 0, played: watched, marked: true, at: now)
            graph.library.noteMarked(all[index].id, played: watched)
        }
        save()
        reload()
        syncWatched()
    }

    /**
     * Remember how far a download was watched. While it plays that's only
     * kept on the phone; when it's paused or [stopped], the server is told.
     */
    func noteWatched(_ item: Item, ticks: Int64, duration: Double, stopped: Bool = true) {
        guard duration > 0 else { return }
        let watched = WatchedNote.isWatched(ticks: ticks, duration: duration)
        if let record = record(item.id) {
            // A look at the start doesn't undo "watched", or lose the place.
            if watched != nil || (!isWatched(record) && ticks >= startedTicks(record)) {
                update(record.key) { $0.watched(ticks: ticks, played: watched ?? false) }
            }
        } else if let watched, stopped, let profile = graph.auth.activeId {
            // Deleted while it played.
            remember(WatchedNote(id: item.id, profileId: profile, positionTicks: ticks, played: watched, at: Date()))
        }
        if stopped { syncWatched() }
    }

    /** A stream stopped and the server couldn't be told: keep it for later. */
    func noteUnreported(_ id: String, profileId: String, ticks: Int64, duration: Double, at: Date) {
        guard let watched = WatchedNote.isWatched(ticks: ticks, duration: duration) else { return }
        remember(WatchedNote(id: id, profileId: profileId, positionTicks: ticks, played: watched, at: at))
        retryLater()
    }

    private func remember(_ note: WatchedNote) {
        notes.removeAll { $0.id == note.id && $0.profileId == note.profileId }
        notes.append(note)
        saveNotes()
    }

    @ObservationIgnored private var syncing: Task<Void, Never>?
    @ObservationIgnored private var syncAgain = false
    @ObservationIgnored private var lastFetch: Date?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var retryDelay: Double = 30

    /**
     * Bring the phone and the server together: send what was watched or
     * marked here, then fetch what was watched elsewhere. Runs whenever
     * there's a chance: the app opens, a connection comes back, something is
     * paused, stopped or marked, and when Downloads is opened.
     */
    func syncWatched(force: Bool = false) {
        guard graph.auth.client != nil, graph.network.online else { return }
        guard syncing == nil else {
            syncAgain = true
            return
        }
        syncing = Task {
            await exchangeWatched(force: force)
            syncing = nil
            if syncAgain {
                syncAgain = false
                syncWatched()
            }
        }
    }

    /** The same, waiting for it (pulling the Downloads page down). */
    func refreshWatched() async {
        syncWatched(force: true)
        await syncing?.value
    }

    private func exchangeWatched(force: Bool) async {
        guard let client = graph.auth.client, let profile = graph.auth.activeId else { return }
        // Oldest first, so the last word on something is the newest.
        let waiting = (all.filter { $0.profileId == profile }.compactMap(\.watchedNote) + notes.filter { $0.profileId == profile })
            .sorted { ($0.at ?? .distantPast) < ($1.at ?? .distantPast) }
        if !waiting.isEmpty {
            switch await send(waiting, client) {
            case .unreachable:
                retryLater()
                return
            case .someWait:
                // The server had trouble with one of them; the rest carries on.
                retryLater()
            case .all:
                retryDelay = 30
            }
            guard graph.auth.client === client else { return }
            graph.library.invalidate()
        }
        // Not on every turn of a tab: once in a while is enough.
        if !force, waiting.isEmpty, let lastFetch, Date().timeIntervalSince(lastFetch) < 15 { return }
        let ids = all.filter { $0.profileId == profile && $0.isDone }.map(\.id)
        guard !ids.isEmpty, let server = try? await client.userData(ids), graph.auth.client === client else { return }
        lastFetch = Date()
        var changed = false
        for index in all.indices where all[index].profileId == profile && !all[index].pendingSync {
            guard let data = server[all[index].id], data != all[index].item.userData || all[index].localPlayed != nil else { continue }
            all[index].settled(data)
            // Newer than what this session knew.
            graph.library.forget(all[index].id)
            changed = true
        }
        if changed {
            save()
            reload()
        }
    }

    private enum Sent {
        case all, someWait, unreachable
    }

    /** Tell the server; one it won't hear doesn't hold up the others. */
    private func send(_ waiting: [WatchedNote], _ client: JellyfinClient) async -> Sent {
        // What it has now: something watched on another device since stays.
        guard let server = try? await client.userData(waiting.map(\.id)) else { return .unreachable }
        var result = Sent.all
        for note in waiting {
            let before = server[note.id]
            if let before, note.isOutdated(by: before) {
                settle(note, before)
                if graph.auth.client === client { graph.library.forget(note.id) }
                continue
            }
            do {
                if note.marked {
                    settle(note, try await client.setPlayed(note.id, note.played))
                } else {
                    try await client.updateUserData(note.id, note.update)
                    settle(note, note.applied(to: before))
                }
            } catch {
                switch JellyfinError.from(error) {
                case .notFound:
                    // Not on the server any more: nothing left to tell.
                    settle(note, note.applied(to: before))
                case .network, .cancelled, .unauthorized:
                    return .unreachable
                case .forbidden, .server(400, _), .server(405, _), .server(422, _):
                    // Refused for good: asking again won't change that.
                    settle(note, before ?? note.applied(to: nil))
                default:
                    result = .someWait
                }
            }
        }
        return result
    }

    /** [note] is dealt with, unless something newer was watched in the meantime. */
    private func settle(_ note: WatchedNote, _ data: UserData) {
        if notes.contains(note) {
            notes.removeAll { $0 == note }
            saveNotes()
        }
        guard let index = index(DownloadKey(profileId: note.profileId, id: note.id)), all[index].watchedNote == note else { return }
        all[index].settled(data)
        save()
        reload()
    }

    /** The server couldn't be reached though there's a connection (away from home, say): ask again in a while. */
    private func retryLater() {
        retryTask?.cancel()
        let delay = retryDelay
        retryDelay = min(600, retryDelay * 2)
        retryTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            syncWatched()
        }
    }

    // ------------------------------------------------------------ helpers --

    /** [name] is here and whole, as [file]. */
    fileprivate func finished(_ name: DownloadTaskName, file: String, kind: DownloadKind, bytes: Int64) {
        guard let key = current(name), let index = index(key) else { return }
        liveTasks.remove(key)
        let old = all[index].replaces ?? []
        update(key) {
            $0.state = .done
            $0.file = file
            $0.kind = kind
            $0.bytes = bytes
            $0.progress = 1
            $0.taskToken = nil
            $0.replaces = nil
        }
        // The copy it was to replace.
        for record in old { deleteFiles(record) }
        if key.profileId == graph.auth.activeId, let record = record(key.id) { graph.messages.show("Downloaded “\(record.item.name)”", .success) }
        pump()
    }

    fileprivate func failed(_ name: DownloadTaskName, _ error: Error?) {
        guard let key = current(name), let index = index(key) else { return }
        liveTasks.remove(key)
        deleteVideo(all[index])
        if let error = error as? URLError, error.code == .cancelled {
            // Not by Kinema (that names a new run first): iOS stops downloads
            // when the app is closed in the app switcher. Start over.
            update(key) {
                if $0.state == .downloading { $0.state = .queued }
                $0.startOver()
            }
            pump()
            return
        }
        gaveUp(key, error.map { JellyfinError.from($0).localizedDescription } ?? "The download stopped.")
    }

    /** A download failed. One that was to replace a copy here leaves that copy in place. */
    private func gaveUp(_ key: DownloadKey, _ reason: String) {
        guard let index = index(key) else { return }
        if let before = all[index].before {
            let failed = all[index]
            all[index] = before
            deleteFiles(failed)
            save()
            reload()
            if key.profileId == graph.auth.activeId {
                graph.messages.error("“\(before.item.name)” couldn't be downloaded again, so the copy you had stays. \(reason)")
            }
        } else {
            update(key) {
                $0.state = .failed
                $0.error = reason
                $0.file = nil
            }
        }
        pump()
    }

    /** Where AVFoundation puts a movie package; whether it's whole is only known when its task ends. */
    fileprivate func saved(_ name: DownloadTaskName, file: String, at location: URL) {
        guard !locked else { return }
        guard let key = current(name) else {
            // A download deleted or started again since: what came in isn't wanted.
            try? FileManager.default.removeItem(at: location)
            return
        }
        update(key) {
            $0.file = file
            $0.kind = .hls
        }
    }

    /** A movie package's task has ended without an error, so the package is whole. */
    fileprivate func packageEnded(_ name: DownloadTaskName) {
        guard let key = current(name), let index = index(key) else { return }
        guard let file = all[index].file, let url = fileURL(for: all[index]) else {
            failed(name, nil)
            return
        }
        finished(name, file: file, kind: .hls, bytes: Self.size(of: url))
    }

    fileprivate func expectedBytes(_ name: DownloadTaskName) -> Int64 {
        current(name).flatMap(index).flatMap { all[$0].expectedBytes } ?? 0
    }

    fileprivate func progressed(_ name: DownloadTaskName, _ fraction: Double, bytes: Int64?) {
        guard fraction.isFinite, let key = current(name), let index = index(key) else { return }
        // Not saved on every step; the index is written when the state changes.
        all[index].progress = min(0.999, max(0, fraction))
        if let bytes { all[index].bytes = bytes }
        if key.profileId == graph.auth.activeId, let shown = records.firstIndex(where: { $0.id == key.id }) {
            records[shown].progress = all[index].progress
            records[shown].bytes = all[index].bytes
        }
    }

    /** Take in a file that has come down whole, or say what's wrong with it. */
    fileprivate func received(_ name: DownloadTaskName, _ location: URL, _ response: URLResponse?) {
        guard let key = current(name), let index = index(key) else { return }
        let http = response as? HTTPURLResponse
        if let status = http?.statusCode, !(200..<300).contains(status) {
            failed(name, status == 403 ? JellyfinError.forbidden : .server(status, nil))
            return
        }
        let bytes = Self.size(of: location)
        let head = (try? FileHandle(forReadingFrom: location)).flatMap { handle -> Data? in
            defer { try? handle.close() }
            return try? handle.read(upToCount: 16)
        } ?? Data()
        guard DownloadFiles.looksLikeVideo(head) else {
            failed(name, JellyfinError.network("The server sent something that isn't a video. If you sign in to a page before reaching it, sign in there first."))
            return
        }
        guard DownloadFiles.isWhole(bytes: bytes, announced: response?.expectedContentLength ?? 0, library: all[index].expectedBytes) else {
            failed(name, JellyfinError.network("Only a part of the file arrived."))
            return
        }
        let file = "\(DownloadFiles.stem(key.id, token: name.token ?? UUID().uuidString)).\(DownloadFiles.ending(of: http?.suggestedFilename))"
        let target = Self.folder.appendingPathComponent(file)
        do {
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: location, to: target)
            finished(name, file: file, kind: .original, bytes: bytes)
        } catch {
            failed(name, error)
        }
    }

    nonisolated static func size(of url: URL) -> Int64 {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }
        if !isDirectory.boolValue {
            return (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        }
        var total: Int64 = 0
        if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let file as URL in enumerator {
                total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return total
    }
}

// Both sessions call these on the main queue, in order, so they're dealt with
// right there: a file is gone, or its task over, once a call returns.
extension DownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let name = DownloadTaskName(downloadTask.taskDescription) else { return }
        let response = downloadTask.response
        MainActor.assumeIsolated { self.received(name, location, response) }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let name = DownloadTaskName(downloadTask.taskDescription) else { return }
        MainActor.assumeIsolated {
            let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : self.expectedBytes(name)
            self.progressed(name, expected > 0 ? Double(totalBytesWritten) / Double(expected) : 0, bytes: totalBytesWritten)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let name = DownloadTaskName(task.taskDescription) else { return }
        let isPackage = task is AVAssetDownloadTask
        MainActor.assumeIsolated {
            if let error {
                self.failed(name, error)
            } else if isPackage {
                self.packageEnded(name)
            }
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let name = session.configuration.identifier ?? ""
        MainActor.assumeIsolated { self.backgroundCompletions.removeValue(forKey: name)?() }
    }
}

extension DownloadManager: AVAssetDownloadDelegate {
    /** Also called for a download that was stopped or failed, with the part there is. */
    nonisolated func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didFinishDownloadingTo location: URL) {
        guard let name = DownloadTaskName(assetDownloadTask.taskDescription) else { return }
        // Kept relative to the app's home: the full path changes between app updates.
        let home = NSHomeDirectory()
        let relative = location.path.hasPrefix(home) ? String(location.path.dropFirst(home.count + 1)) : location.relativePath
        MainActor.assumeIsolated { self.saved(name, file: relative, at: location) }
    }

    nonisolated func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didLoad timeRange: CMTimeRange, totalTimeRangesLoaded loadedTimeRanges: [NSValue], timeRangeExpectedToLoad: CMTimeRange) {
        guard let name = DownloadTaskName(assetDownloadTask.taskDescription) else { return }
        let loaded = loadedTimeRanges.reduce(0.0) { $0 + $1.timeRangeValue.duration.seconds }
        let expected = timeRangeExpectedToLoad.duration.seconds
        MainActor.assumeIsolated { self.progressed(name, expected > 0 ? loaded / expected : 0, bytes: nil) }
    }
}
