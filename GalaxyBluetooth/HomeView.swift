import SwiftUI
import MapKit

private struct HomePanel: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var prominent = false
    var compact = false
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        content.padding(.horizontal, compact ? 14 : 16).padding(.vertical, compact ? 6 : 16).frame(maxWidth: .infinity, alignment: .leading)
            .background(scheme == .dark ? StarPilotTheme.panel : Color(red: 0.97, green: 0.95, blue: 1), in: shape)
            .overlay(shape.strokeBorder(StarPilotTheme.accent.opacity(prominent ? 0.7 : 0.22), lineWidth: prominent ? 1.5 : 1).allowsHitTesting(false))
    }
}

private struct HomePrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.semibold)).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 50).padding(.horizontal, 12)
            .foregroundStyle(.white)
            .background(StarPilotTheme.guidance.opacity(enabled ? configuration.isPressed ? 0.8 : 1 : 0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// The offer itself. One tap answers it, so it ignores taps for a moment after sliding in under a finger.
struct HomeOfferCard: View {
    @ObservedObject var store: HomeLinkStore
    let offer: HomeSnapshot.Offer
    @State private var ready = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: offer.title).font(.headline)
                    Text(verbatim: offer.message).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button { Task { await store.perform(.dismiss, offer: offer) } } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("Not now").padding(.top, -10).padding(.trailing, -12)
            }
            if offer.isGarage {
                action("Open garage", busy: .garageOpen) { run(.garageOpen) }.accessibilityIdentifier("home-open-garage")
            } else {
                if offer.hasDoors { action("Close garage", busy: .garageClose) { run(.garageClose) } }
                if offer.hasLights { action("Turn off lights", busy: .lightsOff) { run(.lightsOff) } }
            }
        }
        .task(id: offer.id) {
            ready = false
            try? await Task.sleep(for: .milliseconds(800))
            ready = true
        }
    }

    private func run(_ action: HomeAction) { Task { await store.perform(action, offer: offer) } }

    private func action(_ title: LocalizedStringKey, busy: HomeAction, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            if store.working == busy { ProgressView().tint(.white) } else { Text(title) }
        }.buttonStyle(HomePrimaryButton()).disabled(store.working != nil).allowsHitTesting(ready)
    }
}

/// Shown over the other pages, so the offer is there whichever one is open.
struct HomeOfferBanner: View {
    @ObservedObject private var store = HomeLinkStore.shared
    let hidden: Bool
    var body: some View {
        if !hidden, let offer = store.offer {
            HomeOfferCard(store: store, offer: offer)
                .padding(16)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(StarPilotTheme.accent.opacity(0.6)).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.25), radius: 14, y: 4)
                .frame(maxWidth: 460).padding(.horizontal, 12).padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

struct HomeView: View {
    @ObservedObject private var store = HomeLinkStore.shared
    @State private var openingDoor: HomeSnapshot.Door?

    private var metric: Bool { store.home?.metric ?? true }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let home = store.home {
                    if store.stale {
                        Label {
                            Text("Last heard from your home \(store.updatedAt ?? .distantPast, format: .relative(presentation: .named)).")
                        } icon: { Image(systemName: "wifi.exclamationmark") }.font(.footnote).foregroundStyle(.secondary)
                    }
                    if let problem = store.problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange)
                    }
                    if let offer = store.offer { HomeOfferCard(store: store, offer: offer).modifier(HomePanel(prominent: true)) }
                    if let briefing = home.briefing { briefingCard(briefing) }
                    carCard(home)
                    if !home.doors.isEmpty { doorsCard(home.doors) }
                    if let drive = home.drive { driveCard(drive) }
                    if let offload = home.offload { offloadCard(offload) }
                    Button { Task { await store.perform(.arrival) } } label: {
                        Label("Get the house ready", systemImage: "house.fill").frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.bordered).tint(StarPilotTheme.readable).disabled(store.working != nil || store.stale)
                } else {
                    VStack(spacing: 14) {
                        ProgressView()
                        Text("Waiting for your home. It answers on your home Wi-Fi, or through your comma when the car is on.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity).padding(.top, 60)
                }
            }
            .frame(maxWidth: 640).padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 32).frame(maxWidth: .infinity)
        }
        .refreshable { await store.refresh() }
        .modifier(OpenDoorPrompt(door: $openingDoor))
        .accessibilityIdentifier("home-page")
    }

    static func headline(_ car: HomeSnapshot.Car) -> LocalizedStringKey {
        if car.approaching == true, let eta = car.etaSeconds { return "Home in \(max(1, Int((eta / 60).rounded()))) min" }
        if car.state == "driving" { return "Driving" }
        switch car.atHome {
        case true?: return "At home"
        case false?: return "Parked away from home"
        case nil: return "Waiting for the car"
        }
    }

    static func alert(_ name: String) -> LocalizedStringKey? {
        switch name {
        case "hot": "The comma is overheating"
        case "battery": "The car battery is low"
        case "storage": "The comma is almost full"
        default: nil
        }
    }

    private func carCard(_ home: HomeSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(Self.headline(home.car)).font(.title3.weight(.semibold))
                Spacer()
                if let seen = home.car.locatedAt {
                    Text(Date(timeIntervalSince1970: seen), format: .relative(presentation: .named)).font(.footnote).foregroundStyle(.secondary)
                }
            }
            ForEach(home.health?.alerts ?? [], id: \.self) { name in
                if let text = Self.alert(name) { Label(text, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange) }
            }
            if let latitude = home.car.latitude, let longitude = home.car.longitude {
                let place = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
                Map(initialPosition: .region(MKCoordinateRegion(center: place, latitudinalMeters: 500, longitudinalMeters: 500)), interactionModes: []) {
                    Marker(home.car.name ?? "StarPilot", systemImage: "car.fill", coordinate: place).tint(StarPilotTheme.accent)
                }
                .id("\(latitude),\(longitude)").frame(height: 150).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).accessibilityHidden(true)
                if home.car.state != "driving" { Button { walk(to: place, name: home.car.name) } label: { Label("Directions to the car", systemImage: "figure.walk").frame(minHeight: 44) }
                    .font(.subheadline.weight(.medium)).tint(StarPilotTheme.readable) }
            }
        }.modifier(HomePanel())
    }

    private func walk(to place: CLLocationCoordinate2D, name: String?) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: place))
        item.name = name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }

    private func doorsCard(_ doors: [HomeSnapshot.Door]) -> some View {
        VStack(spacing: 10) {
            ForEach(doors) { door in
                HStack(spacing: 12) {
                    Image(systemName: door.closed ? "door.garage.closed" : "door.garage.open").font(.title3)
                        .foregroundStyle(door.closed ? StarPilotTheme.readable : .orange).frame(width: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: door.name).font(.body.weight(.medium))
                        Text(Self.doorState(door)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if door.known && !door.moving {
                        Button(door.closed ? "Open" : "Close") {
                            if door.closed { openingDoor = door } else { Task { await store.perform(.garageClose, door: door.id) } }
                        }.buttonStyle(.bordered).tint(StarPilotTheme.readable).controlSize(.large).disabled(store.working != nil || store.stale)
                    } else if door.moving { ProgressView() }
                }
            }
        }.modifier(HomePanel())
    }

    static func doorState(_ door: HomeSnapshot.Door) -> LocalizedStringKey {
        switch door.state {
        case "open": "Open"
        case "closed": "Closed"
        case "opening": "Opening…"
        case "closing": "Closing…"
        default: "Not responding"
        }
    }

    private func driveCard(_ drive: HomeSnapshot.Drive) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last drive").font(.headline)
                Spacer()
                Text(Date(timeIntervalSince1970: drive.end), format: .relative(presentation: .named)).font(.footnote).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 12) {
                stat(metric ? "\(drive.distanceKm.formatted(.number.precision(.fractionLength(1)))) km"
                     : "\((drive.distanceKm / 1.609344).formatted(.number.precision(.fractionLength(1)))) mi", "Distance")
                stat("\(drive.minutes) min", "Drive time")
                stat("\(drive.assistedPercent)%", "Assisted")
                if let takeovers = drive.takeovers { stat("\(takeovers)", "Takeovers") }
                if let energy = drive.energy, let unit = drive.energyUnit {
                    stat("\(energy.formatted(.number.precision(.fractionLength(1)))) \(unit)", unit == "kWh" ? "Energy, estimated" : "Fuel, estimated")
                }
            }
        }.modifier(HomePanel())
    }

    private func stat(_ value: String, _ label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }.accessibilityElement(children: .combine)
    }

    private func briefingCard(_ briefing: HomeSnapshot.Briefing) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: briefing.title).font(.headline)
            ForEach(briefing.lines, id: \.self) { Text(verbatim: $0).font(.subheadline) }
        }.modifier(HomePanel())
    }

    private func offloadCard(_ offload: HomeSnapshot.Offload) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down").foregroundStyle(StarPilotTheme.readable).frame(width: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("Drive logs").font(.body.weight(.medium))
                Group {
                    switch offload.state {
                    case "copying": Text("Copying to your home")
                    case "paused": Text("Paused until the car is home again")
                    case "blocked": Text("Choose a folder in Home Assistant")
                    default:
                        if let finished = offload.finished { Text("Copied \(Date(timeIntervalSince1970: finished), format: .relative(presentation: .named))") }
                        else { Text("Copied after you park at home") }
                    }
                }.font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }.modifier(HomePanel())
    }
}

private struct OpenDoorPrompt: ViewModifier {
    @Binding var door: HomeSnapshot.Door?
    func body(content: Content) -> some View {
        content.confirmationDialog("Open \(door?.name ?? "")?", isPresented: Binding(get: { door != nil }, set: { if !$0 { door = nil } }),
                                   titleVisibility: .visible, presenting: door) { door in
            Button("Open garage") { Task { await HomeLinkStore.shared.perform(.garageOpen, door: door.id) } }
            Button("Cancel", role: .cancel) {}
        }
    }
}

/// The house at a glance, on Galaxy's home screen and in Settings.
struct HouseCard: View {
    @ObservedObject private var store = HomeLinkStore.shared
    @State private var openingDoor: HomeSnapshot.Door?
    let open: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Image(systemName: "house.fill").foregroundStyle(StarPilotTheme.readable).frame(width: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.home.map { HomeView.headline($0.car) } ?? "Home Assistant").font(.subheadline.weight(.semibold))
                        detail.font(.footnote).foregroundStyle(.secondary)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("house-card")
            if let door = store.home?.doors.first, door.known, !door.moving, !store.stale {
                Button(door.closed ? "Open garage" : "Close garage") {
                    if door.closed { openingDoor = door } else { Task { await store.perform(.garageClose, door: door.id) } }
                }.font(.subheadline).fixedSize().buttonStyle(.bordered).tint(StarPilotTheme.readable).disabled(store.working != nil)
            } else {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .modifier(HomePanel(compact: true))
        .modifier(OpenDoorPrompt(door: $openingDoor))
    }

    private var detail: Text {
        guard let home = store.home, let updated = store.updatedAt else { return Text("Waiting for your home") }
        if store.stale { return Text(updated, format: .relative(presentation: .named)) }
        if let alert = home.health?.alerts.lazy.compactMap(HomeView.alert).first { return Text(alert) }
        if let door = home.doors.first { return Text(verbatim: door.name + ": ") + Text(HomeView.doorState(door)) }
        return Text(verbatim: home.name ?? store.code?.home ?? "")
    }
}

struct HouseSheet: View {
    @ObservedObject private var store = HomeLinkStore.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            HomeView()
                .background {
                    LinearGradient(colors: [Color(uiColor: StarPilotTheme.toolbarColor(dark: scheme == .dark)), Color(uiColor: .systemBackground)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                }
                .navigationTitle(Text(verbatim: store.home?.name ?? store.code?.home ?? "")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(StarPilotTheme.readable)
        .onChange(of: store.linked) { _, linked in if !linked { dismiss() } }
    }
}

/// Linking and unlinking, opened from Settings.
struct HomeLinkSheet: View {
    @ObservedObject private var store = HomeLinkStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var scanning = false
    @State private var linking = false
    @State private var confirmUnlink = false

    var body: some View {
        NavigationStack {
            Form {
                if let code = store.code, !linking {
                    Section {
                        LabeledContent("Linked to", value: code.home)
                        Button("Unlink", role: .destructive) { confirmUnlink = true }
                    } footer: { Text("Unlinking removes the key from this iPhone. Remove the phone in Home Assistant too if you’re giving it away.") }
                } else {
                    Section {
                        Text("Get the house ready as you drive home, open the garage with one tap, and see where the car is.")
                    }
                    Section("In Home Assistant") {
                        Label("Add the StarPilot integration", systemImage: "1.circle")
                        Label("Open its settings and choose Link a phone", systemImage: "2.circle")
                        Label("Scan the code here", systemImage: "3.circle")
                    }
                    Section {
                        if linking { HStack(spacing: 10) { ProgressView(); Text("Linking…") } }
                        else { Button("Scan code", systemImage: "qrcode.viewfinder") { scan() }.accessibilityIdentifier("home-scan") }
                    } footer: { if let problem = store.problem { Text(problem).foregroundStyle(.orange) } }
                }
            }
            .navigationTitle("Home Assistant").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Unlink your home?", isPresented: $confirmUnlink, titleVisibility: .visible) {
                Button("Unlink", role: .destructive) { store.unlink() }
            }
            .sheet(isPresented: $scanning) {
                NavigationStack {
                    GalaxyQRScanner { value in
                        scanning = false
                        linking = true
                        Task { _ = await store.link(value); linking = false }
                    } failed: { message in scanning = false; store.problem = message }
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle("Scan code").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { scanning = false } } }
                }
            }
        }
    }

    private func scan() {
        store.problem = nil
        Task {
            guard await GalaxyCamera.ready() else {
                store.problem = String(localized: "Allow camera access in iPhone Settings, or open the link shown under the code on this iPhone.")
                return
            }
            scanning = true
        }
    }
}
