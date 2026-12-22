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
    @ObservationIgnored var backgroundCompletion: (() -> Void)?

    @ObservationIgnored private var fileSession: URLSession!
    @ObservationIgnored private var hlsSession: AVAssetDownloadURLSession!
    /** Which download each task is for. */
    /** The downloads with a background task, running or held. */
    @ObservationIgnored private var liveTasks: Set<String> = []
    @ObservationIgnored private var started = false

    private static let indexName = "downloads.json"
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
        let fileConfig = URLSessionConfiguration.background(withIdentifier: "app.kinema.ios.downloads")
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
    }

    // ------------------------------------------------------------ the index --

    private var indexURL: URL { Self.folder.appendingPathComponent(Self.indexName) }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        all = (try? decoder.decode([DownloadRecord].self, from: data)) ?? []
    }

    private var notesURL: URL { Self.folder.appendingPathComponent(Self.notesName) }

    private func loadNotes() {
        guard let data = try? Data(contentsOf: notesURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        notes = (try? decoder.decode([WatchedNote].self, from: data)) ?? []
    }

    private func saveNotes() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(notes) { try? data.write(to: notesURL, options: .atomic) }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(all) { try? data.write(to: indexURL, options: .atomic) }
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

    private func update(_ id: String, _ change: (inout DownloadRecord) -> Void) {
        guard let index = all.firstIndex(where: { $0.id == id && $0.profileId == graph.auth.activeId }) ?? all.firstIndex(where: { $0.id == id }) else { return }
        change(&all[index])
        save()
        reload()
    }

    func record(_ id: String) -> DownloadRecord? {
        records.first { $0.id == id }
    }

    var usedBytes: Int64 {
        all.filter(\.isDone).reduce(0) { $0 + $1.bytes }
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

    /** Download [items] at [quality], in [audioLanguage] where the server makes a copy ("": the usual one). */
    func download(_ items: [Item], quality: DownloadQuality, audioLanguage: String = "") {
        if graph.network.metered && !graph.settings.settings.downloadOnCellular {
            graph.messages.show("Downloads wait for Wi-Fi (change this in Settings → Downloads).")
        }
        let added = enqueue(items, quality: quality, automatic: false, audioLanguage: audioLanguage)
        if added > 0 {
            graph.messages.show(added == 1 ? "Downloading “\(items.first?.name ?? "")”" : "Downloading \(added) episodes", .success)
        } else {
            graph.messages.show("Already downloaded.")
        }
        // A show downloaded from now has its next episodes kept, too.
        Task { await keepNextEpisodes() }
    }

    /** Queue the ones of [items] not downloaded yet; how many were. */
    @discardableResult
    private func enqueue(_ items: [Item], quality: DownloadQuality, automatic: Bool, audioLanguage: String) -> Int {
        guard let profile = graph.auth.activeId else { return 0 }
        var added = 0
        for item in items where item.isPlayable {
            if all.contains(where: { $0.id == item.id && $0.profileId == profile }) { continue }
            var record = DownloadRecord(id: item.id, profileId: profile, item: item, mediaSourceId: item.primarySource?.id, kind: .original, quality: quality)
            record.state = .queued
            record.automatic = automatic ? true : nil
            record.audioLanguage = audioLanguage.isEmpty ? nil : audioLanguage
            all.append(record)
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
              let client = graph.auth.client else { return }
        keeping = true
        defer { keeping = false }
        let shows = Set(records.compactMap { $0.item.kind == .episode ? $0.item.seriesId : nil })
        var wanted: [Item] = []
        for seriesId in shows.sorted() {
            guard let episodes = try? await client.episodes(seriesId: seriesId) else { continue }
            // Watched here and not told to the server yet counts as watched.
            let isPlayed: (Item) -> Bool = { episode in
                self.graph.library.isPlayed(episode) || self.record(episode.id)?.localPlayed == true
            }
            let next = NextEpisodes.toKeep(episodes, count: settings.keepNextEpisodes, isPlayed: isPlayed)
            wanted += next.filter { record($0.id) == nil }
            if settings.removeWatchedDownloads {
                let watched = Set(episodes.filter(isPlayed).map(\.id))
                for record in records where record.automatic == true && watched.contains(record.id) && graph.player.item?.id != record.id {
                    remove(record.id)
                }
            }
        }
        enqueue(wanted, quality: settings.downloadQuality, automatic: true, audioLanguage: settings.downloadAudioLanguage)
    }

    /** Start queued downloads, as many at once as Settings → Downloads allows. */
    private func pump() {
        let limit = max(1, min(5, graph.settings.settings.concurrentDownloads))
        let running = all.filter { $0.state == .downloading }.count
        guard running < limit, !pausedForPlayback, connectionAllows else { return }
        let queued = all.filter { $0.state == .queued && $0.profileId == graph.auth.activeId }.prefix(limit - running)
        for record in queued {
            update(record.id) { $0.state = .downloading; $0.error = nil }
            Task { await begin(record.id) }
        }
    }

    private func begin(_ id: String) async {
        guard let client = graph.auth.client, let record = all.first(where: { $0.id == id }) else { return }
        do {
            // Fresh details: the file's tracks, chapters and the user's progress.
            let item = (try? await client.item(id)) ?? record.item
            let source = item.mediaSources?.first { $0.id == record.mediaSourceId } ?? item.primarySource
            update(id) {
                $0.item = item
                $0.mediaSourceId = source?.id
            }
            await saveExtras(item, source: source, id: id)
            let original = record.quality == .original
            // Mobile data is also refused by the system itself, for when Kinema isn't running.
            let cellular = graph.settings.settings.downloadOnCellular
            let token = UUID().uuidString
            update(id) {
                $0.taskToken = token
                $0.cellularAllowed = cellular
            }
            let description = Self.describe(id, token)
            // The server's copy can hold one audio track: the language asked for, else the usual one.
            let language = DownloadAudio.wanted(record.audioLanguage, watching: graph.settings.settings.audioLanguage, server: graph.auth.user?.configuration?.audioLanguagePreference)
            let audio = source.flatMap { StreamResolver.audioIndex($0, language: language) }
            if original, let source, StreamResolver.offlinePlayable(source), let url = client.downloadURL(itemId: id) {
                update(id) {
                    $0.kind = .original
                    $0.expectedBytes = source.size
                    $0.audioIndex = nil
                }
                var request = URLRequest(url: url)
                request.setValue(client.authorization, forHTTPHeaderField: "Authorization")
                request.allowsCellularAccess = cellular
                request.allowsExpensiveNetworkAccess = cellular
                let task = fileSession.downloadTask(with: request)
                task.taskDescription = description
                liveTasks.insert(id)
                launch(task, id)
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
                liveTasks.insert(id)
                update(id) {
                    $0.kind = .hls
                    $0.expectedBytes = Int64(Double(bitrate) / 8 * item.runtime)
                    $0.audioIndex = audio
                }
                launch(task, id)
            }
        } catch {
            update(id) {
                $0.state = .failed
                $0.error = JellyfinError.from(error).localizedDescription
            }
            pump()
        }
    }

    /** The poster, backdrop and text subtitles, saved next to the video. */
    private func saveExtras(_ item: Item, source: MediaSource?, id: String) async {
        guard let client = graph.auth.client else { return }
        let fm = FileManager.default
        func fetch(_ url: URL?, as name: String) async -> String? {
            guard let url, let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode ?? 200 < 300 else { return nil }
            let target = Self.folder.appendingPathComponent(name)
            try? fm.removeItem(at: target)
            return (try? data.write(to: target)) != nil ? name : nil
        }
        let poster = await fetch(item.posterImage.flatMap { client.imageURL($0, maxWidth: 540) }, as: "\(id)-poster.jpg")
        let backdrop = await fetch((item.landscapeImage ?? item.backdropImage).flatMap { client.imageURL($0, maxWidth: 1080) }, as: "\(id)-backdrop.jpg")
        var subtitles: [DownloadedSubtitle] = []
        if graph.settings.settings.downloadSubtitles, let source {
            for stream in source.subtitleStreams where !stream.isImageSubtitle {
                let name = "\(id)-sub-\(stream.index).srt"
                if let saved = await fetch(client.subtitleURL(itemId: id, mediaSourceId: source.id, index: stream.index), as: name) {
                    subtitles.append(DownloadedSubtitle(index: stream.index, file: saved, language: stream.language, title: stream.label, isForced: stream.isForced, isDefault: stream.isDefault))
                }
            }
        }
        update(id) {
            $0.posterFile = poster
            $0.backdropFile = backdrop
            $0.subtitles = subtitles
        }
    }

    /** Find the background tasks still running from before the app was closed. */
    private func reattach() {
        forEachTask { tasks in
            let current = tasks.filter { task, id, token in
                guard let record = self.all.first(where: { $0.id == id }), !record.isDone,
                      token == nil || record.taskToken == nil || token == record.taskToken else {
                    // Left over from a download that was deleted or started again.
                    task.cancel()
                    return false
                }
                return true
            }
            self.liveTasks = Set(current.map { $0.1 })
            // Anything "downloading" with no task is queued again.
            for record in self.all where record.state == .downloading && !self.liveTasks.contains(record.id) {
                self.update(record.id) { $0.state = .queued }
            }
            self.applyTaskStates()
            self.pump()
        }
    }

    /** "id" alone (older versions) or "id", a line break and the task's token. */
    private static func describe(_ id: String, _ token: String) -> String { "\(id)\n\(token)" }

    nonisolated fileprivate static func parse(_ description: String?) -> (id: String, token: String?)? {
        guard let description, !description.isEmpty else { return nil }
        let parts = description.split(separator: "\n", maxSplits: 1).map(String.init)
        return (parts[0], parts.count > 1 ? parts[1] : nil)
    }

    /** Whether news from the task named [token] is about the download as it is now. */
    private func isCurrent(_ id: String, _ token: String?) -> Bool {
        guard let record = all.first(where: { $0.id == id }) else { return false }
        return token == nil || record.taskToken == nil || token == record.taskToken
    }

    /** Every background task of both sessions, with the download each is for. */
    private func forEachTask(_ body: @escaping @MainActor ([(URLSessionTask, String, String?)]) -> Void) {
        let sessions = [fileSession as URLSession?, hlsSession as URLSession?].compactMap { $0 }
        Task {
            var found: [(URLSessionTask, String, String?)] = []
            for session in sessions {
                for task in await session.allTasks {
                    if let parsed = Self.parse(task.taskDescription) { found.append((task, parsed.id, parsed.token)) }
                }
            }
            body(found)
        }
    }

    /** Set a new task going, unless it has to wait (paused, a video playing, or mobile data). */
    private func launch(_ task: URLSessionTask, _ id: String) {
        if connectionAllows && !pausedForPlayback && all.first(where: { $0.id == id })?.state == .downloading {
            task.resume()
        }
    }

    func remove(_ id: String) { remove([id]) }

    /** Delete [ids] in one go (or cancel the ones still coming down). */
    func remove(_ ids: [String]) {
        var gone: [DownloadRecord] = []
        for id in Set(ids) {
            guard let index = all.firstIndex(where: { $0.id == id && $0.profileId == graph.auth.activeId }) ?? all.firstIndex(where: { $0.id == id }) else { continue }
            gone.append(all.remove(at: index))
        }
        guard !gone.isEmpty else { return }
        cancelTasks(of: Set(gone.map(\.id)))
        for record in gone { deleteFiles(record) }
        // What was watched still reaches the server, without the download.
        let untold = gone.compactMap(\.watchedNote)
        if !untold.isEmpty {
            for note in untold { remember(note) }
            syncWatched()
        }
        save()
        reload()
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
        let allowed = connectionAllows && !pausedForPlayback
        forEachTask { tasks in
            for (task, id, token) in tasks {
                guard self.isCurrent(id, token) else { continue }
                let run = allowed && self.all.first(where: { $0.id == id })?.state == .downloading
                if run, task.state == .suspended {
                    task.resume()
                } else if !run, task.state == .running {
                    task.suspend()
                }
            }
        }
    }

    private func cancelTasks(of id: String) { cancelTasks(of: [id]) }

    private func cancelTasks(of ids: Set<String>) {
        liveTasks.subtract(ids)
        forEachTask { tasks in
            for (task, taskId, _) in tasks where ids.contains(taskId) { task.cancel() }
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
            for record in all where !record.isDone && record.state != .failed && record.cellularAllowed == false && liveTasks.contains(record.id) {
                cancelTasks(of: record.id)
                update(record.id) {
                    if $0.state == .downloading { $0.state = .queued }
                    $0.taskToken = nil
                    $0.progress = 0
                    $0.bytes = 0
                }
            }
        }
        applyTaskStates()
        pump()
    }

    func pause(_ id: String) {
        update(id) { if $0.state == .downloading || $0.state == .queued { $0.state = .paused } }
        applyTaskStates()
        pump()
    }

    func resume(_ id: String) {
        guard all.first(where: { $0.id == id })?.state == .paused else { return }
        let hasTask = liveTasks.contains(id)
        update(id) { $0.state = hasTask ? .downloading : .queued }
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
            update(record.id) { $0.state = .paused }
        }
        applyTaskStates()
    }

    func resumeAll() {
        for record in active where record.state == .paused {
            let hasTask = liveTasks.contains(record.id)
            update(record.id) { $0.state = hasTask ? .downloading : .queued }
        }
        applyTaskStates()
        pump()
    }

    func retry(_ id: String) {
        cancelTasks(of: id)
        update(id) {
            $0.state = .queued
            $0.error = nil
            $0.progress = 0
            $0.taskToken = nil
        }
        pump()
    }

    func removeAll() { remove(records.map(\.id)) }

    private func deleteFiles(_ record: DownloadRecord) {
        let fm = FileManager.default
        if let url = fileURL(for: record) { try? fm.removeItem(at: url) }
        for name in [record.posterFile, record.backdropFile].compactMap({ $0 }) + record.subtitles.map(\.file) {
            try? fm.removeItem(at: Self.folder.appendingPathComponent(name))
        }
    }

    /** Forget everything stored for an account that was signed out. */
    func deleteDataFor(_ profileId: String) {
        for record in all where record.profileId == profileId { deleteFiles(record) }
        all.removeAll { $0.profileId == profileId }
        save()
        reload()
        if notes.contains(where: { $0.profileId == profileId }) {
            notes.removeAll { $0.profileId == profileId }
            saveNotes()
        }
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
              let record = record(id), record.isDone, let fresh = try? await client.item(id),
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
            let name = "\(id)-sub-\(stream.index).srt"
            guard let url = client.subtitleURL(itemId: id, mediaSourceId: source.id, index: stream.index),
                  let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode ?? 200 < 300, !data.isEmpty,
                  (try? data.write(to: Self.folder.appendingPathComponent(name), options: .atomic)) != nil
            else { continue }
            added.append(DownloadedSubtitle(index: stream.index, file: name, language: stream.language, title: stream.label, isForced: stream.isForced, isDefault: stream.isDefault))
        }
        // The fresh details list the new tracks, so the player offers them.
        update(id) {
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
                update(item.id) { $0.watched(ticks: ticks, played: watched ?? false) }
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
            guard await send(waiting, client) else {
                retryLater()
                return
            }
            retryDelay = 30
            graph.library.invalidate()
        }
        // Not on every turn of a tab: once in a while is enough.
        if !force, waiting.isEmpty, let lastFetch, Date().timeIntervalSince(lastFetch) < 15 { return }
        let ids = all.filter { $0.profileId == profile && $0.isDone }.map(\.id)
        guard !ids.isEmpty, let server = try? await client.userData(ids) else { return }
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

    /** Tell the server; false when it can't be reached and the rest has to wait. */
    private func send(_ waiting: [WatchedNote], _ client: JellyfinClient) async -> Bool {
        // What it has now: something watched on another device since stays.
        guard let server = try? await client.userData(waiting.map(\.id)) else { return false }
        var allSent = true
        for note in waiting {
            let before = server[note.id]
            if let before, note.isOutdated(by: before) {
                settle(note, before)
                graph.library.forget(note.id)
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
                    return false
                default:
                    allSent = false
                }
            }
        }
        return allSent
    }

    /** [note] is dealt with, unless something newer was watched in the meantime. */
    private func settle(_ note: WatchedNote, _ data: UserData) {
        if notes.contains(note) {
            notes.removeAll { $0 == note }
            saveNotes()
        }
        guard let index = all.firstIndex(where: { $0.id == note.id && $0.profileId == note.profileId }), all[index].watchedNote == note else { return }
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

    fileprivate func finished(_ id: String, token: String?, file: String, kind: DownloadKind, bytes: Int64) {
        guard isCurrent(id, token), all.first(where: { $0.id == id })?.isDone == false else {
            // A download deleted or started again since: what came in isn't wanted.
            let base = kind == .hls ? URL(fileURLWithPath: NSHomeDirectory()) : Self.folder
            try? FileManager.default.removeItem(at: base.appendingPathComponent(file))
            return
        }
        liveTasks.remove(id)
        update(id) {
            $0.state = .done
            $0.file = file
            $0.kind = kind
            $0.bytes = bytes
            $0.progress = 1
        }
        if let record = record(id) { graph.messages.show("Downloaded “\(record.item.name)”", .success) }
        pump()
    }

    fileprivate func failed(_ id: String, token: String?, _ error: Error?) {
        if let error = error as? URLError, error.code == .cancelled { return }
        guard isCurrent(id, token) else { return }
        liveTasks.remove(id)
        update(id) {
            $0.state = .failed
            $0.error = error.map { JellyfinError.from($0).localizedDescription } ?? "The download stopped."
        }
        pump()
    }

    fileprivate func progressed(_ id: String, token: String?, _ fraction: Double, bytes: Int64?) {
        guard isCurrent(id, token), let index = all.firstIndex(where: { $0.id == id }) else { return }
        // Not saved on every step; the index is written when the state changes.
        all[index].progress = min(0.999, max(0, fraction))
        if let bytes { all[index].bytes = bytes }
        if let shown = records.firstIndex(where: { $0.id == id }) {
            records[shown].progress = all[index].progress
            records[shown].bytes = all[index].bytes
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

extension DownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The file is gone once this returns, so it is moved now, on this thread.
        guard let (id, token) = DownloadManager.parse(downloadTask.taskDescription) else { return }
        let response = downloadTask.response as? HTTPURLResponse
        guard (response?.statusCode ?? 200) < 300 else {
            let status = response?.statusCode ?? 0
            Task { @MainActor in self.failed(id, token: token, JellyfinError.server(status, nil)) }
            return
        }
        let suggested = response?.suggestedFilename.flatMap { $0.split(separator: ".").last.map(String.init) } ?? "mp4"
        let name = "\(id).\(suggested.lowercased())"
        let target = DownloadManager.folder.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: target)
        do {
            try FileManager.default.moveItem(at: location, to: target)
            let bytes = DownloadManager.size(of: target)
            Task { @MainActor in self.finished(id, token: token, file: name, kind: .original, bytes: bytes) }
        } catch {
            Task { @MainActor in self.failed(id, token: token, error) }
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let (id, token) = DownloadManager.parse(downloadTask.taskDescription) else { return }
        Task { @MainActor in
            let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : (self.record(id)?.expectedBytes ?? 0)
            self.progressed(id, token: token, expected > 0 ? Double(totalBytesWritten) / Double(expected) : 0, bytes: totalBytesWritten)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let (id, token) = DownloadManager.parse(task.taskDescription) else { return }
        Task { @MainActor in self.failed(id, token: token, error) }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            self.backgroundCompletion?()
            self.backgroundCompletion = nil
        }
    }
}

extension DownloadManager: AVAssetDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didFinishDownloadingTo location: URL) {
        guard let (id, token) = DownloadManager.parse(assetDownloadTask.taskDescription) else { return }
        // Kept relative to the app's home: the full path changes between app updates.
        let home = NSHomeDirectory()
        let relative = location.path.hasPrefix(home) ? String(location.path.dropFirst(home.count + 1)) : location.relativePath
        let bytes = DownloadManager.size(of: location)
        Task { @MainActor in self.finished(id, token: token, file: relative, kind: .hls, bytes: bytes) }
    }

    nonisolated func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didLoad timeRange: CMTimeRange, totalTimeRangesLoaded loadedTimeRanges: [NSValue], timeRangeExpectedToLoad: CMTimeRange) {
        guard let (id, token) = DownloadManager.parse(assetDownloadTask.taskDescription) else { return }
        let loaded = loadedTimeRanges.reduce(0.0) { $0 + $1.timeRangeValue.duration.seconds }
        let expected = timeRangeExpectedToLoad.duration.seconds
        Task { @MainActor in
            self.progressed(id, token: token, expected > 0 ? loaded / expected : 0, bytes: nil)
        }
    }
}
