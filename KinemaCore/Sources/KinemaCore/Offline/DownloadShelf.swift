import Foundation

/** The order of the Downloads tab. */
enum DownloadSort: String, Codable, CaseIterable, Hashable {
    case newest, name, size

    var label: String {
        switch self {
        case .newest: return "Newest"
        case .name: return "Name"
        case .size: return "Size"
        }
    }
}

/** Which downloads the Downloads tab shows. */
enum DownloadFilter: String, CaseIterable, Hashable {
    case all, unwatched, watched

    var label: String {
        switch self {
        case .all: return "All"
        case .unwatched: return "Unwatched"
        case .watched: return "Watched"
        }
    }

    func allows(watched: Bool) -> Bool {
        switch self {
        case .all: return true
        case .unwatched: return !watched
        case .watched: return watched
        }
    }
}

/** One season of a show, with its downloaded episodes in order. */
struct DownloadedSeason: Identifiable, Hashable {
    /** Told apart within its show. */
    var id: String
    /** 0 for specials; nil when the server doesn't say. */
    var number: Int?
    var name: String
    var records: [DownloadRecord]
}

/** A show with downloaded episodes, season by season. */
struct DownloadedShow: Identifiable, Hashable {
    var id: String
    var name: String
    var seasons: [DownloadedSeason]

    var records: [DownloadRecord] { seasons.flatMap(\.records) }
}

/** How the Downloads tab lays out what's on the phone: films, and shows with their seasons. */
enum DownloadShelf {
    /** The show an episode belongs to. */
    static func showId(_ record: DownloadRecord) -> String {
        record.item.seriesId ?? record.item.seriesName ?? ""
    }

    /** The season within its show: by number, as a season's id can change on the server. */
    static func seasonId(_ record: DownloadRecord) -> String {
        record.item.parentIndexNumber.map(String.init) ?? record.item.seasonId ?? ""
    }

    static func films(_ records: [DownloadRecord], sort: DownloadSort) -> [DownloadRecord] {
        let films = records.filter { $0.item.kind != .episode }
        return ordered(films, sort: sort, name: { $0.item.name }, records: { [$0] })
    }

    static func shows(_ records: [DownloadRecord], sort: DownloadSort) -> [DownloadedShow] {
        let shows = Dictionary(grouping: records.filter { $0.item.kind == .episode }, by: showId).map { id, episodes in
            DownloadedShow(id: id, name: episodes.lazy.compactMap(\.item.seriesName).first ?? "Show", seasons: seasons(episodes))
        }
        return ordered(shows, sort: sort, name: \.name, records: \.records)
    }

    /** Seasons in order, then the specials, then what has no season; episodes in order. */
    private static func seasons(_ episodes: [DownloadRecord]) -> [DownloadedSeason] {
        Dictionary(grouping: episodes, by: seasonId).map { id, records in
            let number = records.first?.item.parentIndexNumber
            let fallback = number.map { $0 == 0 ? "Specials" : "Season \($0)" } ?? "Other Episodes"
            return DownloadedSeason(
                id: id,
                number: number,
                name: records.lazy.compactMap(\.item.seasonName).first { !$0.isEmpty } ?? fallback,
                records: records.sorted {
                    let (a, b) = ($0.item.indexNumber ?? Int.max, $1.item.indexNumber ?? Int.max)
                    return a != b ? a < b : $0.item.name < $1.item.name
                }
            )
        }
        .sorted { a, b in
            func place(_ season: DownloadedSeason) -> Int { season.number.map { $0 == 0 ? Int.max - 1 : $0 } ?? Int.max }
            return place(a) != place(b) ? place(a) < place(b) : a.id < b.id
        }
    }

    private static func ordered<T: Identifiable>(_ list: [T], sort: DownloadSort, name: (T) -> String, records: (T) -> [DownloadRecord]) -> [T] where T.ID == String {
        // Each one's key once, rather than on every comparison.
        let keyed = list.map { entry in
            (entry: entry, name: sortName(name(entry)), bytes: records(entry).totalBytes, added: records(entry).map(\.createdAt).max() ?? .distantPast)
        }
        return keyed.sorted { a, b in
            switch sort {
            case .newest: if a.added != b.added { return a.added > b.added }
            case .size: if a.bytes != b.bytes { return a.bytes > b.bytes }
            case .name: break
            }
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.entry.id < b.entry.id : order == .orderedAscending
        }
        .map(\.entry)
    }

    /** Without a leading article, as the server sorts names. */
    static func sortName(_ name: String) -> String {
        let lower = name.lowercased()
        for article in ["the ", "an ", "a "] where lower.hasPrefix(article) && lower.count > article.count {
            return String(lower.dropFirst(article.count))
        }
        return lower
    }
}

extension Array where Element == DownloadRecord {
    var totalBytes: Int64 { reduce(0) { $0 + $1.bytes } }
}

/** The downloads picked on a page of the Downloads tab; a show or season stands for all its episodes. */
struct DownloadSelection: Equatable {
    enum Mark { case none, some, all }

    private(set) var ids: Set<String> = []

    var isEmpty: Bool { ids.isEmpty }

    func mark(_ group: [String]) -> Mark {
        let picked = group.filter(ids.contains).count
        return picked == 0 ? .none : picked == group.count ? .all : .some
    }

    /** Pick all of [group], or let go of it when all of it is picked. */
    mutating func toggle(_ group: [String]) {
        if mark(group) == .all { ids.subtract(group) } else { ids.formUnion(group) }
    }
}
