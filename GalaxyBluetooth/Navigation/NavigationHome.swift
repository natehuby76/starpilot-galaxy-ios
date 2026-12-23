import SwiftUI
import MapKit

struct NavigationHome: View {
    @ObservedObject var connection: CommaConnection
    @ObservedObject var navigation: NavigationModel
    @ObservedObject var saved: SavedPlacesStore
    @ObservedObject private var calendar = CalendarPlaces.shared
    let selectAppTab: (CompanionTab) -> Void
    let submitReport: () -> Void
    let close: () -> Void
    let openSettings: () -> Void

    @AppStorage(NavigationDistanceUnits.key) private var units = NavigationDistanceUnits.system
    @AppStorage("navigation.phoneRouter") private var router = "Automatic"
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.reduceGalacticalMotion) private var reduceMotion
    @AppStorage(NavigationMapPreference.enabledKey) private var mapboxEnabled = true
    @AppStorage(NavigationMapPreference.tokenKey) private var publicToken = ""
    @AppStorage(NavigationMapPreference.promptedKey) private var mapSetupSeen = false
    @State private var showMapSetup = false
    @AppStorage(NavigationModel.phoneOnlyKey) private var phoneOnly = false
    @AppStorage(CalendarPlaces.enabledKey) private var calendarEnabled = false
    @AppStorage(CalendarPlaces.promptHiddenKey) private var calendarPromptHidden = false
    @AppStorage(CommaSetupState.key) private var commaSetup = CommaSetupState.unknown.rawValue
    @State private var showCommaSetup = false
    @State private var tokenEntry = ""
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var searchingPlaces = false
    @State private var collapsed = false
    @State private var expanded = false
    @State private var library = false
    @State private var showNavigationSettings = false
    @State private var showCommaRoutes = false
    @State private var destinationHeaderHeight: CGFloat = 60
    @State private var itineraryHeight: CGFloat = 50
    @State private var startActionHeight: CGFloat = 88
    @State private var searchFieldHeight: CGFloat = 56
    @State private var savedContentHeight: CGFloat = 220
    @State private var auxiliarySearch: PlaceSearchPurpose?
    @State private var markerPerspective = DriveMarkerPerspective()
    @State private var headerBottom: CGFloat = 0
    @State private var tripFrame = CGRect.zero
    @State private var tabsExpanded = false

    var body: some View {
        GeometryReader { geo in
            if showMapSetup && !navigation.navigating {
                mapSetup
            } else if navigation.navigating {
                drive
            } else {
                let wide = geo.size.width >= 680 && !typeSize.isAccessibilitySize
                let width = min(354, geo.size.width * 0.43)
                let height = min(max(0, geo.size.height - 16), plannerHeight(geo.size.height, wide: wide))
                let insets = EdgeInsets(top: 0, leading: wide ? width + 20 : 0,
                                        bottom: wide ? 0 : height + 16, trailing: 0)
                ZStack(alignment: wide ? .bottomLeading : .bottom) {
                    NavigationMapLayer(navigation: navigation, markerPerspective: markerPerspective,
                                       headerBottom: headerBottom, tripFrame: .zero, plannerInsets: insets)
                        .ignoresSafeArea(.container)
                    mapButtons
                        .padding(.leading, wide ? width + 20 : 0)
                        .frame(maxHeight: .infinity, alignment: .top)
                    planner
                        .frame(width: wide ? width : nil, height: height)
                        .modifier(NavigationMapGlass(radius: 28))
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .animation(reduceMotion ? nil : CompanionMotion.selection, value: collapsed)
                }
            }
        }
        .tint(StarPilotTheme.readable)
        .onChange(of: query) { _, text in
            if searchingPlaces { navigation.suggest(text, choosingStart: false) }
        }
        .onChange(of: searchFocused) { _, focused in
            if focused { searchingPlaces = true; collapsed = false }
        }
        .onChange(of: navigation.navigating) { _, active in
            finishSearch()
            collapsed = false; expanded = false
            if active {
                if let place = navigation.destination { saved.rememberDestination(place) }
                navigation.followLocation()
            }
        }
        .onChange(of: navigation.error) { _, error in
            if !error.isEmpty { collapsed = false }
        }
        .onChange(of: navigation.notice) { _, notice in
            if !notice.isEmpty { collapsed = false }
        }
        .onAppear {
            if !mapSetupSeen && !navigation.navigating && navigation.destination == nil {
                if mapboxEnabled && publicToken.isEmpty { showMapSetup = true }
                else { mapSetupSeen = true }
            }
            calendar.refresh()
            openFromAlert()
        }
        .onChange(of: calendar.opened?.id) { _, _ in openFromAlert() }
        .onChange(of: showMapSetup) { _, presented in
            if !presented { mapSetupSeen = true; tokenEntry = "" }
        }
        .onDisappear { if searchingPlaces { finishSearch() } }
        .sheet(item: $auxiliarySearch) { purpose in
            PlaceSearch(navigation: navigation, saved: saved, saveAs: purpose.savedKind, choosingStart: purpose == .start) { place in
                if purpose == .start { Task { await navigation.preview(from: place) } }
                else if let kind = purpose.savedKind { saved.save(place, as: kind) }
            }
        }
        .sheet(isPresented: $library) {
            SavedPlacesView(saved: saved) { place in
                library = false
                select(saved.navigationPlace(place))
            }
        }
        .sheet(isPresented: $showCommaRoutes) {
            if let place = navigation.destination {
                CommaRouteOptionsView(connection: connection, navigation: navigation, place: place)
            }
        }
        .sheet(isPresented: $showNavigationSettings) { NavigationMapSettings(model: connection.app) }
        .sheet(isPresented: $showCommaSetup) { commaSetupSteps }
        .task(id: "\(phoneOnly)|\(connection.connected)|\(connection.session)") { await checkCommaSetup() }
    }

    private var setupState: CommaSetupState { CommaSetupState(rawValue: commaSetup) ?? .unknown }

    @MainActor private func checkCommaSetup() async {
        guard !phoneOnly, connection.connected else { return }
        let session = connection.session
        guard (try? await connection.ensureDeviceIdentity()) != nil, connection.session == session,
              let reply = try? await connection.transport.request(path: "/api/navigation/status", method: "GET", headers: [:], body: Data()),
              !Task.isCancelled, connection.session == session, reply.status == 200,
              let status = try? JSONDecoder().decode(CommaSetupState.Status.self, from: reply.bodyData) else { return }
        commaSetup = CommaSetupState(status).rawValue
    }

    @ViewBuilder private var commaSetupCard: some View {
        let neverConnected = setupState == .unknown && !connection.connected
        if !phoneOnly, setupState.needsSetup || neverConnected {
            VStack(alignment: .leading, spacing: 10) {
                Label(neverConnected ? "Connect your comma to use navigation" : "Finish navigation setup on your comma",
                      systemImage: neverConnected ? "antenna.radiowaves.left.and.right" : "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                Text(neverConnected ? "Galaxy sends destinations to your comma. Connect it on the App tab, then Galaxy checks its navigation setup."
                     : setupState == .needsKey ? "Your comma needs a Mapbox key before it can search places or plan routes."
                     : "Navigation is turned off on your comma.")
                    .font(.footnote).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    if neverConnected {
                        Button("Connect comma", action: openSettings).buttonStyle(.borderedProminent).tint(StarPilotTheme.accent)
                    } else {
                        Button("Show me how") { showCommaSetup = true }.buttonStyle(.borderedProminent).tint(StarPilotTheme.accent)
                    }
                    Button("Use iPhone only") { phoneOnly = true }.buttonStyle(.bordered).tint(.primary)
                }.font(.subheadline.weight(.semibold))
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("comma-setup-card")
        }
    }

    private var commaSetupSteps: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Park, then open Galaxy on your comma and go to **Navigation & Maps › Setup**.")
                } header: { Text("On your comma") }
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            if setupState == .off {
                                Text("Turn navigation on").font(.headline)
                                Text("Your Mapbox key is saved. Turn on the **Navigation** switch at the top of the page.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            } else {
                                Text("Add your Mapbox key").font(.headline)
                                Text("Paste your public token (it starts with pk.) and tap **Save and enable**. This also turns navigation on. Get a free token at console.mapbox.com.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    } icon: { Image(systemName: "1.circle.fill").foregroundStyle(StarPilotTheme.accent) }
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Recommended: use Google for directions").font(.headline)
                            Text("Add a Google key, tap **Test key**, then set **Directions** to Google. You get live-traffic routes and better place search. Your comma falls back to Mapbox on its own if Google can’t answer.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "2.circle.fill").foregroundStyle(StarPilotTheme.accent) }
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Optional: download offline maps").font(.headline)
                            Text("Under **Navigation & Maps › Offline Maps**, choose your region while parked.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "3.circle.fill").foregroundStyle(StarPilotTheme.accent) }
                } header: { Text("Steps") }
                Section {
                    Button("Check again") { Task { await checkCommaSetup(); if !setupState.needsSetup { showCommaSetup = false } } }
                        .disabled(!connection.connected)
                    Button("Use iPhone-only directions instead") { phoneOnly = true; showCommaSetup = false }
                } footer: {
                    Text(connection.connected ? "When you’re done, tap Check again." : "Connect to your comma to check again.")
                }
            }
            .tint(StarPilotTheme.accent)
            .navigationTitle("Set up comma navigation").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showCommaSetup = false } } }
        }
    }

    private var mapSetup: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Recommended for 3D navigation", systemImage: "building.2.fill").font(.headline)
                    Text("Mapbox gives you detailed 3D buildings and a street-level view of the route ahead.")
                    Button("Use Apple Maps for the map display") {
                        mapboxEnabled = false
                        showMapSetup = false
                    }
                }
                CommaMapKeySetup(bluetooth: connection.bluetooth) { value in
                    guard publicToken.isEmpty, tokenEntry.isEmpty, showMapSetup else { return }
                    publicToken = value
                    showMapSetup = false
                }.disabled(!tokenEntry.isEmpty)
                Section {
                    Link("Open Mapbox access tokens", destination: URL(string: "https://console.mapbox.com/account/access-tokens/")!)
                    Text("Sign in to Mapbox, copy your default public token (it starts with pk.), then paste it here.")
                    SecureField("Paste your pk. token", text: $tokenEntry)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Use Mapbox") {
                        guard let token = NavigationMapPreference.publicToken(from: tokenEntry) else { return }
                        publicToken = token
                        showMapSetup = false
                    }.disabled(NavigationMapPreference.publicToken(from: tokenEntry) == nil)
                } header: { Text("Use a token from your Mapbox account") } footer: { Text("You can revisit map setup in Navigation settings.") }
            }
            .navigationTitle("Choose your map").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", action: close).accessibilityIdentifier("map-setup-close") } }
        }
    }

    private func plannerHeight(_ available: CGFloat, wide: Bool) -> CGFloat {
        if searchingPlaces { return min(available * (wide ? 0.95 : 0.78), 490) }
        let accessible = typeSize.isAccessibilitySize
        let routeFit = 20 + destinationHeaderHeight + itineraryHeight + startActionHeight
        if collapsed {
            return navigation.destination == nil ? max(accessible ? 170 : 128, 70 + searchFieldHeight) : max(89, 20 + destinationHeaderHeight)
        }
        if navigation.destination != nil, navigation.sendToComma, !expanded { return min(available - 16, routeFit) }
        if wide && (expanded || navigation.destination != nil) { return min(available - 16, 490) }
        if expanded { return available * 0.78 }
        if navigation.destination != nil {
            let base = accessible ? available * 0.78 : min(available * 0.62, 364)
            return typeSize > .large ? max(base, min(accessible ? available - 16 : available * 0.75, routeFit)) : base
        }
        if accessible { return available * 0.78 }
        let base = min(available * 0.49, saved.recentDestinations.isEmpty ? 260 : 310)
        return max(base, min(available * 0.62, 20 + searchFieldHeight + savedContentHeight))
    }

    private var map: some View {
        NavigationMapLayer(navigation: navigation, markerPerspective: markerPerspective,
                           headerBottom: headerBottom, tripFrame: navigation.navigating ? tripFrame : .zero)
    }

    private var hasSystemRail: Bool {
        if #available(iOS 27.1, *) { return DuoLayout.isEnabled }
        return false
    }

    private var appTabs: some View {
        CompanionNavigationBar(tab: .navigation, developerMode: connection.app.developerMode,
                               navigation: navigation, expanded: $tabsExpanded, compactIconOnly: true,
                               statusModel: connection.app, select: selectAppTab)
    }

    private var mapButtons: some View {
        HStack(spacing: 8) {
            if hasSystemRail { Spacer() } else { appTabs }
            mapViewButton
        }
        .padding(10)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { headerBottom = $0 }
    }

    private var mapViewButton: some View {
        let hasRoute = (navigation.usingComma ? navigation.commaPolyline : navigation.route?.polyline) != nil
        let offersOverview = hasRoute && navigation.followsUser
        let symbol = offersOverview ? "point.topleft.down.to.point.bottomright.curvepath"
            : navigation.followsUser ? "location.fill" : "location.slash.fill"
        return Button {
            if offersOverview { navigation.showOverview() } else { navigation.followLocation() }
        } label: {
            Image(systemName: symbol).font(.headline)
                .frame(width: 44, height: 44)
        }
        .modifier(NavigationMapGlass(radius: 22))
        .accessibilityLabel(offersOverview ? "Show full route" : navigation.followsUser ? "Follow my location" : "Resume following my location")
        .accessibilityIdentifier("navigation-map-view")
    }

    private var planner: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !searchingPlaces { handle }
            if let place = navigation.destination {
                destinationHeader(place)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { destinationHeaderHeight = $0 }
                if !collapsed {
                    Divider()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            alerts
                            itinerary
                            routeChoices
                            messages
                            QueuedPlaceStatus()
                        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { itineraryHeight = $0 }
                    }
                    .accessibilityIdentifier("route-itinerary")
                    Divider()
                    RouteStartAction(navigation: navigation, connection: connection)
                        .buttonStyle(NavigationRouteButtonStyle())
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { startActionHeight = $0 }
                }
            } else {
                searchField
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { searchFieldHeight = $0 }
                if collapsed && !searchingPlaces {
                    Button {
                        collapsed = false
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bookmark").accessibilityHidden(true)
                            Text("Saved places & recents")
                            Image(systemName: "chevron.up").accessibilityHidden(true).font(.caption2.bold())
                        }.font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if !searchingPlaces { commaSetupCard }
                            alerts
                            if searchingPlaces && !query.isEmpty { searchResults }
                            else { savedPlaces }
                            QueuedPlaceStatus()
                            messages
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if !searchingPlaces { savedContentHeight = $0 } }
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var handle: some View {
        Button {
            collapsed.toggle()
            expanded = false
        } label: {
            Capsule().fill(.secondary.opacity(0.45)).frame(width: 34, height: 4)
                .frame(maxWidth: .infinity).frame(height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .highPriorityGesture(DragGesture(minimumDistance: 12).onEnded { value in
            if value.translation.height < -12 { collapsed = false; expanded = true }
            if value.translation.height > 12 { collapsed = true; expanded = false }
        })
        .accessibilityLabel(collapsed ? "Expand place panel" : "Collapse place panel")
        .accessibilityIdentifier("place-panel-handle")
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(StarPilotTheme.readable)
                TextField("Where to?", text: $query)
                    .font(.headline).focused($searchFocused).submitLabel(.search)
                    .accessibilityLabel("Search places or addresses").accessibilityIdentifier("map-search")
                    .onSubmit { searchFocused = false }
                if !query.isEmpty {
                    Button { query = ""; searchFocused = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(minWidth: 32, minHeight: 44)
                    }.accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 14).frame(minHeight: 48)
            .background(.primary.opacity(0.065), in: Capsule())
            if searchingPlaces { Button("Cancel", action: finishSearch).font(.subheadline.weight(.semibold)) }
            else { options }
        }
        .padding(.horizontal, 16).padding(.vertical, 7)
    }

    @ViewBuilder private var searchResults: some View {
        ForEach(navigation.suggestions, id: \.self) { item in
            Button {
                Task { if let place = await navigation.resolve(item) { select(place) } }
            } label: { placeRow(item.title, subtitle: item.subtitle, symbol: "mappin") }
            .disabled(navigation.searching).accessibilityIdentifier("place-search-result")
        }
        ForEach(navigation.results) { place in
            Button { select(place) } label: { placeRow(place.name, subtitle: place.address, symbol: "mappin") }
                .accessibilityIdentifier("place-search-result")
        }
        if navigation.searching { ProgressView("Searching…") }
        if !navigation.searchMessage.isEmpty { Text(navigation.searchMessage).font(.subheadline).foregroundStyle(.secondary) }
    }

    private func placeRow(_ title: String, subtitle: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).accessibilityHidden(true).frame(width: 28).foregroundStyle(StarPilotTheme.readable)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(Color.primary).lineLimit(2)
                if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(StarPilotTheme.readableSecondary).lineLimit(2) }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(StarPilotTheme.readableSecondary)
        }.frame(minHeight: 44).contentShape(Rectangle())
    }

    @ViewBuilder private var calendarPlaces: some View {
        let events = calendar.today.filter { $0.start > Date() }.prefix(3)
        if !events.isEmpty {
            Text("Today").font(.headline)
            ForEach(events) { event in
                Button { select(event) } label: {
                    placeRow(event.title, subtitle: calendarDetail(event), symbol: "calendar")
                }.accessibilityIdentifier("calendar-place")
                Divider()
            }
        } else if !calendarEnabled && !calendarPromptHidden {
            HStack(spacing: 0) {
                Button { Task { await calendar.enable(); calendarPromptHidden = true } } label: {
                    placeRow("Suggest places from your calendar", subtitle: "See today’s events and when to leave", symbol: "calendar.badge.plus")
                }.accessibilityIdentifier("calendar-enable")
                Button { calendarPromptHidden = true } label: {
                    Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(.secondary).frame(width: 44, height: 44)
                }.accessibilityLabel("Hide calendar suggestion")
            }
        }
        if !calendar.message.isEmpty {
            Text(LocalizedStringKey(calendar.message)).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func calendarDetail(_ event: CalendarEvent) -> String {
        let start = event.start.formatted(date: .omitted, time: .shortened)
        guard let leave = calendar.leaveBy[event.id] else { return "\(start) · \(event.location)" }
        let hint = leave > Date() ? String(localized: "Leave by \(leave.formatted(date: .omitted, time: .shortened))") : String(localized: "Leave now")
        return "\(start) · \(hint)\n\(event.location)"
    }

    private var savedPlaces: some View {
        VStack(alignment: .leading, spacing: 10) {
            calendarPlaces
            HStack {
                Text("Saved places").font(.headline)
                Spacer()
                Button("View all") { finishSearch(); library = true }.font(.subheadline.weight(.semibold))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    shortcut(.home, title: "Home", symbol: "house.fill")
                    shortcut(.work, title: "Work", symbol: "briefcase.fill")
                    ForEach(saved.library.places.filter { $0.kind == .favorite }) { place in
                        Button { select(saved.navigationPlace(place)) } label: { chip(place.name, symbol: "star.fill") }
                            .contextMenu { Button("Remove favorite", role: .destructive) { saved.remove(place) } }
                    }
                    Button { startAuxiliary(.favorite) } label: { chip("Add", symbol: "plus") }
                        .accessibilityLabel("Add favorite")
                }
            }
            if saved.recentDestinations.isEmpty {
                Text("Recent").font(.headline)
                Text("Destinations you choose will appear here.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                HStack {
                    Text("Recent").font(.headline)
                    Spacer()
                    Menu { Button("Clear recent destinations", role: .destructive) { saved.clearRecentDestinations() } } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44)
                    }.accessibilityLabel("Recent destination options")
                }
                ForEach(saved.recentDestinations) { place in
                    Button { select(saved.navigationPlace(place)) } label: {
                        placeRow(place.name, subtitle: place.address, symbol: "clock")
                    }
                    Divider()
                }
            }
        }.buttonStyle(.plain)
    }

    private func chip(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol).font(.subheadline.weight(.semibold))
            .foregroundStyle(StarPilotTheme.readable).padding(.horizontal, 12).frame(minHeight: 44)
            .background(StarPilotTheme.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 13))
    }

    private func shortcut(_ kind: SavedPlaceKind, title: String, symbol: String) -> some View {
        let place = saved.library.place(kind)
        return Button {
            if let place { select(saved.navigationPlace(place)) }
            else { startAuxiliary(kind == .home ? .home : .work) }
        } label: { chip(title, symbol: symbol) }
        .accessibilityIdentifier(kind == .home ? "home-shortcut" : "work-shortcut")
        .contextMenu {
            Button("Edit address") { startAuxiliary(kind == .home ? .home : .work) }
            if let place { Button("Remove", role: .destructive) { saved.remove(place) } }
        }
    }

    private func destinationHeader(_ place: NavigationPlace) -> some View {
        let icon = Image(systemName: "mappin.and.ellipse").accessibilityHidden(true).font(.title3.weight(.semibold))
            .foregroundStyle(.white).frame(width: 42, height: 42)
            .background(StarPilotTheme.guidance.gradient, in: RoundedRectangle(cornerRadius: 14))
        let title = VStack(alignment: .leading, spacing: 2) {
            Text(place.name).font(StarPilotTheme.title(21)).lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
            if !place.address.isEmpty {
                Text(place.address).font(.subheadline).foregroundStyle(StarPilotTheme.readableSecondary).lineLimit(2)
            }
        }
        let close = Button { navigation.clearPreview(); collapsed = false; expanded = false } label: {
            Image(systemName: "xmark").font(.subheadline.bold()).frame(width: 44, height: 44)
        }.disabled(navigation.busy).accessibilityLabel("Close destination")
        return Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 12) { icon; Spacer(minLength: 0); options; close }
                    title
                }
            } else {
                HStack(spacing: 12) { icon; title; Spacer(minLength: 0); options; close }
            }
        }.padding(.horizontal, 16).padding(.vertical, 6)
    }

    private var itinerary: some View {
        VStack(alignment: .leading, spacing: 4) {
            if navigation.sendToComma {
                if connection.connected {
                    Button { showCommaRoutes = true } label: {
                        Label("Route options on comma", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    }
                } else {
                    Label("Comma disconnected", systemImage: "car.fill").font(.subheadline.weight(.semibold))
                }
            } else {
                HStack {
                    Button { startAuxiliary(.start) } label: {
                        placeRow(navigation.plannedStart?.name ?? "Current location", subtitle: "Starting point", symbol: "location.circle.fill")
                    }.buttonStyle(.plain)
                    if navigation.plannedStart != nil {
                        Button("Use GPS") { Task { await navigation.preview(from: nil) } }
                    }
                }
            }
        }
    }

    @ViewBuilder private var routeChoices: some View {
        if !navigation.sendToComma, !navigation.busy, !navigation.routes.isEmpty,
           ExternalNavigator(rawValue: router) == nil, router != "Mapbox Navigator" || navigation.plannedStart != nil {
            Text(navigation.routes.count == 1 ? "Route" : "Choose a route").font(.headline)
            ForEach(Array(navigation.routes.enumerated()), id: \.offset) { index, route in
                let selected = index == navigation.selectedRoute
                Button { navigation.chooseRoute(index) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle").accessibilityHidden(true)
                            .foregroundStyle(selected ? StarPilotTheme.readable : Color.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(NavigationDuration.text(route.expectedTravelTime)).font(.title3.bold()).monospacedDigit()
                            Text([units.text(route.distance), route.name].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(StarPilotTheme.readableSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(selected ? StarPilotTheme.readable.opacity(0.16) : Color(uiColor: .secondarySystemBackground).opacity(0.7),
                                in: RoundedRectangle(cornerRadius: 14))
                    .overlay { if selected { RoundedRectangle(cornerRadius: 14).strokeBorder(StarPilotTheme.readable, lineWidth: 1.5) } }
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("phone-route-\(index)")
            }
        }
    }

    private var drive: some View {
        map.ignoresSafeArea(.container)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    if !hasSystemRail { appTabs }
                    HStack(alignment: .top, spacing: 8) {
                        maneuver.frame(maxWidth: 450)
                        Spacer(minLength: 0)
                        mapViewButton
                    }
                }
                .padding(12)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { headerBottom = $0 }
            }
            .overlay(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            if navigation.usingComma && !navigation.commaFeedReady {
                                Text("Awaiting guidance").font(.headline)
                            } else {
                                let eta = Date().addingTimeInterval(ceil(navigation.remainingTime / 60) * 60).formatted(date: .omitted, time: .shortened)
                                Text("Arrive \(eta)").font(StarPilotTheme.title(22)).monospacedDigit()
                                Text("\(NavigationDuration.text(navigation.remainingTime)) · \(units.text(navigation.remainingDistance))")
                                    .font(.subheadline.weight(.medium)).foregroundStyle(.primary.opacity(0.82)).monospacedDigit()
                            }
                        }.accessibilityElement(children: .combine)
                        Spacer(minLength: 0)
                        if navigation.usingComma {
                            Button { showCommaRoutes = true } label: {
                                Image(systemName: "arrow.triangle.branch").frame(minWidth: 36, minHeight: 44)
                            }.accessibilityLabel("Comma route options")
                        }
                        Button { Task { await navigation.end(connection: connection) } } label: {
                            Text(navigation.endingRoute ? "Ending…" : "End")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.red)
                                .padding(.horizontal, 15).frame(minHeight: 44)
                                .background(.red.opacity(0.10), in: Capsule())
                        }.disabled(navigation.busy).accessibilityLabel(navigation.endingRoute ? "Ending route" : "End route")
                        options
                    }
                    alerts
                    messages
                }
                .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: 440)
                .modifier(NavigationMapGlass(radius: 24))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { tripFrame = $0 }
                .overlay(alignment: .top) { TripBarFollowMarker(markerPerspective: markerPerspective, navigation: navigation) }
                .padding(12)
            }
    }

    private var maneuver: some View {
        HStack(spacing: 14) {
            Image(systemName: turnSymbol).accessibilityHidden(true).font(.system(size: 32, weight: .bold))
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .animation(reduceMotion ? nil : CompanionMotion.selection, value: turnSymbol)
                .foregroundStyle(.white).frame(width: 56, height: 56)
                .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 3) {
                if !navigation.usingComma || navigation.commaFeedReady {
                    let distance = units.text(navigation.distanceToTurn)
                    Text(distance).font(.title.bold()).monospacedDigit()
                        .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: distance)
                }
                Text(LocalizedStringKey(navigation.instruction)).font(.headline).fixedSize(horizontal: false, vertical: true)
                if let junction = navigation.mappedJunction {
                    Text("\(junction.labels) · \(units.text(Double(junction.meters)))").font(.caption)
                        .accessibilityLabel("Mapped at junction: \(junction.labels), \(units.text(Double(junction.meters)))")
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white).padding(14)
        .background(LinearGradient(colors: [StarPilotTheme.guidance, StarPilotTheme.panel],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }

    private var turnSymbol: String {
        if navigation.usingComma && !navigation.commaFeedReady { return navigation.reroutingPhoneTrip ? "arrow.triangle.2.circlepath" : "antenna.radiowaves.left.and.right" }
        let maneuver = (navigation.usingComma ? navigation.commaManeuverType + " " + navigation.commaManeuverModifier : navigation.instruction).lowercased()
        if maneuver.contains("roundabout") { return "arrow.triangle.2.circlepath" }
        if maneuver.contains("u-turn") || maneuver.contains("uturn") { return "arrow.uturn.down" }
        if maneuver.contains("left") { return "arrow.turn.up.left" }
        if maneuver.contains("right") { return "arrow.turn.up.right" }
        return "arrow.up"
    }

    private var options: some View {
        Menu {
            if !navigation.navigating, let place = navigation.destination {
                Section("Destination") {
                    if let favorite = saved.library.favorite(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude) {
                        Button("Remove favorite", systemImage: "star.slash") { saved.remove(favorite) }
                    } else {
                        Button("Add to favorites", systemImage: "star") { saved.save(place, as: .favorite) }
                    }
                    Button("Save as Home", systemImage: "house") { saved.save(place, as: .home) }
                    Button("Save as Work", systemImage: "briefcase") { saved.save(place, as: .work) }
                }
            }
            Button("Navigation settings", systemImage: "slider.horizontal.3") { showNavigationSettings = true }
            Button("Submit report", systemImage: "bubble.left") { submitReport() }
            Button("Reset navigation", systemImage: "arrow.counterclockwise", role: .destructive) {
                Task { await connection.app.navigationServices.resetNavigation() }
            }
        } label: { Image(systemName: "ellipsis").foregroundStyle(StarPilotTheme.readable).frame(width: 44, height: 44) }
        .tint(Color.primary)
        .accessibilityLabel("Navigation options")
    }

    @ViewBuilder private var alerts: some View {
        if !navigation.error.isEmpty {
            Label(LocalizedStringKey(navigation.error), systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.medium)).foregroundStyle(.primary)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("navigation-error-banner")
        }
        if !navigation.notice.isEmpty {
            HStack {
                Text(LocalizedStringKey(navigation.notice)).font(.footnote)
                Spacer()
                Button { navigation.notice = "" } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                    .accessibilityLabel("Dismiss navigation message")
            }
        }
    }

    @ViewBuilder private var messages: some View {
        if !navigation.sendToComma, !navigation.locationMessage.isEmpty {
            Button(navigation.locationMessage) { navigation.requestLocation() }.font(.footnote)
        }
        if navigation.usingComma, !navigation.commaFeedMessage.isEmpty {
            Text(LocalizedStringKey(navigation.commaFeedMessage)).font(.footnote)
            if !connection.connected { Button("Reconnect to comma", action: openSettings).font(.footnote.weight(.semibold)) }
        }
        if !navigation.navigating, !saved.message.isEmpty {
            Text(LocalizedStringKey(saved.message)).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func finishSearch() {
        searchFocused = false; searchingPlaces = false; query = ""
        navigation.cancelPlaceSearch()
    }

    private func startAuxiliary(_ purpose: PlaceSearchPurpose) {
        finishSearch()
        auxiliarySearch = purpose
    }

    private func select(_ event: CalendarEvent) {
        Task {
            if let place = await calendar.resolve(event) { select(place) }
            else { searchingPlaces = true; collapsed = false; query = event.location }
        }
    }

    private func openFromAlert() {
        guard let place = calendar.opened else { return }
        calendar.opened = nil
        select(place)
    }

    private func select(_ place: NavigationPlace) {
        guard !navigation.busy, !navigation.navigating else { return }
        finishSearch()
        collapsed = false; expanded = false
        saved.rememberDestination(place)
        Task { await navigation.select(place) }
    }
}

private struct NavigationMapGlass: ViewModifier {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if reduceTransparency {
            content.background(Color(uiColor: .secondarySystemBackground), in: shape)
        } else if #available(iOS 26.0, *) {
            content.background(Color(uiColor: .systemBackground).opacity(0.5), in: shape)
                .glassEffect(.regular.tint(Color(uiColor: .systemBackground).opacity(0.35)), in: shape)
        } else {
            content.background(Color(uiColor: .systemBackground).opacity(0.7), in: shape)
                .background(.regularMaterial, in: shape)
        }
    }
}

private struct NavigationRouteButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                .accessibilityHidden(true)
            configuration.label
        }
        .font(.headline).foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(StarPilotTheme.guidance.gradient, in: RoundedRectangle(cornerRadius: 15))
        .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.55)
    }
}

enum CommaSetupState: String {
    case unknown, ready, off, needsKey
    static let key = "navigation.commaSetupState"

    struct Status: Decodable { let enabled: Bool; let hasKey: Bool }

    init(_ status: Status) {
        self = !status.hasKey ? .needsKey : status.enabled ? .ready : .off
    }

    var needsSetup: Bool { self == .off || self == .needsKey }
}
