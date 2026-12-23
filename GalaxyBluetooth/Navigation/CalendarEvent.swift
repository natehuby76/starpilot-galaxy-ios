import Foundation

struct CalendarEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let location: String
    let start: Date
    var allDay = false
    var latitude: Double?
    var longitude: Double?

    static let arrivalMargin: TimeInterval = 5 * 60
    static let shortestAlertedDrive: TimeInterval = 3 * 60

    var hasPlace: Bool {
        let text = location.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty, text.count <= 512 else { return false }
        return !["://", "zoom.us", "meet.google.com", "teams.microsoft.com", "microsoft teams"].contains { text.contains($0) }
    }

    static func upcoming(_ events: [CalendarEvent], now: Date, until end: Date) -> [CalendarEvent] {
        var seen = Set<String>()
        return events.filter { !$0.allDay && $0.hasPlace && $0.start > now && $0.start < end }
            .sorted { $0.start == $1.start ? $0.title < $1.title : $0.start < $1.start }
            .filter { seen.insert("\($0.start.timeIntervalSince1970)|\($0.title.lowercased())|\($0.location.lowercased())").inserted }
    }

    static func endOfDay(_ now: Date, daysAhead: Int = 0, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: daysAhead + 1, to: calendar.startOfDay(for: now)) ?? now
    }

    func leaveBy(drive: TimeInterval) -> Date { start.addingTimeInterval(-drive - Self.arrivalMargin) }

    enum Alert: Equatable { case none, at(Date), now }

    func alert(drive: TimeInterval, now: Date, previous: Date?) -> Alert {
        guard drive >= Self.shortestAlertedDrive, start > now else { return .none }
        if let previous, previous <= now { return .none }
        let leave = leaveBy(drive: drive)
        return leave > now ? .at(leave) : .now
    }
}
