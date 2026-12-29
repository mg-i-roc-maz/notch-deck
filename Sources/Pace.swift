import Foundation

/// When a limit runs out at the speed of its window so far. Foundation only, so build.sh can test it.
enum Pace {
    /// How much of the window has gone, 0 to 1.
    static func elapsed(reset: Date, duration: TimeInterval, now: Date) -> Double {
        guard duration > 0 else { return 0 }
        return min(max(1 - reset.timeIntervalSince(now) / duration, 0), 1)
    }

    /// Nil when it lasts until the reset, and at the start of a window, too early to tell.
    static func end(percent: Double, reset: Date, duration: TimeInterval, now: Date) -> Date? {
        let gone = elapsed(reset: reset, duration: duration, now: now) * duration
        guard percent > 0, percent < 100, gone >= duration * 0.05, reset > now else { return nil }
        let end = now.addingTimeInterval((100 - percent) / percent * gone)
        return end < reset ? end : nil
    }
}
