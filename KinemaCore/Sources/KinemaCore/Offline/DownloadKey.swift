import Foundation

/**
 * One download: an item, for one account. Two accounts on the same server
 * can both have the same film, each with its own file and its own place.
 */
struct DownloadKey: Hashable, Codable {
    /** The account (server + user) it belongs to. */
    var profileId: String
    /** The item's id on the server. */
    var id: String
}

extension DownloadRecord {
    var key: DownloadKey { DownloadKey(profileId: profileId, id: id) }
}

/**
 * What a background task is called, so its news still finds the right
 * download after Kinema was closed: the item, the run it belongs to and the
 * account, a line each. Older versions left out the account, or the run too.
 */
struct DownloadTaskName: Hashable {
    var id: String
    var token: String?
    var profileId: String?

    init(_ key: DownloadKey, token: String) {
        id = key.id
        self.token = token
        profileId = key.profileId
    }

    init?(_ text: String?) {
        guard let text, !text.isEmpty else { return nil }
        let parts = text.split(separator: "\n", maxSplits: 2).map(String.init)
        guard let first = parts.first else { return nil }
        id = first
        token = parts.count > 1 ? parts[1] : nil
        profileId = parts.count > 2 ? parts[2] : nil
    }

    var text: String { [id, token, profileId].compactMap { $0 }.joined(separator: "\n") }

    /**
     * Whether news from this task is about [record] as it is now, not about
     * a run that was given up: one deleted, started again or replaced.
     */
    func belongs(to record: DownloadRecord) -> Bool {
        record.id == id && record.taskToken == token && (profileId == nil || profileId == record.profileId)
    }
}

/** The names of a download's files. */
enum DownloadFiles {
    /**
     * What every file of one run starts with. The run is part of it, so a
     * download started again, or the same film for another account, never
     * writes over (or deletes) what is there.
     */
    static func stem(_ id: String, token: String) -> String {
        let run = token.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(12).lowercased()
        return "\(safe(id))-\(run)"
    }

    /** The server names the item: only what belongs in a file name is taken. */
    static func safe(_ id: String) -> String {
        let kept = id.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }.prefix(64)
        return kept.isEmpty ? "item" : String(kept)
    }

    /** The ending for a file the server calls [name]: one iOS plays, whatever it says. */
    static func ending(of name: String?) -> String {
        let ending = name?.split(separator: ".").last.map { $0.lowercased() } ?? ""
        return ["mp4", "m4v", "mov"].contains(ending) ? ending : "mp4"
    }

    /** What an MP4 or QuickTime file starts with: a size, then the name of its first part. */
    private static let firstParts: Set<String> = ["ftyp", "moov", "mdat", "wide", "free", "skip", "pnot", "styp", "sidx", "uuid", "junk", "udta", "meta"]

    /**
     * Whether a file that starts with [head] is a film at all. A sign-in
     * page of a proxy in front of the server answers like a file would, and
     * was kept as the film.
     */
    static func looksLikeVideo(_ head: Data) -> Bool {
        guard head.count >= 8 else { return false }
        let name = head.dropFirst(4).prefix(4)
        return firstParts.contains(String(decoding: name, as: UTF8.self))
    }

    /**
     * Whether [bytes] is all of the file: as long as the answer [announced],
     * and where it didn't say, about as long as the library has it (which
     * can be off, for a file changed since the last scan).
     */
    static func isWhole(bytes: Int64, announced: Int64, library: Int64?) -> Bool {
        guard bytes > 0 else { return false }
        if announced > 0 { return bytes >= announced }
        guard let library, library > 0 else { return true }
        return Double(bytes) >= Double(library) * 0.9
    }
}

/** Reading the list of downloads back, however it was left. */
enum DownloadIndex {
    /** A record that can't be read is left out instead of taking the others with it. */
    private struct Lenient: Decodable {
        let record: DownloadRecord?

        init(from decoder: Decoder) throws {
            record = try? DownloadRecord(from: decoder)
        }
    }

    /** The records in [data], and whether every one could be read; nil when it isn't a list at all. */
    static func read(_ data: Data) -> (records: [DownloadRecord], whole: Bool)? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let all = try? decoder.decode([Lenient].self, from: data) else { return nil }
        let records = all.compactMap(\.record)
        return (records, records.count == all.count)
    }

    static func write(_ records: [DownloadRecord]) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(records)
    }
}
