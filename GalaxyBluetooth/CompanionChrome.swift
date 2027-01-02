import SwiftUI
import QuartzCore
import CoreImage
import Network
import MapKit
import CoreBluetooth
import StoreKit

private struct ReduceGalacticalMotionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var reduceGalacticalMotion: Bool {
        get { self[ReduceGalacticalMotionKey.self] }
        set { self[ReduceGalacticalMotionKey.self] = newValue }
    }
}

enum CompanionMotion {
    static let selection = Animation.spring(duration: 0.29, bounce: 0.08)
}

struct CompanionPressStyle: ButtonStyle {
    @Environment(\.reduceGalacticalMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = enabled && configuration.isPressed
        configuration.label
            .scaleEffect(pressed && !reduceMotion ? 0.955 : 1)
            .opacity(pressed ? 0.82 : 1)
            .animation(reduceMotion ? nil : (pressed ? .easeOut(duration: 0.08) : CompanionMotion.selection),
                       value: pressed)
            .contentShape(Rectangle())
    }
}

private struct TabSelectionCapsule: View {
    var body: some View {
        Capsule().fill(Color(red: 0.39, green: 0.23, blue: 0.63))
            .overlay(Capsule().strokeBorder(.white.opacity(0.19), lineWidth: 0.75))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

enum AppBarItem: String, CaseIterable, Identifiable {
    case home, map, settings, routes, more
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: "Home"
        case .map: "Map"
        case .settings: "Settings"
        case .routes: "Routes"
        case .more: "More"
        }
    }
    var icon: String {
        switch self {
        case .home: "house.fill"
        case .map: "location.fill"
        case .settings: "switch.2"
        case .routes: "film.stack"
        case .more: "ellipsis"
        }
    }
    static func visible(navigation: Bool) -> [AppBarItem] { allCases.filter { $0 != .map || navigation } }
    static func current(page: CompanionTab, galaxy: [GalaxyBarItem]) -> AppBarItem {
        switch page {
        case .car: return .home
        case .navigation: return .map
        case .galaxy:
            switch galaxy.first(where: { $0.selected })?.id {
            case "home": return .home
            case "toggles": return .settings
            case "routes": return .routes
            default: return .more
            }
        default: return .more
        }
    }
}

struct AppBottomBar: View {
    @Namespace private var selection
    @ObservedObject var page: GalaxyPageDiagnostics
    let items: [AppBarItem]
    let current: AppBarItem
    var vertical = false
    var bottomPadding: CGFloat = 4
    let select: (AppBarItem) -> Void
    @Environment(\.reduceGalacticalMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.dynamicTypeSize) private var typeSize
    private var showsLabels: Bool { verticalSize != .compact && !typeSize.isAccessibilitySize }

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(items) { item in
                let opensSections = item == .settings && item == current && !page.sections.isEmpty
                Group {
                    if opensSections {
                        Menu { GalaxySectionItems(page: page) } label: { label(item, opensSections: true) }.menuOrder(.fixed)
                    } else {
                        Button { select(item) } label: { label(item, opensSections: false) }
                    }
                }
                .buttonStyle(CompanionPressStyle())
                .accessibilityLabel(Text(LocalizedStringKey(item.title)))
                .accessibilityIdentifier("main-tab-" + item.rawValue)
                .accessibilityAddTraits(item == current ? .isSelected : [])
                .matchedGeometryEffect(id: item, in: selection)
            }
        }
        .background {
            if items.contains(current) { TabSelectionCapsule().matchedGeometryEffect(id: current, in: selection, isSource: false) }
        }
        .animation(reduceMotion ? nil : CompanionMotion.selection, value: current)
        .padding(4)
        .modifier(FloatingGalaxyGlass())
        .frame(maxWidth: 560)
        .padding(.horizontal, vertical ? 6 : 14).padding(.top, 4).padding(.bottom, vertical ? 4 : bottomPadding)
        .frame(maxWidth: .infinity)
    }

    private func label(_ item: AppBarItem, opensSections: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: item.icon).font(.system(size: 17, weight: .semibold)).frame(height: 20)
            if showsLabels {
                HStack(spacing: 3) {
                    Text(LocalizedStringKey(item.title)).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    if opensSections { Image(systemName: "chevron.up").font(.system(size: 8, weight: .bold)).accessibilityHidden(true) }
                }
            }
        }
        .foregroundStyle(item == current ? Color.white : Color.primary.opacity(0.75))
        .frame(maxWidth: .infinity, minHeight: showsLabels ? 46 : 44)
        .contentShape(Rectangle())
    }
}

@available(iOS 27.1, *)
struct DuoSystemBar<Content: View>: View {
    @ObservedObject var page: GalaxyPageDiagnostics
    let items: [AppBarItem]
    let current: AppBarItem
    let hidden: Bool
    let select: (AppBarItem) -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        NavigationStack {
            DuoSystemBarLayout(page: page, items: items, current: current, hidden: hidden, select: select, content: content)
        }
    }
}

@available(iOS 27.1, *)
private struct DuoSystemBarLayout<Content: View>: View {
    @ObservedObject var page: GalaxyPageDiagnostics
    let items: [AppBarItem]
    let current: AppBarItem
    let hidden: Bool
    let select: (AppBarItem) -> Void
    @ViewBuilder var content: () -> Content
    @Environment(\.toolbarVerticalEdge) private var verticalEdge

    var body: some View {
        content()
            .environment(\.companionVerticalBar, verticalEdge != nil)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    ForEach(items) { item in
                        DuoSystemBarButton(page: page, item: item, selected: item == current, select: select)
                            .id(item.rawValue + (item == current ? "-selected" : ""))
                    }
                }.axisBehavior(.verticalPreferred)
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar(hidden ? .hidden : .visible, for: .navigationBar)
    }
}

private struct DuoSystemBarButton: View {
    @ObservedObject var page: GalaxyPageDiagnostics
    let item: AppBarItem
    let selected: Bool
    let select: (AppBarItem) -> Void

    var body: some View {
        Group {
            if item == .settings && selected && !page.sections.isEmpty {
                Menu { GalaxySectionItems(page: page) } label: { label }.menuOrder(.fixed)
            } else {
                Button { select(item) } label: { label }
            }
        }
        .tint(selected ? .purple : .primary)
        .accessibilityLabel(Text(LocalizedStringKey(item.title)))
        .accessibilityIdentifier("main-tab-" + item.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var label: some View { Label(LocalizedStringKey(item.title), systemImage: item.icon) }
}

struct GalaxySectionItems: View {
    @ObservedObject var page: GalaxyPageDiagnostics

    var body: some View {
        ForEach(page.sections) { section in
            Button { page.activate(section) } label: {
                if section.selected { Label { Text(verbatim: section.label) } icon: { Image(systemName: "checkmark") } }
                else { Text(verbatim: section.label) }
            }.disabled(section.disabled).accessibilityIdentifier("galaxy-" + section.id)
        }
    }
}

/// Displays the selected verified transport, not Wi-Fi availability or a saved address.
struct CompactConnectionStatus: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var bluetooth: BluetoothTransport
    @ObservedObject private var lan: LANTransport
    @ObservedObject private var tunnel: TunnelTransport
    let openSettings: () -> Void
    var compact: Bool

    init(model: AppModel, compact: Bool = false, openSettings: @escaping () -> Void) {
        self.model = model
        self.compact = compact
        bluetooth = model.bluetooth
        lan = model.lan
        tunnel = model.tunnel
        self.openSettings = openSettings
    }

    private var label: String {
        switch model.transport.selectedRoute {
        case .bluetooth: return "Bluetooth"
        case .lan: return lan.endpoint?.host ?? "Local Wi-Fi"
        // Tunnel links may contain private access codes. Never display the link here.
        case .tunnel: return "Tunnel"
        case nil: return bluetooth.connecting || bluetooth.isScanning ? "Connecting…" : "Disconnected"
        }
    }
    private var tint: Color {
        model.transport.connected ? .green : bluetooth.connecting || bluetooth.isScanning ? .orange : .secondary
    }
    var body: some View {
        Button(action: openSettings) {
            HStack(spacing: compact ? 0 : 7) {
                Circle().fill(tint).frame(width: 7, height: 7)
                Text(label).font(.system(size: 13, weight: .medium))
                    .monospacedDigit().lineLimit(1).truncationMode(.middle)
                    .frame(width: compact ? 0 : nil).opacity(compact ? 0 : 1)
                    .clipped()
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12).frame(height: 44)
            .background {
                Capsule().fill(.regularMaterial).opacity(compact ? 0 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Connection settings")
        .accessibilityValue(model.transport.connected ? "Connected via " + label : label)
        .accessibilityIdentifier("bluetooth-connection-status")
    }
}

struct FloatingGalaxyGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = Capsule()
        Group {
            if reduceTransparency {
                content.background(Color(uiColor: .secondarySystemBackground), in: shape)
            } else if #available(iOS 26.0, *) {
                content.background(Color(uiColor: .systemBackground).opacity(0.4), in: shape)
                    .glassEffect(.regular.tint(.purple.opacity(0.08)).interactive(), in: shape)
            } else {
                content.background(Color(uiColor: .systemBackground).opacity(0.5), in: shape)
                    .background(.regularMaterial, in: shape)
            }
        }
        .overlay {
            shape.strokeBorder(
                LinearGradient(stops: [
                    .init(color: .white.opacity(scheme == .dark ? 0.6 : 0.85), location: 0),
                    .init(color: .white.opacity(0.12), location: 0.35),
                    .init(color: .purple.opacity(0.19), location: 0.7),
                    .init(color: .white.opacity(0.55), location: 1)
                ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.25
            ).allowsHitTesting(false).accessibilityHidden(true)
        }
        .shadow(color: .black.opacity(scheme == .dark ? 0.22 : 0.10), radius: 6, y: 2)
    }
}

struct CompanionWebSafeArea: ViewModifier {
    let fillsBottom: Bool
    @Environment(\.companionVerticalBar) private var verticalBar
    func body(content: Content) -> some View {
        content.ignoresSafeArea(.container, edges: verticalBar ? [.top, .bottom] : fillsBottom ? .bottom : [])
    }
}

private struct CompanionVerticalBarKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var companionVerticalBar: Bool {
        get { self[CompanionVerticalBarKey.self] }
        set { self[CompanionVerticalBarKey.self] = newValue }
    }
}
/// Fail closed: only the identified Duo hardware/simulator uses the experimental layout.
enum DuoLayout {
    /// The strip iOS keeps clear beside the content for the Duo's clock and camera, when there is one.
    static func sideStrip(_ insets: EdgeInsets) -> (edge: HorizontalEdge, width: CGFloat)? {
        guard isEnabled, max(insets.leading, insets.trailing) >= 60 else { return nil }
        return insets.trailing >= insets.leading ? (.trailing, insets.trailing) : (.leading, insets.leading)
    }
    static let isEnabled: Bool = {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4"
        #else
        var info = utsname()
        uname(&info)
        let identifier = withUnsafeBytes(of: &info.machine) { bytes in
            String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        return identifier == "iPhone19,4"
        #endif
    }()
}
