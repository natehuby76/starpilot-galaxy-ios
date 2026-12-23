import SwiftUI
import MapKit

/// The offer itself. One tap answers it, so it ignores taps for a moment after sliding in under a finger.
struct HomeOfferCard: View {
    @ObservedObject var store: HomeLinkStore
    let offer: HomeSnapshot.Offer
    @State private var ready = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: offer.title).font(.title3.weight(.bold)).foregroundStyle(GalaxyStyle.text)
                    Text(verbatim: offer.message).font(.subheadline).foregroundStyle(GalaxyStyle.muted)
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
            if store.working == busy { ProgressView().tint(GalaxyStyle.onPrimary) } else { Text(title) }
        }.buttonStyle(GalaxyButton(wide: true)).disabled(store.working != nil).allowsHitTesting(ready)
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

/// What Home Assistant adds to the Car page.
struct HouseSection: View {
    @ObservedObject private var store = HomeLinkStore.shared
    @State private var openingDoor: HomeSnapshot.Door?

    var body: some View {
        if let home = store.home {
            if store.stale {
                Label {
                    Text("Last heard from your home \(store.updatedAt ?? .distantPast, format: .relative(presentation: .named)).")
                } icon: { Image(systemName: "wifi.exclamationmark") }.font(.footnote).foregroundStyle(GalaxyStyle.muted)
            }
            if let problem = store.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(GalaxyStyle.warning)
            }
            if let briefing = home.briefing { briefingCard(briefing) }
            GalaxyLabel(verbatim: home.name ?? store.code?.home ?? "", large: true).padding(.top, 14)
            houseCard(home).modifier(OpenDoorPrompt(door: $openingDoor))
            if let offload = home.offload { offloadCard(offload) }
        } else {
            Label("Waiting for your home", systemImage: "house").font(.footnote).foregroundStyle(GalaxyStyle.muted)
        }
    }

    private func houseCard(_ home: HomeSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(home.doors) { doorRow($0) }
            Button { Task { await store.perform(.arrival) } } label: {
                Label("Get the house ready", systemImage: "house")
            }.buttonStyle(GalaxyButton(tonal: true, wide: true)).disabled(store.working != nil || store.stale)
        }.modifier(GalaxyCard())
    }

    private func doorRow(_ door: HomeSnapshot.Door) -> some View {
        HStack(spacing: 12) {
            Image(systemName: door.closed ? "door.garage.closed" : "door.garage.open").font(.title3)
                .foregroundStyle(door.closed ? GalaxyStyle.primary : GalaxyStyle.warning).frame(width: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: door.name).font(.body.weight(.medium))
                Text(doorState(door)).font(.subheadline).foregroundStyle(GalaxyStyle.muted)
            }
            Spacer()
            if door.known && !door.moving {
                Button(door.closed ? "Open" : "Close") {
                    if door.closed { openingDoor = door } else { Task { await store.perform(.garageClose, door: door.id) } }
                }.buttonStyle(GalaxyButton(tonal: true)).disabled(store.working != nil || store.stale)
            } else if door.moving { ProgressView() }
        }
    }

    private func doorState(_ door: HomeSnapshot.Door) -> LocalizedStringKey {
        switch door.state {
        case "open": "Open"
        case "closed": "Closed"
        case "opening": "Opening…"
        case "closing": "Closing…"
        default: "Not responding"
        }
    }

    private func briefingCard(_ briefing: HomeSnapshot.Briefing) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            GalaxyLabel(verbatim: briefing.title)
            ForEach(briefing.lines, id: \.self) { Text(verbatim: $0).font(.subheadline) }
        }.modifier(GalaxyCard())
    }

    private func offloadCard(_ offload: HomeSnapshot.Offload) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down").foregroundStyle(GalaxyStyle.primary).frame(width: 30)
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
                }.font(.subheadline).foregroundStyle(GalaxyStyle.muted)
            }
            Spacer(minLength: 0)
        }.modifier(GalaxyCard())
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
                    Section {
                        step("1.circle.fill", "Get StarPilot from HACS", "Download it, then restart Home Assistant.",
                             "https://my.home-assistant.io/redirect/hacs_repository/?owner=natehuby76&repository=starpilot-home-assistant&category=integration")
                            .accessibilityIdentifier("home-get")
                        step("2.circle.fill", "Add your comma", "Home Assistant finds it when it’s awake at home. Then tap Open StarPilot there.",
                             "https://my.home-assistant.io/redirect/config_flow_start/?domain=starpilot")
                            .accessibilityIdentifier("home-add")
                    } header: { Text("On this iPhone") } footer: { Text("These open your Home Assistant.") }
                    Section {
                        if linking { HStack(spacing: 10) { ProgressView(); Text("Linking…") } }
                        else { Button("Scan code", systemImage: "qrcode.viewfinder") { scan() }.accessibilityIdentifier("home-scan") }
                    } header: { Text("Code on another screen?") } footer: { if let problem = store.problem { Text(problem).foregroundStyle(.orange) } }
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

    private func step(_ icon: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ address: String) -> some View {
        Link(destination: URL(string: address)!) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title3).foregroundStyle(GalaxyStyle.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.primary)
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            }.multilineTextAlignment(.leading)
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
