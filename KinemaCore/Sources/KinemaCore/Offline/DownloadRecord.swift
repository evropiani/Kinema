import Foundation

enum DownloadState: String, Codable, Hashable {
    case queued, downloading, paused, failed, done
}

/** How a downloaded copy was made. */
enum DownloadKind: String, Codable, Hashable {
    /** The original file, as it is on the server. */
    case original
    /** An HLS copy made by the server (repackaged or converted), kept as an AVFoundation movie package. */
    case hls
}

/** A subtitle track saved next to a download. */
struct DownloadedSubtitle: Codable, Hashable, Identifiable {
    var index: Int
    var file: String
    var language: String?
    var title: String
    var isForced: Bool
    var isDefault: Bool

    var id: Int { index }
}

/**
 * One downloaded (or downloading) movie or episode: everything needed to
 * list it and play it with no connection, and to tell the server later how
 * far it was watched.
 */
struct DownloadRecord: Codable, Hashable, Identifiable {
    /** The item's id on the server. */
    var id: String
    /** The account (server + user) it belongs to. */
    var profileId: String
    var item: Item
    var mediaSourceId: String?
    var kind: DownloadKind
    var quality: DownloadQuality
    var state: DownloadState
    /** Path relative to the downloads folder (or, for HLS packages, to the app's home). */
    var file: String?
    var bytes: Int64 = 0
    var expectedBytes: Int64?
    var progress: Double = 0
    var error: String?
    var subtitles: [DownloadedSubtitle] = []
    var posterFile: String?
    var backdropFile: String?
    var createdAt: Date
    /** Downloaded by itself, to keep a show's next episodes ready (Settings → Downloads); nil for older records. */
    var automatic: Bool?
    /** Names the background task downloading it now, so a stale task's news is told apart. */
    var taskToken: String?
    /** Whether that task may use mobile data (Settings → Downloads, when it was started). */
    var cellularAllowed: Bool?
    /** The audio language asked for ("" or nil: the usual one, Settings → Playback). */
    var audioLanguage: String?
    /**
     * The one audio track in a copy made by the server (HLS); the server
     * can't put more than one in. Nil for the original file, which has them
     * all, and for downloads made before this was kept.
     */
    var audioIndex: Int?

    /** Watched (or marked) here, ahead of what the server last said in [item]. */
    var localPositionTicks: Int64?
    var localPlayed: Bool?
    /** When, and whether by hand (Mark as Watched / Unwatched). */
    var localWatchedAt: Date?
    var localMarked: Bool?
    /** The server hasn't been told yet. */
    var pendingSync = false

    /**
     * The copy this one is to replace (Download Again), kept until the new
     * one is here: it comes back if the new one fails or is cancelled. One
     * at most; an array because a struct can't hold itself.
     */
    var replaces: [DownloadRecord]?

    init(id: String, profileId: String, item: Item, mediaSourceId: String?, kind: DownloadKind, quality: DownloadQuality) {
        self.id = id
        self.profileId = profileId
        self.item = item
        self.mediaSourceId = mediaSourceId
        self.kind = kind
        self.quality = quality
        state = .queued
        createdAt = Date()
    }

    var isDone: Bool { state == .done }

    /** The copy that was there before, with what was watched since; nil when there was none. */
    var before: DownloadRecord? {
        guard var old = replaces?.first else { return nil }
        old.item.userData = item.userData
        old.localPositionTicks = localPositionTicks
        old.localPlayed = localPlayed
        old.localWatchedAt = localWatchedAt
        old.localMarked = localMarked
        old.pendingSync = pendingSync
        return old
    }

    /** Every file of this download in the downloads folder, besides the video. */
    var extraFiles: [String] {
        [posterFile, backdropFile].compactMap { $0 } + subtitles.map(\.file)
    }

    /** Watched to the end, or marked so: here, else as the server last said. */
    var isWatched: Bool { localPlayed ?? item.isPlayed }

    /** What the server still has to be told, if anything. */
    var watchedNote: WatchedNote? {
        guard pendingSync else { return nil }
        return WatchedNote(
            id: id, profileId: profileId, positionTicks: localPositionTicks ?? 0,
            played: localPlayed ?? false, marked: localMarked ?? false, at: localWatchedAt
        )
    }

    /** Watched here just now, or marked by hand; the server is told at the next chance. */
    mutating func watched(ticks: Int64, played: Bool, marked: Bool = false, at: Date = Date()) {
        localPositionTicks = played ? 0 : ticks
        localPlayed = played
        localWatchedAt = at
        localMarked = marked ? true : nil
        pendingSync = true
    }

    /** Back to nothing downloaded yet, for a new run; news from the old one isn't taken any more. */
    mutating func startOver() {
        taskToken = nil
        progress = 0
        bytes = 0
        file = nil
    }

    /** The server and the phone agree: [data] is how it stands. */
    mutating func settled(_ data: UserData) {
        item.userData = data
        localPositionTicks = nil
        localPlayed = nil
        localWatchedAt = nil
        localMarked = nil
        pendingSync = false
    }

    /** Where to start: what was watched here, else what the server last said. */
    var resumeTicks: Int64 {
        if localPlayed == true { return 0 }
        return localPositionTicks ?? item.userData?.playbackPositionTicks ?? 0
    }
}
