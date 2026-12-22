import Foundation

/**
 * Whether a server's address keeps a password to itself: over HTTPS, or
 * inside the home network (or a private one like Tailscale, which encrypts
 * by itself). Anything else can be read on its way.
 */
enum LocalAddress {
    static func isSafe(_ url: URL) -> Bool {
        if url.scheme?.lowercased() == "https" { return true }
        return url.host.map(isLocal) ?? false
    }

    static func isLocal(_ host: String) -> Bool {
        var name = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if name.hasSuffix(".") { name.removeLast() }
        // An IPv6 zone ("fe80::1%en0") says which interface, not where.
        if let zone = name.firstIndex(of: "%") { name = String(name[..<zone]) }
        if name.contains(":") {
            if name == "::1" { return true }
            if let v4 = name.range(of: "::ffff:"), v4.lowerBound == name.startIndex { return isLocal(String(name[v4.upperBound...])) }
            guard let first = name.split(separator: ":", omittingEmptySubsequences: false).first, let word = UInt16(first, radix: 16) else { return false }
            // Unique local (fc00::/7) and link-local (fe80::/10) addresses.
            return word & 0xfe00 == 0xfc00 || word & 0xffc0 == 0xfe80
        }
        let parts = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let numbers = parts.compactMap { UInt8($0) }
        if parts.count == 4, numbers.count == 4 {
            switch (numbers[0], numbers[1]) {
            case (10, _), (127, _), (192, 168), (169, 254): return true
            case (172, 16...31): return true
            // Carrier-grade addresses, which Tailscale uses for its devices.
            case (100, 64...127): return true
            default: return false
            }
        }
        // A name with no dot is a device at home ("nas"); a number alone isn't one.
        if parts.count == 1 { return !name.isEmpty && !name.allSatisfy(\.isNumber) && !name.hasPrefix("0x") }
        return [".local", ".lan", ".home", ".home.arpa", ".internal", ".localdomain", ".localhost", ".fritz.box", ".ts.net"].contains { name.hasSuffix($0) }
    }
}
