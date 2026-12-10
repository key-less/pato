import Foundation

public struct SharedReminder: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var date: Date
    public var place: String
    public var repeatsYearly: Bool
    public var timeZoneID: String
    public var completedOccurrence: Date?

    public init(id: UUID = UUID(), title: String = "", date: Date = .now, place: String = "",
                repeatsYearly: Bool = false, timeZoneID: String = TimeZone.current.identifier,
                completedOccurrence: Date? = nil) {
        self.id = id
        self.title = title
        self.date = date
        self.place = place
        self.repeatsYearly = repeatsYearly
        self.timeZoneID = timeZoneID
        self.completedOccurrence = completedOccurrence
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZoneID) ?? .gmt
        return calendar
    }

    /// A yearly plan retains its original local time wherever either partner travels.
    public func occurrence(asOf now: Date = .now) -> Date? {
        guard repeatsYearly else { return completedOccurrence != nil ? nil : date }
        let plannedYear = calendar.component(.year, from: date)
        let reference = max(now, completedOccurrence ?? date)
        let elapsedYears = max(0, calendar.component(.year, from: reference) - plannedYear)
        guard let candidate = calendar.date(byAdding: .year, value: elapsedYears, to: date) else { return nil }
        if candidate < now || completedOccurrence.map({ candidate <= $0 }) == true {
            return calendar.date(byAdding: .year, value: elapsedYears + 1, to: date)
        }
        return candidate
    }

    public func alertDate(for alert: SharedReminderAlert, asOf now: Date = .now) -> Date? {
        guard let next = occurrence(asOf: now) else { return nil }
        let fire: Date?
        switch alert {
        case .off: return nil
        case .atTime: fire = next
        case .hourBefore: fire = calendar.date(byAdding: .hour, value: -1, to: next)
        case .dayBefore: fire = calendar.date(byAdding: .day, value: -1, to: next)
        case .weekBefore: fire = calendar.date(byAdding: .day, value: -7, to: next)
        }
        guard let fire, fire > now else { return nil }
        return fire
    }
}

/// Each phone stores its own choice outside the shared record.
public enum SharedReminderAlert: String, Codable, CaseIterable, Sendable {
    case off, atTime, hourBefore, dayBefore, weekBefore
}
