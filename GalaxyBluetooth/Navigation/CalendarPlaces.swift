import SwiftUI
import EventKit
import MapKit
import UserNotifications
import BackgroundTasks

@MainActor
final class CalendarPlaces: ObservableObject {
    static let shared = CalendarPlaces()
    nonisolated static let enabledKey = "navigation.calendar.enabled"
    nonisolated static let alertsKey = "navigation.calendar.leaveAlerts"
    nonisolated static let promptHiddenKey = "navigation.calendar.promptHidden"
    nonisolated static let alertType = "calendar-leave"
    nonisolated static let refreshTask = "link.galaxy.bluetooth.natehuby76.calendar-refresh"
    private static let alertTimesKey = "navigation.calendar.alertTimes"

    @Published private(set) var today: [CalendarEvent] = []
    @Published private(set) var leaveBy: [String: Date] = [:]
    @Published private(set) var message = ""
    @Published var opened: NavigationPlace?

    private let store = EKEventStore()
    private let defaults = UserDefaults.standard
    private var places: [String: MKMapItem] = [:]
    private var refreshing: Task<Void, Never>?
    private var storeObserver: NSObjectProtocol?

    private init() {
        storeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    private var isPreview: Bool {
        #if DEBUG || targetEnvironment(simulator)
        return ProcessInfo.processInfo.arguments.contains("--preview-calendar")
        #else
        return false
        #endif
    }
    private var allowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    private var enabled: Bool { defaults.bool(forKey: Self.enabledKey) && allowed && AppModel.shared.navigationEnabled }
    private var alertsEnabled: Bool { enabled && defaults.object(forKey: Self.alertsKey) as? Bool != false }

    func enable() async {
        message = ""
        let granted = allowed ? true : (try? await store.requestFullAccessToEvents()) ?? false
        defaults.set(granted, forKey: Self.enabledKey)
        guard granted else {
            message = "Allow full calendar access for StarPilot in iPhone Settings."
            return
        }
        if defaults.object(forKey: Self.alertsKey) as? Bool != false { await allowAlerts() }
        refresh()
    }

    func allowAlerts() async {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        message = granted ? "" : "Allow notifications for StarPilot in iPhone Settings to get time to leave alerts."
    }

    func refresh() {
        refreshing?.cancel()
        refreshing = Task { await update() }
    }

    func update() async {
        let now = Date()
        if isPreview {
            let start = now.addingTimeInterval(3600)
            today = [CalendarEvent(id: "preview", title: "Volleyball", location: "Test School, 1 Front Street", start: start, latitude: 43.65, longitude: -79.38)]
            leaveBy = ["preview": start.addingTimeInterval(-1500)]
            return
        }
        guard enabled else {
            today = []; leaveBy = [:]
            await removeAlerts(keeping: [])
            return
        }
        let events = CalendarEvent.upcoming(read(from: now, to: CalendarEvent.endOfDay(now, daysAhead: 1)),
                                            now: now, until: CalendarEvent.endOfDay(now, daysAhead: 1))
        let tonight = CalendarEvent.endOfDay(now)
        today = events.filter { $0.start < tonight }
        leaveBy = leaveBy.filter { id, _ in today.contains { $0.id == id } }
        places = places.filter { id, _ in events.contains { $0.id == id } }

        let navigating = AppModel.shared.navigationServices.navigation.navigating
        var kept = Set<String>()
        for event in events.prefix(6) {
            guard let origin = origin(for: event, today: event.start < tonight, now: now) else { continue }
            guard let item = await place(for: event) else { kept.insert(event.id); continue }
            guard !Task.isCancelled else { return }
            guard let drive = await driveTime(from: origin, to: item, arriving: event.start) else { kept.insert(event.id); continue }
            guard !Task.isCancelled else { return }
            if event.start < tonight { leaveBy[event.id] = event.leaveBy(drive: drive) }
            guard alertsEnabled, !navigating else { continue }
            if await schedule(event, item: item, drive: drive) { kept.insert(event.id) }
        }
        guard !Task.isCancelled else { return }
        await removeAlerts(keeping: alertsEnabled && !navigating ? kept : [])
    }

    func resolve(_ event: CalendarEvent) async -> NavigationPlace? {
        guard let item = await place(for: event) else { return nil }
        return NavigationPlace(item: item, subtitle: event.location)
    }

    private func read(from start: Date, to end: Date) -> [CalendarEvent] {
        store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil)).compactMap { event in
            guard event.status != .canceled,
                  event.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined else { return nil }
            let point = event.structuredLocation?.geoLocation?.coordinate
            let text = (event.location ?? event.structuredLocation?.title ?? "")
                .components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
            return CalendarEvent(id: "\(event.eventIdentifier ?? event.calendarItemIdentifier)|\(Int(event.startDate.timeIntervalSince1970))",
                                 title: event.title?.isEmpty == false ? event.title : "Event", location: text,
                                 start: event.startDate, allDay: event.isAllDay, latitude: point?.latitude, longitude: point?.longitude)
        }
    }

    private func place(for event: CalendarEvent) async -> MKMapItem? {
        if let known = places[event.id] { return known }
        let item: MKMapItem
        if let latitude = event.latitude, let longitude = event.longitude,
           CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: latitude, longitude: longitude)) {
            item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude)))
            item.name = event.location.components(separatedBy: ",").first ?? event.title
        } else {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = event.location
            if let near = AppModel.shared.navigationServices.navigation.location ?? CLLocationManager().location {
                request.region = MKCoordinateRegion(center: near.coordinate, latitudinalMeters: 60_000, longitudinalMeters: 60_000)
            }
            guard let found = try? await MKLocalSearch(request: request).start().mapItems.first else { return nil }
            item = found
        }
        places[event.id] = item
        return item
    }

    private func origin(for event: CalendarEvent, today: Bool, now: Date) -> CLLocation? {
        let services = AppModel.shared.navigationServices
        let home = services.saved.library.place(.home).map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
        let last = services.navigation.location ?? CLLocationManager().location
        if today, let last, now.timeIntervalSince(last.timestamp) < 3600 { return last }
        return home ?? last
    }

    private func driveTime(from origin: CLLocation, to item: MKMapItem, arriving start: Date) async -> TimeInterval? {
        var drive: TimeInterval = 30 * 60
        for _ in 0..<2 {
            let request = MKDirections.Request()
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin.coordinate))
            request.destination = item
            request.transportType = .automobile
            request.departureDate = max(Date(), start.addingTimeInterval(-drive - CalendarEvent.arrivalMargin))
            guard let reply = try? await MKDirections(request: request).calculateETA() else { return nil }
            drive = reply.expectedTravelTime
        }
        return drive
    }

    private var alertTimes: [String: Date] {
        get { defaults.dictionary(forKey: Self.alertTimesKey) as? [String: Date] ?? [:] }
        set { defaults.set(newValue, forKey: Self.alertTimesKey) }
    }

    private func schedule(_ event: CalendarEvent, item: MKMapItem, drive: TimeInterval) async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard [.authorized, .provisional, .ephemeral].contains(await center.notificationSettings().authorizationStatus) else { return false }
        let now = Date()
        let delay: TimeInterval
        switch event.alert(drive: drive, now: now, previous: alertTimes[event.id]) {
        case .none: return false
        case .at(let date): delay = max(1, date.timeIntervalSince(now))
        case .now: delay = 1
        }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Time to leave for \(event.title)")
        content.body = String(localized: "About \(NavigationDuration.text(drive)) to \(item.name ?? event.location). Starts at \(event.start.formatted(date: .omitted, time: .shortened)).")
        content.sound = .default
        content.interruptionLevel = .active
        content.userInfo = ["type": Self.alertType, "name": item.name ?? event.title, "address": event.location,
                            "latitude": item.placemark.coordinate.latitude, "longitude": item.placemark.coordinate.longitude]
        let request = UNNotificationRequest(identifier: Self.alertType + "|" + event.id, content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false))
        do { try await center.add(request) } catch { return false }
        alertTimes[event.id] = now.addingTimeInterval(delay)
        return true
    }

    private func removeAlerts(keeping ids: Set<String>) async {
        let center = UNUserNotificationCenter.current()
        let stale = await center.pendingNotificationRequests().map(\.identifier)
            .filter { $0.hasPrefix(Self.alertType + "|") && !ids.contains(String($0.dropFirst(Self.alertType.count + 1))) }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        let now = Date()
        alertTimes = alertTimes.filter { id, date in ids.contains(id) || (date <= now && now.timeIntervalSince(date) < 2 * 86_400) }
    }

    func open(name: String, address: String, latitude: Double, longitude: Double) {
        let point = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard CLLocationCoordinate2DIsValid(point) else { return }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: point))
        item.name = name
        opened = NavigationPlace(item: item, subtitle: address)
        AppModel.shared.tab = .navigation
    }

    nonisolated static func registerBackgroundRefresh() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshTask, using: .main) { task in
            Task { @MainActor in
                shared.requestBackgroundRefresh()
                let work = Task { await shared.update() }
                task.expirationHandler = { work.cancel() }
                await work.value
                task.setTaskCompleted(success: !work.isCancelled)
            }
        }
    }

    func requestBackgroundRefresh() {
        guard alertsEnabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTask)
        request.earliestBeginDate = Date().addingTimeInterval(30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

struct CalendarSettings: View {
    @ObservedObject private var calendar = CalendarPlaces.shared
    @AppStorage(CalendarPlaces.enabledKey) private var enabled = false
    @AppStorage(CalendarPlaces.alertsKey) private var alerts = true

    var body: some View {
        Section {
            Toggle("Calendar suggestions", isOn: Binding(get: { enabled }, set: { on in
                if on { Task { await calendar.enable() } } else { enabled = false; calendar.refresh() }
            })).accessibilityIdentifier("calendar-suggestions")
            if enabled {
                Toggle("Time to leave alerts", isOn: Binding(get: { alerts }, set: { on in
                    alerts = on
                    Task { if on { await calendar.allowAlerts() }; calendar.refresh() }
                })).accessibilityIdentifier("calendar-leave-alerts")
            }
            if !calendar.message.isEmpty {
                Text(LocalizedStringKey(calendar.message)).font(.footnote)
                Button("Open iPhone Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
        } header: { Text("Calendar") } footer: {
            Text("Shows today’s events that have a location and haven’t started. Your calendar stays on this iPhone. Event locations are looked up with Apple Maps.")
        }
    }
}
