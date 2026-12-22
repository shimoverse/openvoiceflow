import Foundation

/// Automatic checks and restarts are allowed from 6 PM until midnight
/// Pacific. An evening wake can catch up; a daytime wake waits until 6 PM.
/// Use the Pacific time zone so the window follows daylight-saving time.
enum UpdateSchedule {
    static let hour = 18
    static let minute = 0
    static let timeZone = TimeZone(identifier: "America/Los_Angeles")!

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func allowsAutomaticUpdate(at now: Date) -> Bool {
        calendar.component(.hour, from: now) >= hour
    }

    /// The most recent deadline at or before `now`.
    static func lastDeadline(before now: Date) -> Date {
        let today = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now)!
        if today <= now { return today }
        return calendar.date(byAdding: .day, value: -1, to: today)!
    }

    /// The first deadline strictly after `now`.
    static func nextDeadline(after now: Date) -> Date {
        let today = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now)!
        if today > now { return today }
        return calendar.date(byAdding: .day, value: 1, to: today)!
    }

    /// At most one scheduled check per evening, including on launch or wake.
    static func isCheckDue(now: Date, lastCheck: Date?) -> Bool {
        guard allowsAutomaticUpdate(at: now) else { return false }
        guard let lastCheck else { return true }
        return lastCheck < lastDeadline(before: now)
    }
}
