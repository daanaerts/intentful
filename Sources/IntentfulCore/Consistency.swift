import Foundation

/// Computes consistency-over-perfection stats from the session log.
///
/// Buckets by the user's local `Calendar` — "this week" / "best week" follow the
/// locale's week start in the user's timezone, not a UTC epoch boundary (which
/// fell mid-week for anyone west of London). The calendar is injectable so tests
/// stay deterministic.
enum ConsistencyCalculator {
    static let week: TimeInterval = 7 * 86_400

    static func compute(log: [CompletedSession], now: Date, calendar: Calendar = .current) -> Consistency {
        let currentWeekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start
        let windowStart = now.addingTimeInterval(-week)

        var weekSums: [Date: Int] = [:]
        var daysLast7 = Set<Date>()
        var total = 0

        for session in log {
            let endedAt = session.endedAt
            if let weekStart = calendar.dateInterval(of: .weekOfYear, for: endedAt)?.start {
                weekSums[weekStart, default: 0] += session.focusedMinutes
            }
            if endedAt >= windowStart, endedAt <= now {
                daysLast7.insert(calendar.startOfDay(for: endedAt))
            }
            total += session.focusedMinutes
        }

        return Consistency(
            reclaimedThisWeekMinutes: currentWeekStart.flatMap { weekSums[$0] } ?? 0,
            focusedDaysLast7: daysLast7.count,
            bestWeekMinutes: weekSums.values.max() ?? 0,
            totalSessions: log.count,
            totalFocusedMinutes: total
        )
    }
}
