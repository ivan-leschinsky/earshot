import Foundation

/// The time span a question is about. See CONTEXT.md: "Time window".
public enum TimeWindow: Hashable, Sendable, Identifiable {
    case lastMinutes(Int)
    case today
    case workday
    case yesterday

    public static let presets: [TimeWindow] = [
        .lastMinutes(30), .lastMinutes(60), .lastMinutes(180), .today, .workday, .yesterday,
    ]

    public var id: Self { self }

    public var title: String {
        switch self {
        case .lastMinutes(let m) where m % 60 == 0: m == 60 ? localized("Last hour") : localized("Last \(m / 60) hours")
        case .lastMinutes(let m): localized("Last \(m) minutes")
        case .today: localized("Today")
        case .workday: localized("Workday")
        case .yesterday: localized("Yesterday")
        }
    }

    public func interval(
        now: Date = Date(), calendar: Calendar = .current, workdayHours: ClosedRange<Int> = 9...19
    ) -> DateInterval {
        let midnight = calendar.startOfDay(for: now)
        switch self {
        case .lastMinutes(let m):
            return DateInterval(start: now.addingTimeInterval(-Double(m) * 60), end: now)
        case .today:
            return DateInterval(start: midnight, end: now)
        case .workday:
            let start = calendar.date(byAdding: .hour, value: workdayHours.lowerBound, to: midnight)!
            let end = calendar.date(byAdding: .hour, value: workdayHours.upperBound, to: midnight)!
            return DateInterval(start: start, end: max(start, min(now, end)))
        case .yesterday:
            let start = calendar.date(byAdding: .day, value: -1, to: midnight)!
            return DateInterval(start: start, end: midnight)
        }
    }
}
