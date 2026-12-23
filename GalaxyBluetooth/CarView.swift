import SwiftUI
import MapKit

/// The app's first page: the connection, the car, what is next, the house and the last drive.
struct CarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var bluetooth: BluetoothTransport
    @ObservedObject private var lan: LANTransport
    @ObservedObject private var tunnel: TunnelTransport
    @ObservedObject private var navigation: NavigationModel
    @ObservedObject private var saved: SavedPlacesStore
    @ObservedObject private var car = CarStore.shared
    @ObservedObject private var house = HomeLinkStore.shared
    @ObservedObject private var calendar = CalendarPlaces.shared
    @State private var openingEvent: String?
    let select: (CompanionTab) -> Void

    init(model: AppModel, select: @escaping (CompanionTab) -> Void) {
        self.model = model
        self.select = select
        bluetooth = model.bluetooth; lan = model.lan; tunnel = model.tunnel
        navigation = model.navigationServices.navigation; saved = model.navigationServices.saved
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { clock in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header(at: clock.date)
                    connectionRow
                    if let offer = house.offer { HomeOfferCard(store: house, offer: offer).modifier(GalaxyCard(featured: true)) }
                    if let place { map(place) }
                    if model.navigationEnabled { nextCard(at: clock.date) }
                    if house.linked { HouseSection() }
                    if let drive { DriveCard(drive: drive, metric: metric) }
                    GalaxyLabel("Galaxy", large: true).padding(.top, 14)
                    shortcuts
                }
                .frame(maxWidth: 640).padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 32).frame(maxWidth: .infinity)
            }
        }
        .background { GalaxyBackdrop() }
        .refreshable {
            await car.refresh()
            await house.refresh()
        }
        .task {
            calendar.refresh()
            await car.refresh()
        }
        .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in model.autoOpenGalaxyPending = false })
        .accessibilityIdentifier("car-page")
    }

    // MARK: Connection

    private var connecting: Bool { model.pairingInProgress || bluetooth.connecting || bluetooth.isScanning }

    private var dot: Color { model.transport.connected ? GalaxyStyle.success : connecting ? GalaxyStyle.warning : GalaxyStyle.offline }

    private var connectionRow: some View {
        HStack(spacing: 10) {
            Button { select(.connections) } label: {
                HStack(spacing: 10) {
                    Circle().fill(dot).frame(width: 8, height: 8).shadow(color: model.transport.connected ? dot : .clear, radius: 4)
                    connectionText.font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if model.transport.connected || !model.hasSavedComma {
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("Opens the App tab").accessibilityIdentifier("car-connection")
            if !model.transport.connected && model.hasSavedComma {
                if connecting { ProgressView().controlSize(.small).tint(GalaxyStyle.primary) }
                else { Button("Connect") { model.connect() }.font(.subheadline.weight(.semibold)).buttonStyle(GalaxyButton(tonal: true)) }
            }
        }.padding(.vertical, -10).modifier(GalaxyCard())
    }

    private var connectionText: Text {
        switch model.transport.selectedRoute {
        case .lan: Text("Connected over Local Wi-Fi")
        case .bluetooth: Text("Connected over Bluetooth")
        case .tunnel: Text("Connected through your tunnel")
        case nil:
            if !model.hasSavedComma { Text("Set up your comma") }
            else if connecting { Text("Looking for your comma…") }
            else if model.wantsConnection { Text("Comma asleep or away") }
            else { Text("Disconnected") }
        }
    }

    // MARK: Car

    private struct Place { let coordinate: CLLocationCoordinate2D, at: Double? }

    /// Home Assistant can still hear the car when this iPhone can't, so the newer of the two wins.
    private var seenByHouse: HomeSnapshot.Car? {
        guard house.linked, let other = house.home?.car, let seen = other.lastSeen, seen > (car.status?.seen ?? 0) else { return nil }
        return other
    }
    private var seen: Double? { seenByHouse?.lastSeen ?? car.status?.seen }
    private var state: String? { seenByHouse?.state ?? car.status?.state }
    private var place: Place? {
        let options = [(car.status?.latitude, car.status?.longitude, car.status?.locatedAt),
                       (house.home?.car.latitude, house.home?.car.longitude, house.home?.car.locatedAt)]
        return options.compactMap { latitude, longitude, at in
            guard let latitude, let longitude else { return nil }
            return Place(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), at: at)
        }.max { ($0.at ?? 0) < ($1.at ?? 0) }
    }
    private var atHome: Bool {
        if let known = house.home?.car.atHome, !house.stale { return known }
        guard let place, let home = saved.library.place(.home) else { return false }
        return CLLocation(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude)
            .distance(from: CLLocation(latitude: home.latitude, longitude: home.longitude)) < 150
    }

    private func header(at now: Date) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                title(at: now).font(.largeTitle.weight(.bold)).foregroundStyle(GalaxyStyle.text).accessibilityAddTraits(.isHeader)
                if let seen {
                    HStack(spacing: 5) {
                        if fresh(seen, now) { Text("Live") } else { Text("Updated \(Date(timeIntervalSince1970: seen), format: .relative(presentation: .named))") }
                        if let voltage = car.status?.voltage, voltage > 0 { Text(verbatim: "·"); Text("Battery \(voltage.formatted(.number.precision(.fractionLength(1)))) V") }
                    }.font(.subheadline).foregroundStyle(GalaxyStyle.muted)
                } else {
                    Text("Your car shows here after its first connection.").font(.subheadline).foregroundStyle(GalaxyStyle.muted)
                }
                if let alert = alerts.first, let text = Self.alert(alert) {
                    Label(text, systemImage: "exclamationmark.triangle").font(.subheadline.weight(.medium)).foregroundStyle(GalaxyStyle.warning)
                }
            }
            Spacer(minLength: 0)
            Image("StarPilotMark").resizable().scaledToFit().frame(width: 46, height: 46).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: GalaxyStyle.primary.opacity(0.45), radius: 8).accessibilityHidden(true)
        }.padding(.top, 6).padding(.bottom, 6)
    }

    private func fresh(_ seen: Double, _ now: Date) -> Bool { now.timeIntervalSince1970 - seen < 90 }

    private func title(at now: Date) -> Text {
        guard let seen else { return Text("Your car") }
        guard state == "driving" else { return atHome ? Text("Parked at home") : Text("Parked") }
        guard fresh(seen, now) else { return Text("Last seen driving") }
        if let other = house.home?.car, !house.stale, other.approaching == true, let eta = other.etaSeconds { return Text("Home in \(max(1, Int((eta / 60).rounded()))) min") }
        if let eta = car.status?.etaSeconds { return Text("Arriving in \(NavigationDuration.text(eta))") }
        return Text("Driving")
    }

    private var alerts: [String] {
        var names = house.stale ? [] : house.home?.health?.alerts ?? []
        if let own = car.status?.alert, !names.contains(own) { names.append(own) }
        return names
    }

    private static func alert(_ name: String) -> LocalizedStringKey? {
        switch name {
        case "hot": "The comma is overheating"
        case "battery": "The car battery is low"
        case "storage": "The comma is almost full"
        default: nil
        }
    }

    private func map(_ place: Place) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Map(position: .constant(.region(MKCoordinateRegion(center: place.coordinate, latitudinalMeters: 500, longitudinalMeters: 500))), interactionModes: []) {
                Marker("Your car", systemImage: "car.fill", coordinate: place.coordinate).tint(GalaxyStyle.primary)
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .frame(height: 160).accessibilityHidden(true)
            if state != "driving" {
                Rectangle().fill(GalaxyStyle.divider).frame(height: 1)
                Button { walk(to: place.coordinate) } label: {
                    HStack(spacing: 6) { Text("Directions to the car"); Image(systemName: "arrow.right").font(.footnote).accessibilityHidden(true) }
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(GalaxyStyle.primary).padding(.horizontal, 18)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)).modifier(GalaxyCard(padding: 0))
    }

    private func walk(to place: CLLocationCoordinate2D) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: place))
        item.name = String(localized: "Your car")
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }

    // MARK: Next

    @ViewBuilder private func nextCard(at now: Date) -> some View {
        if navigation.navigating, let destination = navigation.destination {
            next(title: destination.name, detail: Text("\(NavigationDuration.text(navigation.remainingTime)) left"), button: "Open") { select(.navigation) }
        } else if let event = calendar.today.first(where: { $0.start > now }) {
            next(title: event.title, detail: eventDetail(event), button: "Go", busy: openingEvent == event.id) {
                openingEvent = event.id
                Task {
                    defer { openingEvent = nil }
                    if let found = await calendar.resolve(event) {
                        calendar.open(name: found.name, address: event.location, latitude: found.coordinate.latitude, longitude: found.coordinate.longitude)
                    } else { select(.navigation) }
                }
            }
        }
    }

    private func eventDetail(_ event: CalendarEvent) -> Text {
        let start = event.start.formatted(date: .omitted, time: .shortened)
        guard let leave = calendar.leaveBy[event.id] else { return Text(verbatim: start) }
        return Text("\(start). Leave by \(leave.formatted(date: .omitted, time: .shortened))")
    }

    private func next(title: String, detail: Text, button: LocalizedStringKey, busy: Bool = false, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                GalaxyLabel("Next up").padding(.bottom, 4)
                Text(verbatim: title).font(.title3.weight(.bold)).lineLimit(2)
                detail.font(.subheadline).foregroundStyle(GalaxyStyle.muted)
            }
            Spacer(minLength: 0)
            Button(action: action) { if busy { ProgressView().tint(GalaxyStyle.onPrimary) } else { Text(button) } }
                .buttonStyle(GalaxyButton()).disabled(busy).accessibilityIdentifier("car-next")
        }.modifier(GalaxyCard())
    }

    // MARK: Drive and shortcuts

    private var metric: Bool { house.home?.metric ?? car.status?.metric ?? (Locale.current.measurementSystem != .us) }
    private var drive: HomeSnapshot.Drive? {
        let own = car.status?.drive.map {
            HomeSnapshot.Drive(end: $0.end, distanceKm: $0.distanceKm, minutes: $0.minutes, assistedPercent: $0.assistedPercent, takeovers: $0.takeovers,
                               energy: nil, energyUnit: nil, cost: nil)
        }
        guard let other = house.home?.drive else { return own }
        guard let own else { return other }
        return own.end > other.end + 60 ? own : other
    }

    private var shortcuts: some View {
        HStack(spacing: 8) {
            shortcut(model.galaxyPage.newMenu ? "Controls" : "Toggles", "switch.2", "/settings")
            shortcut("Routes", "film.stack", "/recordings")
            shortcut("Cameras", "camera", "/cameras/live")
            shortcut("Tools", "wrench.and.screwdriver", "/tools")
        }.disabled(!model.opened).opacity(model.opened ? 1 : 0.45)
    }

    private func shortcut(_ name: LocalizedStringKey, _ icon: String, _ path: String) -> some View {
        Button {
            select(.galaxy)
            model.galaxyPage.show(path)
        } label: {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title2).foregroundStyle(GalaxyStyle.primary).frame(height: 28)
                Text(name).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
            }.frame(maxWidth: .infinity, minHeight: 76).contentShape(Rectangle())
        }.buttonStyle(.plain).modifier(GalaxyCard(padding: 6))
    }
}

struct DriveCard: View {
    let drive: HomeSnapshot.Drive
    let metric: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GalaxyLabel("Last drive")
            Text(Date(timeIntervalSince1970: drive.end), format: .dateTime.month(.abbreviated).day().hour().minute()).font(.subheadline).foregroundStyle(GalaxyStyle.muted)
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 14) {
                GalaxyStat(value: metric ? "\(drive.distanceKm.formatted(.number.precision(.fractionLength(1)))) km"
                           : "\((drive.distanceKm / 1.609344).formatted(.number.precision(.fractionLength(1)))) mi", label: "distance")
                GalaxyStat(value: "\(drive.minutes) min", label: "duration")
                GalaxyStat(value: "\(drive.assistedPercent)%", label: "engaged")
                if let takeovers = drive.takeovers { GalaxyStat(value: "\(takeovers)", label: "takeovers") }
                if let energy = drive.energy, let unit = drive.energyUnit {
                    GalaxyStat(value: "\(energy.formatted(.number.precision(.fractionLength(1)))) \(unit)", label: unit == "kWh" ? "energy, estimated" : "fuel, estimated")
                }
            }
        }.modifier(GalaxyCard(featured: true))
    }
}
