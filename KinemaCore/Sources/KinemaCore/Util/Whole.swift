import Foundation

/**
 * Whole numbers from decimals. Swift stops the app when a decimal doesn't
 * fit, and servers (or a file with a broken length) can send any number.
 */
enum Whole {
    /** [value] without its decimals; the nearest number that fits when it's absurd, 0 when it's none at all. */
    static func int64(_ value: Double) -> Int64 {
        guard !value.isNaN else { return 0 }
        return Int64(exactly: value.rounded(.towardZero)) ?? (value > 0 ? .max : .min)
    }

    static func int(_ value: Double) -> Int { Int(clamping: int64(value)) }

    /** [seconds] for a task to sleep, a day at most. */
    static func nanoseconds(_ seconds: Double) -> UInt64 {
        guard seconds > 0 else { return 0 }
        return UInt64(min(seconds, 86_400) * 1_000_000_000)
    }
}
