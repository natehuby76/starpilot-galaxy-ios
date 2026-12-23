import SwiftUI
import MapKit

struct HomePanel: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var prominent = false
    var compact = false
    var inset: CGFloat = 16
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        content.padding(.horizontal, compact ? 14 : inset).padding(.vertical, compact ? 6 : inset).frame(maxWidth: .infinity, alignment: .leading)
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

/// What Home Assistant adds to the Car page.
struct HouseSection: View {
    @ObservedObject private var store = HomeLinkStore.shared
    @State private var openingDoor: HomeSnapshot.Door?

    var body: some View {
        if let home = store.home {
            if store.stale {
                Label {
                    Text("Last heard from your home \(store.updatedAt ?? .distantPast, format: .relative(presentation: .named)).")
                } icon: { Image(systemName: "wifi.exclamationmark") }.font(.footnote).foregroundStyle(.secondary)
            }
            if let problem = store.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange)
            }
            if let briefing = home.briefing { briefingCard(briefing) }
            houseCard(home).modifier(OpenDoorPrompt(door: $openingDoor))
            if let offload = home.offload { offloadCard(offload) }
        } else {
            Label("Waiting for your home", systemImage: "house").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func houseCard(_ home: HomeSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: home.name ?? store.code?.home ?? "").font(.headline)
            ForEach(home.doors) { doorRow($0) }
            Button { Task { await store.perform(.arrival) } } label: {
                Label("Get the house ready", systemImage: "house.fill").frame(maxWidth: .infinity, minHeight: 36)
            }.buttonStyle(.bordered).tint(StarPilotTheme.readable).disabled(store.working != nil || store.stale)
        }.modifier(HomePanel())
    }

    private func doorRow(_ door: HomeSnapshot.Door) -> some View {
        HStack(spacing: 12) {
            Image(systemName: door.closed ? "door.garage.closed" : "door.garage.open").font(.title3)
                .foregroundStyle(door.closed ? StarPilotTheme.readable : .orange).frame(width: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: door.name).font(.body.weight(.medium))
                Text(doorState(door)).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if door.known && !door.moving {
                Button(door.closed ? "Open" : "Close") {
                    if door.closed { openingDoor = door } else { Task { await store.perform(.garageClose, door: door.id) } }
                }.buttonStyle(.bordered).tint(StarPilotTheme.readable).controlSize(.large).disabled(store.working != nil || store.stale)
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
