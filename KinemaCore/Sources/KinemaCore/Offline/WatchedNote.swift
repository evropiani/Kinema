import Foundation

/**
 * Something watched, or marked as watched, that the server hasn't been told
 * yet: kept with a download, or on its own for one deleted since (and for a
 * stream that ended without a connection), until the server can be reached.
 */
struct WatchedNote: Codable, Hashable {
    /** The item's id on the server. */
    var id: String
    /** The account (server + user) it was watched with. */
    var profileId: String
    var positionTicks: Int64
    var played: Bool
    /** Set by hand (Mark as Watched / Unwatched) rather than by watching. */
    var marked = false
    /** When; nil from versions that didn't keep it. */
    var at: Date?

    /** Clocks of phones and servers differ a little. */
    private static let clockSlack: TimeInterval = 300

    /**
     * Whether stopping at [ticks] counts as watched, by the server's own
     * rules: over 90% does, and under 5% is only a look, which changes
     * nothing (nil).
     */
    static func isWatched(ticks: Int64, duration: Double) -> Bool? {
        guard duration > 0 else { return nil }
        let fraction = Ticks.seconds(ticks) / duration
        if fraction > 0.9 { return true }
        return fraction > 0.05 ? false : nil
    }

    /** Whether it was watched on another device after this, so this is old news. */
    func isOutdated(by server: UserData) -> Bool {
        guard let at, let latest = server.lastPlayedDate.flatMap(JellyfinDate.parse) else { return false }
        return latest.timeIntervalSince(at) > Self.clockSlack
    }

    /** What the server says about the item once it knows this, from what it said [before]. */
    func applied(to before: UserData?) -> UserData {
        var data = before ?? UserData()
        data.played = played
        data.playbackPositionTicks = played ? 0 : positionTicks
        data.playedPercentage = nil
        if let at, played || !marked { data.lastPlayedDate = Self.text(at) }
        return data
    }

    /** What to send the server. */
    var update: UserDataUpdate {
        UserDataUpdate(
            playbackPositionTicks: played ? 0 : positionTicks,
            played: played,
            isFavorite: nil,
            lastPlayedDate: Self.text(at ?? Date())
        )
    }

    private static func text(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
}
