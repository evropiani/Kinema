import Foundation

/**
 * For CI's simulator screenshots only. With KINEMA_ONLY set in the
 * environment (titles separated by "|"), every list the server sends keeps
 * only the films and shows whose title starts with one of them, and cast
 * photos are left out, so the pictures show nothing but free films (public
 * domain or Creative Commons). Without it (always, outside CI) nothing changes.
 */
enum ScreenshotContent {
    static let titles: [String]? = {
        #if DEBUG
        guard let raw = ProcessInfo.processInfo.environment["KINEMA_ONLY"], !raw.isEmpty else { return nil }
        let titles = raw.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        return titles.isEmpty ? nil : titles
        #else
        return nil
        #endif
    }()

    /** Kinds of things that are someone's work and so must be on the list. */
    private static let works: Set<String> = [
        "Movie", "Series", "Season", "Episode", "BoxSet", "Video", "Trailer",
        "MusicVideo", "MusicAlbum", "Audio", "Playlist", "Person",
    ]

    static func allows(_ item: Item) -> Bool {
        guard let titles else { return true }
        guard let type = item.type, works.contains(type) else { return true }
        if type == "Person" { return false }
        let title = (item.seriesName ?? item.name).lowercased()
        return titles.contains { title.hasPrefix($0) }
    }

    private static func clean(_ item: Item) -> Item {
        guard item.people != nil else { return item }
        var item = item
        item.people = item.people?.map { person in
            var person = person
            person.primaryImageTag = nil
            person.imageBlurHashes = nil
            return person
        }
        return item
    }

    /** [value] as the screenshots should see it. */
    static func filter<T>(_ value: T) -> T {
        guard titles != nil else { return value }
        if var result = value as? QueryResult<Item> {
            let before = result.items.count
            result.items = result.items.filter(allows).map(clean)
            if let total = result.totalRecordCount {
                result.totalRecordCount = max(result.items.count, total - (before - result.items.count))
            }
            return result as? T ?? value
        }
        if let list = value as? [Item] {
            return list.filter(allows).map(clean) as? T ?? value
        }
        if let item = value as? Item {
            return clean(item) as? T ?? value
        }
        return value
    }
}
