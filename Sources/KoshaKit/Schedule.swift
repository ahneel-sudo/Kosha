import Foundation

/// When scheduled backups run. The app checks once a minute, so a backup
/// missed while the Mac slept runs soon after it wakes.
public struct Schedule: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable, Identifiable {
        case hourly, every6Hours, daily, weekly, manual

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .manual: "Only when I click Back Up Now"
            case .hourly: "Every hour"
            case .every6Hours: "Every 6 hours"
            case .daily: "Every day"
            case .weekly: "Every week"
            }
        }

        /// True when a time of day applies.
        public var hasTime: Bool { self == .daily || self == .weekly }
    }

    public var kind: Kind
    /// For `.daily` and `.weekly`: the time of day, 0...23 and 0...59.
    public var hour: Int
    public var minute: Int
    /// For `.weekly`: the day, as Calendar counts it (1 = Sunday ... 7 = Saturday).
    public var weekday: Int

    /// The suggested schedule: every day at 6:00 PM.
    public init(kind: Kind = .daily, hour: Int = 18, minute: Int = 0, weekday: Int = 6) {
        self.kind = kind
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.weekday = min(max(weekday, 1), 7)
    }

    // Plans saved before weekly schedules existed have no "weekday".
    enum CodingKeys: String, CodingKey { case kind, hour, minute, weekday }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .daily
        self.init(kind: kind,
                  hour: try c.decodeIfPresent(Int.self, forKey: .hour) ?? 18,
                  minute: try c.decodeIfPresent(Int.self, forKey: .minute) ?? 0,
                  weekday: try c.decodeIfPresent(Int.self, forKey: .weekday) ?? 6)
    }

    /// When the next scheduled backup is due, given when the last one
    /// finished, or when the schedule was set (BackupPlan.scheduleBase).
    /// nil for `.manual`. A time in the past means "due now"; with no start
    /// point at all it is due at once.
    public func nextRun(after last: Date?, calendar: Calendar = .current) -> Date? {
        switch kind {
        case .manual:
            return nil
        case .hourly:
            guard let last else { return .distantPast }
            return last.addingTimeInterval(3600)
        case .every6Hours:
            guard let last else { return .distantPast }
            return last.addingTimeInterval(6 * 3600)
        case .daily:
            guard let last else { return .distantPast }
            let parts = DateComponents(hour: hour, minute: minute, second: 0)
            return calendar.nextDate(after: last, matching: parts, matchingPolicy: .nextTime)
        case .weekly:
            guard let last else { return .distantPast }
            let parts = DateComponents(hour: hour, minute: minute, second: 0, weekday: weekday)
            return calendar.nextDate(after: last, matching: parts, matchingPolicy: .nextTime)
        }
    }

    public func isDue(lastRun: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        guard let next = nextRun(after: lastRun, calendar: calendar) else { return false }
        return next <= now
    }

    /// "Every day at 6:00 PM", "Every Friday at 6:00 PM", "Every hour".
    public func summary(calendar: Calendar = .current, locale: Locale = .current) -> String {
        let time = Self.timeText(hour: hour, minute: minute, locale: locale)
        switch kind {
        case .daily: return "Every day at \(time)"
        case .weekly:
            var cal = calendar
            cal.locale = locale
            let names = cal.weekdaySymbols
            let day = names.indices.contains(weekday - 1) ? names[weekday - 1] : "week"
            return "Every \(day) at \(time)"
        default: return kind.title
        }
    }

    static func timeText(hour: Int, minute: Int, locale: Locale) -> String {
        var parts = DateComponents()
        parts.hour = hour
        parts.minute = minute
        let date = Calendar(identifier: .gregorian).date(from: parts) ?? Date(timeIntervalSince1970: 0)
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = Calendar(identifier: .gregorian).timeZone
        f.dateStyle = .none
        f.timeStyle = .short
        return f.string(from: date)
    }
}
