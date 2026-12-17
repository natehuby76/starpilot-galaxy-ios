import SwiftUI
import WebKit
import VisionKit
import AVFoundation

struct ConnectionSettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var bluetooth: BluetoothTransport
    @ObservedObject var lan: LANTransport
    @ObservedObject var assets: GalaxyAssetStore
    @ObservedObject var server: LoopbackServer
    @ObservedObject var discovery: LANDiscovery
    @ObservedObject var location: PhoneLocation
    @ObservedObject var audio: AudioPairing
    @ObservedObject private var sentry = SentryPush.shared
    @ObservedObject private var offload = DetectorOffloadService.shared
    @ObservedObject private var detectorModels = DetectorModelStore.shared
    @State private var showDetectorModels = false
    @ObservedObject private var commaUpdate = PhoneUpdateService.shared
    @State private var showCommaUpdate = false
    @AppStorage("galaxy.app.offloadHostOverride") private var offloadHostOverride = ""
    @AppStorage(ShareGroup.sentryPreviewCameraKey, store: UserDefaults(suiteName: ShareGroup.id))
    private var sentryPreviewCamera = ShareGroup.SentryPreviewCamera.wide
    @ObservedObject private var tunnel: TunnelTransport
    @ObservedObject var notifications: NotificationSharing
    let returningFromGalaxy: Bool
    let select: (CompanionTab) -> Void
    let submitReport: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .footnote) private var rowIconWidth: CGFloat = 20
    @AppStorage(AppPreference.openGalaxy) private var autoOpenGalaxy = true
    @AppStorage(AppPreference.expandedGalaxyView) private var expandedGalaxyView = true
    @AppStorage(AppPreference.toolbarLabels) private var toolbarLabels = true
    @AppStorage(AppPreference.liveScreenAwake) private var keepLiveAwake = true
    @AppStorage(AppPreference.detectorOffload) private var detectorOffload = false
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system
    @AppStorage("galaxy.app.language") private var language = "en"
    @AppStorage("galaxy.galacticalAnimations") private var galacticalAnimations = true
    @AppStorage("galaxy.app.followGalaxyLanguage") private var followGalaxyLanguage = true
    @AppStorage("galaxy.location.hideIndicator") private var hideLocationIndicator = false
    @Namespace private var modeSelection
    @Environment(\.reduceGalacticalMotion) private var reduceMotion
    @AppStorage(AppPreference.startupPage) private var startupPage = "/"
    @State private var showStartupPages = false
    @State private var startupPages = StartupPage.cached
    @State private var startupSearch = ""
    @State private var showToolbarOrder = false
    @AppStorage(GalaxyToolbar.orderKey) private var toolbarOrder = ""
    @State private var showOrder = false
    @State private var showTunnel = false
    @State private var advanced = false
    @SceneStorage("settings.navigationExpanded") private var navigationExpanded = false
    @SceneStorage("settings.phoneExpanded") private var phoneExpanded = false
    @SceneStorage("settings.galaxyExpanded") private var galaxyExpanded = false
    @SceneStorage("settings.supportExpanded") private var supportExpanded = false
    @State private var confirmForget = false
    @State private var confirmForgetComma = false
    @State private var confirmPairingReset = false
    @State private var showMapSettings = false
    @State private var showPairingHelp = false
    @State private var checked = false
    @State private var connectingCommaID: String?
    @State private var showHotspotJoin = false
    @State private var showLocalQR = false
    @State private var localQRError = ""
    @State private var highlightBluetoothSetup = false
    @State private var bluetoothFirstFor: String?

    private var accent: Color { colorScheme == .dark ? Color(red: 0.68, green: 0.48, blue: 0.96) : Color(red: 0.45, green: 0.26, blue: 0.73) }
    private var background: Color { colorScheme == .dark ? Color(red: 0.035, green: 0.035, blue: 0.078) : Color(red: 0.93, green: 0.90, blue: 0.98) }
    private var panel: Color { colorScheme == .dark ? Color(red: 0.09, green: 0.065, blue: 0.145) : Color(red: 0.88, green: 0.83, blue: 0.95) }
    private var muted: Color { colorScheme == .dark ? Color(red: 0.70, green: 0.65, blue: 0.77) : Color(red: 0.36, green: 0.29, blue: 0.46) }
    private var connected: Bool { model.transport.connected }
    private var pairing: Bool { model.pairingInProgress }
    private var musicSummary: String {
        !bluetooth.connected && !audio.pairedWithThisComma && audio.phase == .idle ? "Set up Bluetooth first" : audio.summary
    }
    private var notificationSummary: String {
        !bluetooth.connected && !notifications.sharedWithThisComma && notifications.phase == .idle ? "Set up Bluetooth first" : notifications.summary(bluetoothConnected: bluetooth.connected)
    }
    private var needsPairing: Bool {
        model.bluetoothSetupRequired
            || (model.mode != .lan && bluetooth.pairingRecoveryNeeded)
    }
    private var needsTunnelLogin: Bool { model.mode == .automatic && tunnel.loginRequired }
    private var needsRecoveryAction: Bool { model.pairingResetNeeded || needsTunnelLogin }
    private var connecting: Bool { !connected && (bluetooth.connecting || bluetooth.isScanning) }
    private var primaryTitle: String {
        if pairing { return "Pairing…" }
        if connected { return model.opened ? "Open Galaxy" : "Preparing Galaxy…" }
        if model.pairingResetNeeded { return "Reset pairing and reconnect" }
        if needsTunnelLogin { return "Sign in to Tunnel again" }
        if connecting { return bluetooth.isScanning ? "Finding comma…" : "Connecting…" }
        if needsPairing {
            if !model.hasLANPairingSetup { return "Find comma on Local Wi-Fi" }
            if bluetooth.pairingRecoveryNeeded { return "Pair Bluetooth again" }
            return model.pairingFailure.isEmpty ? "Set up Bluetooth" : "Retry Bluetooth setup"
        }
        if model.mode == .bluetooth { return "Reconnect Bluetooth" }
        return "Connect"
    }
    private var checking: Bool { model.matchingGalaxy || assets.checking }
    private var status: String {
        if pairing { return "Pairing with comma…" }
        if connected { return "Connected via \(model.transport.label)" }
        if connecting { return "Connecting to comma…" }
        if model.bluetoothSetupRequired { return model.connectionStatusLabel }
        return "Not connected"
    }

    init(model: AppModel, returningFromGalaxy: Bool, select: @escaping (CompanionTab) -> Void, submitReport: @escaping () -> Void) {
        self.model = model; self.returningFromGalaxy = returningFromGalaxy; self.select = select
        self.submitReport = submitReport
        bluetooth = model.bluetooth; lan = model.lan; assets = model.assets; server = model.server
        tunnel = model.tunnel
        discovery = model.discovery; location = model.phoneLocation; audio = model.audioPairing
        notifications = model.notificationSharing
    }

    var body: some View {
        GeometryReader { geometry in
            settingsContent(wide: geometry.size.width >= 700 && !dynamicTypeSize.isAccessibilitySize)
                .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    private func settingsContent(wide: Bool) -> some View {
        ScrollViewReader { proxy in
        ScrollView {
            settingsPage(wide: wide)
        }.onChange(of: highlightBluetoothSetup) { _, highlight in
            guard highlight else { return }
            withAnimation(reduceMotion ? nil : .easeInOut) { proxy.scrollTo("bluetooth-setup", anchor: .top) }
        }
        }.onChange(of: bluetooth.connected) { _, connected in if connected { highlightBluetoothSetup = false } }
        .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in model.autoOpenGalaxyPending = false })
        .scrollBounceBehavior(.basedOnSize).background {
            LinearGradient(stops: [
                .init(color: Color(uiColor: StarPilotTheme.toolbarColor(dark: colorScheme == .dark)), location: 0),
                .init(color: background, location: 0.22),
                .init(color: model.navigationEnabled ? panel.opacity(0.8) : background, location: 1)
            ], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
        }.foregroundStyle(Color.primary)
            .sheet(isPresented: $showMapSettings) {
                NavigationMapSettings(model: model)
            }
            .onChange(of: pairing) { _, value in if value { model.autoOpenGalaxyPending = false } }
            .sheet(isPresented: $showStartupPages) { startupPicker }
            .sheet(isPresented: $showToolbarOrder) {
                let shortcuts = GalaxyToolbar.order(toolbarOrder)
                NavigationStack {
                    List {
                        Section {
                            ForEach(shortcuts, id: \.self) { id in
                                HStack {
                                    Label(LocalizedStringKey(GalaxyToolbar.labels[id] ?? id),
                                          systemImage: GalaxyBarItem.icon(for: id))
                                    Spacer()
                                    if let slot = shortcuts.firstIndex(of: id), slot < 4 {
                                        Text("\(slot + 1)").foregroundStyle(.secondary)
                                    }
                                }
                            }.onMove { source, destination in
                                var items = GalaxyToolbar.order(toolbarOrder)
                                items.move(fromOffsets: source, toOffset: destination)
                                toolbarOrder = items.joined(separator: ",")
                            }
                        } footer: { Text("Drag to reorder. The first four available shortcuts appear in the Galaxy toolbar. The others are in the options menu.") }
                        Button("Reset order") { toolbarOrder = "" }
                    }.environment(\.editMode, .constant(.active))
                        .navigationTitle("Galaxy toolbar").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showToolbarOrder = false } } }
                }.presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showOrder) {
                NavigationStack {
                    List {
                        Section {
                            ForEach(model.connectionPriority) { route in
                                Label { Text(LocalizedStringKey(route.title)) } icon: {
                                    if route == .tunnel { Image(systemName: "network") }
                                    else { Image(route == .lan ? "ConnectionWiFi" : "ConnectionBluetooth").renderingMode(.template).resizable().scaledToFit().frame(width: 22, height: 22) }
                                }
                            }.onMove { from, to in model.connectionPriority.move(fromOffsets: from, toOffset: to) }
                        } footer: { Text("Automatic uses the first available connection. Drag to change the order. Local Wi-Fi-only and Bluetooth-only ignore this order.") }
                        Button("Reset order") { model.connectionPriority = ConnectionRoute.allCases }
                    }.environment(\.editMode, .constant(.active))
                        .navigationTitle("Connection order").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showOrder = false } } }
                }.presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showTunnel) { TunnelSetupView(model: model) }
            .sheet(isPresented: $showLocalQR) { localQRScanner }
            .sheet(isPresented: $model.showNotificationSetup, onDismiss: { notifications.dismiss() }) {
                NotificationSharingSheet(sharing: notifications, bluetoothConnected: bluetooth.connected, setUpMusic: {
                    model.showNotificationSetup = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        // Turning Phone music on starts pairing by itself; startAudioPairing does nothing while it is off.
                        setUpPhoneMusic()
                    }
                }) { model.showNotificationSetup = false }
            }
            .tint(accent)
            .alert("Pair comma over Bluetooth first", isPresented: Binding(get: { bluetoothFirstFor != nil }, set: { if !$0 { bluetoothFirstFor = nil } }), presenting: bluetoothFirstFor) { setup in
                Button("Set up Bluetooth") {
                    if setup == "music" { model.requestAudioPairing() } else { model.requestNotificationSetup() }
                    goToBluetoothSetup()
                }
                Button("Cancel", role: .cancel) {}
            } message: { setup in
                Text(setup == "music"
                     ? "Phone music is set up over the app’s Bluetooth connection to comma. Pair Bluetooth first, and music pairing will open as soon as it connects."
                     : "Phone notifications are set up over the app’s Bluetooth connection to comma. Pair Bluetooth first, and notification setup will open as soon as it connects.")
            }
            .alert("Join comma’s hotspot", isPresented: $showHotspotJoin) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("This hotspot address is available in the device list, but your iPhone couldn’t reach and verify comma there. In iPhone Settings → Wi-Fi, join comma’s TheGalaxy-… network using the hotspot password shown on comma. Then return here and tap the comma row again.")
            }
            .alert("Reconnect Bluetooth", isPresented: $showPairingHelp) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("1. Keep comma powered on and nearby, with Bluetooth enabled. Allow this app Bluetooth access in iPhone Settings.\n2. Try reconnecting. If key verification repeatedly fails, the main button will offer pairing again.\n3. To pair again, join comma’s Wi-Fi network or hotspot. If the saved address cannot be reached, choose Local Wi-Fi in this app and select comma, then return to Bluetooth.\n4. Tap the setup button. The app opens the pairing window on comma automatically and shows progress here.\n\nYou normally do not need to tap Pair on comma or forget devices in iPhone Bluetooth settings. Audio pairing is separate from this app connection.")
            }
            .confirmationDialog("Forget Bluetooth pairing?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Forget pairing", role: .destructive) {
                    model.disconnect(); bluetooth.forgetSavedDevice(); model.resetPhoneSetup(); PairingKeyStore.remove(); model.pairingKey = ""
                    lan.bind(to: nil); UserDefaults.standard.removeObject(forKey: "galaxy.comma.identity")
                }
            } message: { Text("This removes the saved app pairing. Pair your phone again to reconnect.") }
            .confirmationDialog("Forget this comma?", isPresented: $confirmForgetComma, titleVisibility: .visible) {
                Button("Forget this comma", role: .destructive) {
                    model.autoOpenGalaxyPending = false
                    model.forgetComma()
                }
            } message: {
                Text("Removes this phone’s saved comma, local address, Bluetooth pairing and Tunnel login. Nothing is changed on your comma. Keep your phone and comma on the same Wi-Fi to find it again, then set up Bluetooth and Tunnel again.")
            }
            .confirmationDialog("Reset app pairing and reconnect?", isPresented: $confirmPairingReset, titleVisibility: .visible) {
                Button("Reset pairing and find comma", role: .destructive) {
                    model.autoOpenGalaxyPending = false
                    model.resetPairingForReconnect()
                }
            } message: {
                Text("Removes this app’s saved Bluetooth pairing, comma identity, local address and Tunnel login. Keep your phone and comma on the same Wi-Fi to reconnect, then set up Bluetooth and Tunnel again.")
            }
    }

    private func settingsPage(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ViewThatFits(in: .horizontal) {
                pageHeader(orbitScale: dynamicTypeSize.isAccessibilitySize ? nil : 0.62)
                pageHeader(orbitScale: dynamicTypeSize.isAccessibilitySize ? nil : 0.42)
                pageHeader(orbitScale: nil)
            }
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 22)) : AnyLayout(VStackLayout(spacing: 20))
            // Bound SwiftUI type depth on the launch screen. The device runtime can
            // exhaust the main thread stack when resolving all panels as one type.
            layout {
                VStack(alignment: .leading, spacing: 12) {
                    AnyView(connectionPanel()).id("bluetooth-setup")
                    if !model.legacyMessage.isEmpty { message(model.legacyMessage) }
                    if !server.error.isEmpty { message(server.error) }
                }.frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Connection").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    AnyView(connectionModePanel)
                    AnyView(connectionExtras
                        .simultaneousGesture(TapGesture().onEnded { model.autoOpenGalaxyPending = false }))
                    Text("Preferences").font(.title3.bold()).accessibilityAddTraits(.isHeader).padding(.top, 8)
                    AnyView(preferences()
                        .simultaneousGesture(TapGesture().onEnded { model.autoOpenGalaxyPending = false }))
                }.frame(maxWidth: .infinity)
            }
            Divider()
            VStack(spacing: 4) {
                Button(action: submitReport) {
                    Label("Report a problem on Discord", systemImage: "bubble.left.and.exclamationmark.bubble.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                footerLinks
            }.frame(maxWidth: .infinity)
            versionLabel.frame(maxWidth: .infinity)
        }
        .padding(.horizontal, wide ? 28 : 20).padding(.vertical, 18)
        .frame(maxWidth: wide ? 1100 : 560).frame(maxWidth: .infinity)
    }

    private func pageHeader(orbitScale: CGFloat?) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                if returningFromGalaxy && model.opened {
                    Button { select(.galaxy) } label: { Label("Back to Galaxy", systemImage: "chevron.backward") }
                        .font(.subheadline).frame(minHeight: 44)
                }
                Text(returningFromGalaxy ? "Settings" : "StarPilot BT")
                    .font(.custom("Sora-Regular", size: 32, relativeTo: .largeTitle).weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(orbitScale == nil ? 0.6 : 1)
                    .fixedSize(horizontal: orbitScale != nil, vertical: false)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            if let orbitScale {
                ConnectionOrbit(route: connected ? model.transport.label : "", pairing: pairing)
                    .scaleEffect(x: orbitScale, y: orbitScale).frame(width: 264 * orbitScale, height: 103 * orbitScale)
            }
        }
    }

    private var footerLinks: some View {
        HStack(spacing: 18) {
            Button(model.loadingLegacyURL ? "Getting link…" : "Legacy Galaxy") {
                Task { if let url = await model.fetchLegacyURL() {
                    openURL(url) { accepted in if !accepted { model.legacyMessage = "Couldn’t open your browser. Try again." } }
                } }
            }.disabled(model.loadingLegacyURL || pairing)
            Link("Comma device support", destination: URL(string: "https://wiki.firestar.link/ticketsystem/")!)
            Link("Privacy", destination: URL(string: "https://github.com/natehuby76/starpilot-galaxy-ios/blob/ios-companion-release/docs/privacy.md")!)
        }.font(.caption).frame(minHeight: 44)
    }

    private var languageMenu: some View {
        Menu {
            Button("English") { language = "en" }
            Button("Español") { language = "es" }
            Button("Français") { language = "fr" }
            Button("한국어") { language = "ko" }
            Button("简体中文") { language = "zh-Hans" }
        } label: {
            Label("Language", systemImage: "globe")
        }.font(.caption).frame(minHeight: 44)
            .accessibilityIdentifier("setup-language")
    }

    private var versionLabel: some View {
        Text("StarPilot BT · \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
            .font(.caption2).foregroundStyle(muted)
    }

    private var connectionExtras: some View {
        VStack(spacing: 8) {
            if connected && model.transport.usesLAN {
                row("play.rectangle.fill", title: "View StarPort", subtitle: "Watch the comma display on your phone while parked") {
                    Button("View") { model.showPhoneLiveView = true }.accessibilityIdentifier("phone-live-view")
                }.padding(14).background(panel, in: RoundedRectangle(cornerRadius: 16))
                commaUpdateRows
                starPortLogsRow
            }
            row("network", title: "Galaxy tunnel", subtitle: model.tunnel.credential == nil ? "Not set up" : model.tunnel.status) {
                Button(model.tunnel.credential == nil ? "Set up" : "Manage") { showTunnel = true }.accessibilityIdentifier("tunnel-setup")
            }.padding(14).background(panel, in: RoundedRectangle(cornerRadius: 16))
            DisclosureGroup(isExpanded: $advanced) { advancedControls.padding(.top, 8) } label: {
                Text("Advanced connection options").font(.footnote).frame(minHeight: 30)
            }.tint(accent).padding(.horizontal, 14).padding(.vertical, 7).background(panel, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(accent.opacity(0.16)))
        }
    }

    private var commaUpdateSubtitle: String {
        if commaUpdate.phase == .idle { return "Use this iPhone’s data when the comma has no internet" }
        return commaUpdate.message.isEmpty ? "Working…" : commaUpdate.message
    }

    private var commaUpdateRows: some View {
        VStack(spacing: 0) {
            Button { withAnimation(.snappy) { showCommaUpdate.toggle() } } label: {
                row("arrow.down.circle", title: "Update comma", subtitle: commaUpdateSubtitle) {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(muted).rotationEffect(.degrees(showCommaUpdate ? 90 : 0))
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("comma-update-row")
            if showCommaUpdate {
                VStack(alignment: .leading, spacing: 10) {
                    Color.clear.frame(height: 0).onAppear { commaUpdate.refresh() }
                    if !commaUpdate.installedText.isEmpty { detailLine("Installed", commaUpdate.installedText) }
                    if commaUpdate.phase == .available || commaUpdate.phase == .installing { detailLine("Update to", commaUpdate.targetText) }
                    if commaUpdate.busy {
                        if let percent = commaUpdate.percent { ProgressView(value: percent, total: 100).tint(accent) } else { ProgressView().controlSize(.small) }
                        Text(commaUpdate.message.isEmpty ? "Working…" : commaUpdate.message).font(.caption2).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                    } else if commaUpdate.phase == .failed || commaUpdate.phase == .done || commaUpdate.phase == .upToDate {
                        Text(commaUpdate.message).font(.caption2).foregroundStyle(commaUpdate.phase == .failed ? Color.red : muted).fixedSize(horizontal: false, vertical: true)
                    }
                    if commaUpdate.cellularMB > 0 { detailLine("Phone data used", String(format: "%.1f MB", commaUpdate.cellularMB)) }
                    HStack(spacing: 8) {
                        if commaUpdate.busy {
                            if commaUpdate.canStop { Button("Stop") { commaUpdate.cancel() }.buttonStyle(.bordered).tint(.red).frame(minHeight: 44) }
                        } else {
                            Button("Check") { commaUpdate.check() }.buttonStyle(.bordered).disabled(!commaUpdate.canStart).frame(minHeight: 44)
                                .accessibilityIdentifier("comma-update-check")
                            if commaUpdate.phase == .available || commaUpdate.phase == .failed && !commaUpdate.targetText.isEmpty {
                                Button("Download & install") { commaUpdate.install() }.buttonStyle(.borderedProminent).tint(accent)
                                    .disabled(!commaUpdate.canStart).frame(minHeight: 44).accessibilityIdentifier("comma-update-install")
                            }
                            if commaUpdate.canRollback {
                                Button("Previous version") { commaUpdate.rollback() }.buttonStyle(.bordered).disabled(!commaUpdate.canStart).frame(minHeight: 44)
                            }
                        }
                    }
                    message("Park the car with the comma offroad. The comma downloads through this iPhone’s cellular data and restarts itself to install. Keep this app open until it reconnects.")
                }.padding(.horizontal, 13).padding(.bottom, 12).transition(.opacity)
            }
        }.background(panel, in: RoundedRectangle(cornerRadius: 16))
    }

    private var starPortLogsRow: some View {
        VStack(spacing: 0) {
            row("doc.zipper", title: "StarPort logs", subtitle: commaUpdate.logsMessage.isEmpty ? "Download the 3D view logs as a zip to share" : commaUpdate.logsMessage) {
                if commaUpdate.logsBusy {
                    ProgressView().controlSize(.small).frame(width: 44, height: 44)
                } else if let file = commaUpdate.logsFile {
                    HStack(spacing: 4) {
                        ShareLink(item: file) { Text("Share") }.frame(minHeight: 44).accessibilityIdentifier("starport-logs-share")
                        Button { commaUpdate.downloadStarPortLogs() } label: { Image(systemName: "arrow.clockwise").frame(width: 36, height: 44) }.accessibilityLabel("Download again")
                    }.font(.caption)
                } else {
                    Button("Download") { commaUpdate.downloadStarPortLogs() }.font(.caption).frame(minHeight: 44).accessibilityIdentifier("starport-logs-download")
                }
            }
        }.padding(.horizontal, 1).background(panel, in: RoundedRectangle(cornerRadius: 16))
    }

    private var connectionModePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if dynamicTypeSize.isAccessibilitySize {
                Picker("Connection mode", selection: $model.mode) {
                    Text("Automatic").tag(ConnectionMode.automatic)
                    Text("Bluetooth").tag(ConnectionMode.bluetooth)
                    Text("Local Wi-Fi").tag(ConnectionMode.lan)
                }.pickerStyle(.menu).tint(accent).disabled(pairing)
            } else {
                HStack(spacing: 3) {
                    ForEach([ConnectionMode.automatic, .bluetooth, .lan], id: \.self) { mode in
                        Button { model.mode = mode } label: {
                            Text(LocalizedStringKey(mode == .automatic ? "Automatic" : mode == .bluetooth ? "Bluetooth" : "Local Wi-Fi"))
                                .font(.footnote.weight(.medium))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(model.mode == mode ? Color.white : Color.primary)
                                .background {
                                    if model.mode == mode {
                                        Capsule().fill(accent).matchedGeometryEffect(id: "mode", in: modeSelection)
                                    }
                                }
                        }.buttonStyle(CompanionPressStyle())
                            .accessibilityAddTraits(model.mode == mode ? .isSelected : [])
                    }
                }.animation(reduceMotion ? nil : CompanionMotion.selection, value: model.mode)
                    .padding(3).background(accent.opacity(0.07), in: Capsule())
                    .accessibilityLabel("Connection mode").disabled(pairing)
            }
            if model.mode == .automatic {
                HStack {
                    Text(model.connectionPriority.map(\.title).joined(separator: " → ")).font(.caption2).foregroundStyle(muted)
                    Spacer()
                    Button("Set order") { showOrder = true }.font(.caption).frame(minHeight: 32)
                }.disabled(pairing)
            }
        }.padding(14).background(panel, in: RoundedRectangle(cornerRadius: 16))
    }

    private func connectionPanel() -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(model.transport.label == "Tunnel" ? "ConnectionNetwork" : model.transport.label == "Local Wi-Fi" ? "ConnectionWiFi" : "ConnectionBluetooth").renderingMode(.template).resizable().scaledToFit().frame(width: 20, height: 20).foregroundStyle(accent)
                    .frame(width: 38, height: 38).background(accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your comma").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(LocalizedStringKey(status)).font(.subheadline).foregroundStyle(muted).accessibilityAddTraits(.updatesFrequently)
                }
            }
            Button {
                highlightBluetoothSetup = false
                if connected && model.opened { select(.galaxy) }
                else if model.pairingResetNeeded { confirmPairingReset = true }
                else if needsTunnelLogin { showTunnel = true }
                else if needsPairing {
                    if model.hasLANPairingSetup { model.pairWithComma() }
                    else { model.mode = .lan; model.connect(); discovery.start() }
                }
                else if model.mode != .bluetooth, model.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        discovery.devices.count == 1, let device = discovery.devices.first {
                    connectToDiscoveredComma(device)
                } else {
                    model.autoOpenGalaxyPending = true
                    model.connect()
                    model.openIfReady()
                }
            } label: {
                HStack(spacing: 7) {
                    if pairing || (connecting && !needsRecoveryAction) || (connected && !model.opened) {
                        ProgressView().controlSize(.small).accessibilityHidden(true)
                    }
                    Text(LocalizedStringKey(pairing ? model.connectionMessage : primaryTitle))
                        .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.center)
                }.font(.headline).padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(LinearGradient(colors: [Color(red: 0.73, green: 0.55, blue: 1), accent], startPoint: .leading, endPoint: .trailing), in: Capsule())
                    .foregroundStyle(Color(red: 0.12, green: 0.06, blue: 0.19))
            }.buttonStyle(CompanionPressStyle())
                .overlay {
                    if highlightBluetoothSetup && !connected {
                        // Neon purple (#B026FF) with a layered glow so the button can't be missed.
                        let neon = Color(red: 176 / 255, green: 38 / 255, blue: 1)
                        Capsule().stroke(neon, lineWidth: 3.5).padding(-5)
                            .shadow(color: neon, radius: 4)
                            .shadow(color: neon.opacity(0.8), radius: 12)
                            .allowsHitTesting(false)
                    }
                }
                .disabled(pairing || model.selectingDiscoveredComma || (connecting && !needsRecoveryAction) || (connected && !model.opened))
            if !pairing {
                if model.pairingKey.isEmpty && !model.hasLANPairingSetup {
                    Text("Allow Local Network and Bluetooth when iPhone asks. We’ll find comma on your Wi-Fi or hotspot first.").font(.caption2).foregroundStyle(muted)
                }
                Text(LocalizedStringKey(model.mode == .automatic ? "Uses your first available connection" : model.mode == .bluetooth ? "Connect directly to comma\nControl Galaxy without Local Wi-Fi" : "Connect over your local network\nJoin the same Wi-Fi or comma’s hotspot"))
                    .font(.caption2).foregroundStyle(muted).lineSpacing(3)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    .fixedSize(horizontal: false, vertical: true).padding(.vertical, 3)
            }
            if needsPairing && !pairing && !connecting {
                if bluetooth.pairingRecoveryNeeded {
                    Text("We found comma, but couldn’t verify your saved pairing after repeated attempts. The pairing may have changed, or the connection may be interrupted.")
                        .font(.caption).foregroundStyle(muted).multilineTextAlignment(.center)
                }
                Text(model.hasLANPairingSetup
                     ? "Keep comma on and nearby. Join the same Wi-Fi as comma, or its hotspot, then start Bluetooth setup."
                     : "Join the same Wi-Fi as comma, or comma’s hotspot. The app checks the comma it finds automatically. Once Local Wi-Fi connects, choose Bluetooth to finish setup.")
                    .font(.caption).foregroundStyle(muted).multilineTextAlignment(.center)
            }
            if model.mode != .bluetooth && !connected && !pairing && (discovery.searching || !discovery.devices.isEmpty) {
                discoveredCommas
            }
            if model.mode != .bluetooth && !connected && !pairing {
                Button(action: openLocalQRScanner) {
                    Label("Scan local QR code", systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.disabled(connectingCommaID != nil || model.selectingDiscoveredComma)
                if !localQRError.isEmpty { connectionMessage(localQRError) }
            }
            if bluetooth.pairingRecoveryNeeded && model.mode == .bluetooth && !pairing && !connecting && !connected {
                Button("Try saved pairing once more") {
                    bluetooth.retrySavedPairing()
                    model.connect()
                }.font(.caption).frame(maxWidth: .infinity, minHeight: 44)
            }
            if pairing {
                Button("Cancel pairing") { model.cancelPairing() }.font(.caption).frame(maxWidth: .infinity, minHeight: 30)
            } else if !model.pairingFailure.isEmpty {
                connectionMessage(model.pairingFailure)
            } else if model.connectionMessage != String(localized: "Connected over \(model.transport.label).") && !connected {
                connectionMessage(model.connectionMessage)
            }
            if !pairing && (!model.pairingFailure.isEmpty || (bluetooth.connectionFailed && model.mode != .lan)) {
                Button("Bluetooth connection help") { showPairingHelp = true }
                    .font(.caption2).foregroundStyle(accent).frame(minHeight: 30)
            }
            if !pairing && model.mode != .lan && bluetooth.commaForgotPhone {
                connectionMessage("Bluetooth needs a reset on this iPhone. Open iPhone Settings → Bluetooth, tap ⓘ beside comma and choose Forget This Device, then come back to StarPilot. Your app pairing is kept.")
            }
            if !connected && !pairing && model.pairingResetNeeded {
                Text("The comma found on Wi-Fi has a different pairing identity. Confirm it is yours before resetting.")
                    .font(.caption2).foregroundStyle(muted).multilineTextAlignment(.center)
            }
            if !pairing && !connecting && !connected {
                VStack(spacing: 4) {
                    Button(action: submitReport) {
                        Label("Submit connection log", systemImage: "bubble.left.and.exclamationmark.bubble.right")
                            .font(.caption.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    Text("Review your report before sending. Includes the installed app build and a fresh diagnostic snapshot when you tap Send. Internet access is needed to send it.")
                        .font(.caption2).foregroundStyle(muted).multilineTextAlignment(.center)
                }
            }
        }.padding(14).background(LinearGradient(colors: [panel, background], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(accent.opacity(0.25)))
    }

    private func connectionMessage(_ text: String) -> some View {
        let copy = text
        let split = copy.range(of: ". ")
        let title = split.map { String(copy[..<$0.lowerBound]) } ?? copy
        let detail = split.map { String(copy[$0.upperBound...]) }
        return VStack(spacing: 4) {
            Text(LocalizedStringKey(title)).font(.caption.weight(.medium)).foregroundStyle(Color.primary.opacity(0.9))
            if let detail, !detail.isEmpty {
                Text(LocalizedStringKey(detail))
                    .font(.caption2).foregroundStyle(muted).lineSpacing(3)
            }
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).padding(.top, 3)
    }

    private func openLocalQRScanner() {
        Task { @MainActor in
            localQRError = ""
            guard DataScannerViewController.isSupported else {
                model.connectionLog.record("Local Wi-Fi QR scanner blocked: unsupported device")
                localQRError = "QR scanning isn’t supported on this device. Enter the comma IP under Advanced connection options."
                return
            }
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                model.connectionLog.record("Local Wi-Fi QR scanner blocked: camera permission denied")
                localQRError = "Allow camera access in iPhone Settings, or enter the comma IP under Advanced connection options."
                return
            }
            guard DataScannerViewController.isAvailable else {
                model.connectionLog.record("Local Wi-Fi QR scanner blocked: camera unavailable")
                localQRError = "Camera unavailable. Enter the comma IP under Advanced connection options."
                return
            }
            model.connectionLog.record("Local Wi-Fi QR scanner opened")
            showLocalQR = true
        }
    }

    private var localQRScanner: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("Scan the local Galaxy QR code on comma. Keep both devices on the same Wi-Fi or comma’s hotspot.")
                    .font(.footnote).multilineTextAlignment(.center).padding()
                GalaxyQRScanner { value in
                    showLocalQR = false
                    guard let address = LANTransport.localQRAddress(value) else {
                        model.connectionLog.record("Local Wi-Fi QR rejected: expected a local Galaxy address")
                        localQRError = "Scan the local Galaxy QR code, or enter the comma IP under Advanced connection options."
                        return
                    }
                    model.connectionLog.record("Local Wi-Fi QR accepted: starting LAN verification")
                    connectToDiscoveredComma(DiscoveredComma(id: address, name: "comma", address: address))
                } failed: { message in
                    model.connectionLog.record("Local Wi-Fi QR scanner failed")
                    localQRError = message + " Enter the comma IP under Advanced connection options."
                    showLocalQR = false
                }
            }
            .navigationTitle("Scan local QR code").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showLocalQR = false } } }
        }
    }

    private func connectToDiscoveredComma(_ device: DiscoveredComma) {
        guard connectingCommaID == nil, !model.selectingDiscoveredComma else { return }
        connectingCommaID = device.id
        model.autoOpenGalaxyPending = true
        Task { @MainActor in
            defer { connectingCommaID = nil }
            if !(await model.selectDiscoveredComma(device)) {
                model.autoOpenGalaxyPending = false
                if device.address == "172.31.254.1" { showHotspotJoin = true }
            }
        }
    }

    private var discoveredCommas: some View {
        VStack(spacing: 8) {
            ForEach(discovery.devices) { device in
                Button {
                    connectToDiscoveredComma(device)
                } label: {
                    HStack(spacing: 12) {
                        HStack(alignment: .bottom, spacing: 3) {
                            ForEach(0..<4) { bar in
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(accent.opacity(0.45 + Double(bar) * 0.18))
                                    .frame(width: 4, height: CGFloat(7 + bar * 5))
                            }
                        }.frame(width: 28, height: 26).accessibilityHidden(true)
                        Text(device.name).font(.subheadline.weight(.semibold))
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(device.address).font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(muted).lineLimit(1)
                        if connectingCommaID == device.id {
                            ProgressView().controlSize(.small).tint(accent)
                        } else {
                            Image(systemName: "chevron.right").accessibilityHidden(true).font(.caption2.weight(.semibold)).foregroundStyle(accent)
                        }
                    }.padding(.horizontal, 14).frame(minHeight: 58)
                        .background(LinearGradient(colors: [accent.opacity(0.18), panel], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(accent.opacity(0.35)))
                        .overlay(alignment: .bottomLeading) {
                            if device.address == "172.31.254.1" {
                                Label("Comma Hotspot", systemImage: "wifi")
                                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(accent)
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(panel, in: Capsule())
                                    .padding(.leading, 14).offset(y: 7)
                            }
                        }
                        .padding(.bottom, device.address == "172.31.254.1" ? 7 : 0)
                        .contentShape(RoundedRectangle(cornerRadius: 16))
                }.buttonStyle(CompanionPressStyle()).disabled(model.selectingDiscoveredComma)
                    .accessibilityLabel("Connect to \(device.name), \(device.address)")
            }
            HStack(spacing: 8) {
                if discovery.searching { ProgressView().controlSize(.mini).tint(accent) }
                Text(discovery.devices.isEmpty ? discovery.status : "Select your comma")
                    .font(.caption2).foregroundStyle(muted)
                Spacer()
                Button(discovery.searching ? "Stop" : "Search again") {
                    if discovery.searching { discovery.stop() } else { discovery.start() }
                }.font(.caption2.weight(.medium)).foregroundStyle(accent)
                    .frame(minHeight: 44).disabled(model.selectingDiscoveredComma)
            }
        }
    }

    private var startupLabel: String {
        if let tab = CompanionTab(rawValue: startupPage) { return tab.rawValue }
        if let page = startupPages.first(where: { $0.id == startupPage }) { return "Galaxy · " + page.name }
        return "Galaxy · " + startupPage
    }

    private func startupOption(_ id: String, _ name: String) -> some View {
        Button {
            startupPage = id
            showStartupPages = false
        } label: {
            HStack {
                Text(verbatim: name)
                Spacer()
                if startupPage == id { Image(systemName: "checkmark").accessibilityHidden(true).foregroundStyle(accent) }
            }
        }.foregroundStyle(.primary).accessibilityAddTraits(startupPage == id ? .isSelected : [])
    }

    private var startupPicker: some View {
        NavigationStack {
            List {
                Section("App") {
                    ForEach(CompanionTab.allCases.filter { tab in
                        tab != .galaxy && (!tab.isDeveloperPage || model.developerMode) &&
                        (tab != .navigation || model.navigationEnabled) &&
                        (startupSearch.isEmpty || tab.rawValue.localizedCaseInsensitiveContains(startupSearch))
                    }) { tab in startupOption(tab.rawValue, tab.rawValue) }
                }
                Section("Galaxy") {
                    ForEach(startupPages.filter { startupSearch.isEmpty || $0.name.localizedCaseInsensitiveContains(startupSearch) }) { page in
                        startupOption(page.id, page.name)
                    }
                }
            }
            .navigationTitle("Startup page")
            .searchable(text: $startupSearch)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showStartupPages = false } } }
            .task { startupPages = await model.galaxyPage.startupPages() }
        }
    }

    private func preferences() -> some View {
        VStack(spacing: 0) {
            preferenceSection("Navigation", expanded: $navigationExpanded) {
                if model.navigationEnabled {
                    row(CompanionTab.navigation.icon, title: "Navigation map", subtitle: "Choose a destination or return to your trip") {
                        Button { select(.navigation) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                            .accessibilityLabel("Open navigation map")
                            .accessibilityIdentifier("settings-open-navigation")
                    }
                    separator
                }
                row("map", title: "Navigation settings", subtitle: "Choose guidance, maps and route preferences") {
                    Button { showMapSettings = true } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                        .accessibilityLabel("Open navigation settings")
                        .accessibilityIdentifier("navigation-map-settings")
                }
            }
            separator
            preferenceSection("Phone & alerts", expanded: $phoneExpanded) {
                toggleRow("arrow.up.forward.app", title: "Open a page on startup", subtitle: "Open your chosen page once when the app starts", isOn: $autoOpenGalaxy)
                if autoOpenGalaxy {
                    separator
                    row("bookmark", title: "Startup page", subtitle: startupLabel) {
                        Button("Choose") {
                            model.autoOpenGalaxyPending = false
                            startupSearch = ""
                            showStartupPages = true
                        }.font(.caption).frame(minHeight: 44)
                    }
                }
                separator
                row("music.note", title: "Phone music", subtitle: pairing ? "Waiting for app pairing" : musicSummary) {
                    setupControl(done: audio.pairedWithThisComma || audio.finished, label: "Phone music") { setUpPhoneMusic() }
                        .disabled(pairing)
                }
                separator
                row("bell.badge", title: "Phone notifications", subtitle: pairing ? "Waiting for app pairing" : notificationSummary) {
                    setupControl(done: notifications.sharedWithThisComma || notifications.phase == .done, label: "Phone notifications") {
                        if bluetooth.connected { model.requestNotificationSetup() } else { bluetoothFirstFor = "notifications" }
                    }.disabled(pairing)
                }
                separator
                toggleRow("location", title: "Share phone location", subtitle: location.status.isEmpty ? "Optional" : location.status,
                          isOn: Binding(get: { location.sharing }, set: { location.setSharing($0) }))
                separator
                toggleRow("location.slash", title: "Hide location indicator",
                          subtitle: "Hides the blue status-bar pill while sharing location in the background. Needs Always location access.",
                          isOn: Binding(get: { hideLocationIndicator }, set: { hideLocationIndicator = $0; location.setHideBackgroundIndicator($0) }))
                separator
                toggleRow("bell", title: "Sentry phone alerts", subtitle: sentry.status,
                          isOn: Binding(get: { sentry.enabled }, set: { enabled in
                              Task { await sentry.setEnabled(enabled) }
                          }))
                if sentry.enabled {
                    separator
                    row("camera", title: "Sentry preview camera", subtitle: "Photo shown in notifications when Galaxy Tunnel is available") {
                        Picker("Sentry preview camera", selection: $sentryPreviewCamera) {
                            Text("Road").tag(ShareGroup.SentryPreviewCamera.wide)
                            Text("Cabin").tag(ShareGroup.SentryPreviewCamera.cabin)
                        }.pickerStyle(.menu).labelsHidden()
                    }
                }
                if sentry.enabled && sentry.registered {
                    separator
                    row("bell", title: "Test Sentry alerts", subtitle: sentry.status) {
                        Button(sentry.testingPhoto ? "Testing…" : "Test") {
                            Task {
                                let route: any GalaxyRequestTransport = model.lan.connected ? model.lan : model.tunnel
                                await sentry.testPhoto(camera: ShareGroup.sentryPreviewCamera.rawValue,
                                    tunnelReady: model.mode == .automatic && ShareGroup.tunnel != nil, over: route)
                            }
                        }.disabled(sentry.testingPhoto)
                            .font(.caption).frame(minHeight: 44)
                            .accessibilityLabel("Send a Sentry photo test to this iPhone")
                    }
                }
            }
            separator
            preferenceSection("Appearance & language", expanded: $galaxyExpanded) {
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag(AppAppearance.system)
                    Text("Light").tag(AppAppearance.light)
                    Text("Dark").tag(AppAppearance.dark)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)
                separator
                toggleRow("sparkles", title: "Galactical Animations", subtitle: "Animate button presses, tab selection, and connection changes", isOn: $galacticalAnimations)
                separator
                toggleRow("arrow.up.left.and.arrow.down.right", title: "Expanded Galaxy view", subtitle: "Move Galaxy controls into the app toolbar to give the page more room", isOn: $expandedGalaxyView)
                separator
                if expandedGalaxyView {
                    if !DuoLayout.isEnabled {
                        row("arrow.up.arrow.down", title: "Galaxy toolbar", subtitle: "Choose and arrange four shortcuts") {
                            Button("Edit") { showToolbarOrder = true }
                                .font(.caption).frame(minHeight: 44)
                        }
                        separator
                    }
                    toggleRow("textformat", title: "Galaxy toolbar labels", subtitle: "Show names below icons when the toolbar has room", isOn: $toolbarLabels)
                    separator
                }
                row("rectangle.on.rectangle", title: "Galaxy screens", subtitle: pairing ? "Waiting for pairing" : checking ? "Checking version…" : assets.status == "Galaxy matches comma." ? "Up to date · just checked" : assets.status.contains("screens have changed") ? "Update available · connect over Wi-Fi or Tunnel" : assets.readyRoot != nil ? "Saved from your comma" : "Not downloaded · needs Local Wi-Fi or Tunnel") {
                    Button {
                        Task { await model.checkGalaxyUpdates(); checked = true }
                    } label: {
                        if checking { ProgressView().controlSize(.small).accessibilityLabel("Checking Galaxy") }
                        else { Text(checked ? assets.readyRoot != nil ? "✓ Checked" : "Retry" : "Check") }
                    }.font(.caption).frame(minHeight: 44).disabled(checking || !connected || pairing)
                }
                if !checking && (checked || assets.status.contains("screens have changed") || assets.status.contains("Couldn’t check Galaxy screens")) { message(assets.status).padding(.horizontal, 14).padding(.bottom, 10) }
                separator
                languageMenu
                Toggle("Follow Galaxy language", isOn: $followGalaxyLanguage)
                Text("Use Galaxy’s selected language after connecting.")
                    .font(.caption2).foregroundStyle(muted)
            }
            separator
            preferenceSection("Support & developer", expanded: $supportExpanded) {
                row("ladybug", title: "Logs & support", subtitle: "Report a problem or share diagnostics") {
                    Button { select(.logs) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }.accessibilityLabel("Open Logs & support")
                }
                separator
                row("chevron.left.forwardslash.chevron.right", title: "Developer mode", subtitle: "Advanced testing") {
                    Toggle("Developer mode", isOn: $model.developerMode).labelsHidden().accessibilityIdentifier("developer-mode-toggle")
                }
                if model.developerMode {
                    Divider().overlay(accent.opacity(0.12)).padding(.leading, 42)
                    toggleRow("sun.max", title: "Keep Live View awake", subtitle: "Keep the iPhone display on while Live View is open", isOn: $keepLiveAwake)
                    Divider().overlay(accent.opacity(0.12)).padding(.leading, 42)
                    toggleRow("cpu", title: "Detector offload (beta)", subtitle: "Run the comma object detector on this iPhone. Display only", isOn: $detectorOffload)
                    if detectorOffload {
                        Divider().overlay(accent.opacity(0.12)).padding(.leading, 42)
                        row("waveform.path.ecg", title: "Offload status", subtitle: offloadSubtitle) { offloadPill }
                        Divider().overlay(accent.opacity(0.12)).padding(.leading, 42)
                        Button { withAnimation(.snappy) { showDetectorModels.toggle() } } label: {
                            row("square.stack.3d.up", title: "Detector model", subtitle: offload.modelName) {
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(muted).rotationEffect(.degrees(showDetectorModels ? 90 : 0))
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if showDetectorModels {
                            DetectorModelList(accent: accent, muted: muted).transition(.opacity)
                        }
                        Divider().overlay(accent.opacity(0.12)).padding(.leading, 42)
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 8) {
                                detailLine("Phone address", offload.addresses.isEmpty ? "None" : offload.addresses)
                                detailLine("Comma link", offload.announced.isEmpty ? "Announcing…" : offload.announced)
                                detailLine("Counters", offload.status)
                                TextField("Announce address override (ip or ip:port)", text: $offloadHostOverride)
                                    .font(.footnote).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.numbersAndPunctuation)
                                    .padding(.horizontal, 10).padding(.vertical, 8).background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                                Text("The comma and this iPhone need the same Wi-Fi.").font(.caption2).foregroundStyle(muted)
                            }.padding(.top, 6)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "slider.horizontal.3").foregroundStyle(accent).frame(width: rowIconWidth)
                                Text("Details").font(.footnote.weight(.medium))
                            }
                        }.tint(muted).padding(.horizontal, 13).padding(.vertical, 8)
                            .onAppear { offload.refreshAddresses() }
                    }

                }
            }
        }.background(panel, in: RoundedRectangle(cornerRadius: 20))
            .task(id: connected) { if connected { await audio.refreshPaired() } }
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(accent.opacity(0.23)).allowsHitTesting(false))
    }

    private func preferenceSection<Content: View>(_ title: LocalizedStringKey, expanded: Binding<Bool>,
                                                  @ViewBuilder content: @escaping () -> Content) -> AnyView {
        AnyView(DisclosureGroup(isExpanded: expanded) {
            VStack(alignment: .leading, spacing: 8) { AnyView(content()) }
                .padding(.bottom, 12)
        } label: {
            Text(title).font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }.tint(accent).padding(.horizontal, 14))
    }

    private var advancedControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.developerMode {
                row("bolt", title: "Fast Bluetooth reads", subtitle: bluetooth.fastReadFallback ? "Reliable reads active after an error" : "Experimental · turn off for reliable reads") {
                    Toggle("Fast Bluetooth reads", isOn: $bluetooth.fastReads).labelsHidden()
                }
                Divider()
            }
            if model.mode != .bluetooth {
                HStack {
                    Button(discovery.searching ? "Stop discovery" : "Find comma on Local Wi-Fi") {
                        if discovery.searching { discovery.stop() } else { discovery.start() }
                    }.disabled(model.selectingDiscoveredComma || pairing)
                }
                message(discovery.status)
                row("antenna.radiowaves.left.and.right", title: "Find address automatically", subtitle: "Discover comma’s address over Bluetooth") {
                    Toggle("Find address over Bluetooth", isOn: $model.findAddressAutomatically).labelsHidden()
                }
                TextField("Comma IP address", text: $model.address, prompt: Text("172.31.254.1 or IP:8082").foregroundColor(muted)).keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.plain)
                    .foregroundStyle(Color.primary).tint(accent).padding(12)
                    .background(background, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(accent.opacity(0.3)))
                message(lan.status)
            }
            if model.mode != .lan {
                Button(model.pairingKey.isEmpty ? "Pair Bluetooth with comma" : "Pair Bluetooth again") { model.pairWithComma() }.disabled(pairing || !model.hasLANPairingSetup)
                if !model.hasLANPairingSetup { message("Connect to comma over Local Wi-Fi before setting up Bluetooth.") }
                SecureField("64-character pairing key", text: $model.pairingKey, prompt: Text("64-character pairing key").foregroundColor(muted))
                    .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.plain)
                    .foregroundStyle(Color.primary).tint(accent).padding(12)
                    .background(background, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(accent.opacity(0.3)))
                Button(bluetooth.isScanning ? "Scanning…" : "Scan for comma") { model.wantsConnection = true; bluetooth.scan() }
                    .disabled(bluetooth.isScanning || bluetooth.connecting || pairing)
                message(bluetooth.status)
                ForEach(bluetooth.devices) { device in
                    Button(device.name) {
                        model.opened = false; model.wantsConnection = true; lan.clearEndpoint(); lan.bind(to: nil); model.address = ""
                        UserDefaults.standard.removeObject(forKey: "galaxy.comma.identity")
                        UserDefaults.standard.removeObject(forKey: "galaxy.lan.address")
                        bluetooth.connect(device, pairingKey: model.pairingKey)
                    }.disabled(bluetooth.connecting || pairing)
                }
                if bluetooth.connecting { Button("Cancel Bluetooth connection") { bluetooth.disconnect() } }
                Button("Forget Bluetooth pairing", role: .destructive) { confirmForget = true }.disabled(pairing)
            }
            message(assets.status)
            if let url = model.legacyURL { Text(url.absoluteString).font(.caption).textSelection(.enabled) }
            Button("Disconnect") { model.disconnect() }.disabled(pairing)
            Button("Reset network connection") { model.resetNetworkConnection() }.disabled(pairing)
            message("Use this if the app keeps timing out. It stops the current checks and searches Wi-Fi again. Your pairing and saved comma are kept.")
            Button("Forget this comma", role: .destructive) { confirmForgetComma = true }.disabled(pairing)
            message("Removes the saved comma, its address, Bluetooth pairing and Tunnel login from this phone, then starts a fresh search.")
        }.font(.footnote).buttonStyle(.bordered).frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Music pairing opens now, or once the app's Bluetooth link is set up.
    private func setUpPhoneMusic() {
        guard bluetooth.connected else { bluetoothFirstFor = "music"; return }
        model.requestAudioPairing()
    }

    /// Music and notifications ride on the app's Bluetooth link: switch to Bluetooth and point at its setup button.
    private func goToBluetoothSetup() {
        if model.mode != .bluetooth { model.mode = .bluetooth }
        highlightBluetoothSetup = false
        DispatchQueue.main.async { highlightBluetoothSetup = true }
    }

    private var separator: some View { Rectangle().fill(accent.opacity(0.12)).frame(height: 1).padding(.leading, 42) }
    private func message(_ text: String) -> some View {
        Text(LocalizedStringKey(text)).font(.caption2).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
    }
    /// "Set up" until it is done, then a checkmark that reopens it.
    @ViewBuilder private func setupControl(done: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if done { Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(.green).frame(width: 44, height: 44) }
            else { Text("Set up") }
        }.font(.caption).frame(minHeight: 44)
            .accessibilityLabel(done ? "\(label) is set up" : "Set up \(label)")
    }
    private var offloadSubtitle: String {
        offload.backgrounded ? "App is in the background. iOS may pause detection" : "Same Wi-Fi as the comma. Display only"
    }
    private func detectorOffloadState() -> (String, Color) {
        if offload.backgrounded { return ("Backgrounded", .orange) }
        if offload.announced.hasPrefix("comma refused") { return ("Comma refused", .red) }
        if offload.announced.hasPrefix("comma has") {
            if let last = offload.lastReply, Date().timeIntervalSince(last) < 3 { return ("Answering · " + String(format: "%.0f ms", offload.avgMs), .green) }
            return ("Connected · waiting", .yellow)
        }
        return (offload.announced.isEmpty ? "Starting" : "Waiting for comma", .orange)
    }
    private var offloadPill: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let state = detectorOffloadState()
            HStack(spacing: 5) {
                Circle().fill(state.1).frame(width: 7, height: 7)
                Text(state.0).font(.caption2.weight(.semibold)).lineLimit(1)
            }.padding(.horizontal, 9).padding(.vertical, 4).background(state.1.opacity(0.16), in: Capsule())
        }
    }
    private func detailLine(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(muted)
            Text(value).font(.caption2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func toggleRow(_ symbol: String, title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        row(symbol, title: title, subtitle: subtitle) {
            Toggle(LocalizedStringKey(title), isOn: isOn).labelsHidden()
        }
    }
    private func row<Control: View>(_ symbol: String, title: String, subtitle: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).accessibilityHidden(true).foregroundStyle(accent).frame(width: rowIconWidth)
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(title)).font(.footnote.weight(.medium))
                Text(LocalizedStringKey(subtitle)).font(.caption2).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            control().fixedSize(horizontal: true, vertical: false)
        }.padding(.horizontal, 13).padding(.vertical, 6).frame(minHeight: 56)
    }
}

private struct ConnectionOrbit: View {
    let route: String
    let pairing: Bool
    @Environment(\.reduceGalacticalMotion) private var reduceMotion
    private let purple = Color(red: 0.68, green: 0.48, blue: 0.96)
    var body: some View {
        ZStack {
            Ellipse().stroke(purple.opacity(0.5), lineWidth: 1).frame(width: 232, height: 64).rotationEffect(.degrees(12)).position(x: 132, y: 48)
            Ellipse().stroke(purple.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                .frame(width: 258, height: 76).rotationEffect(.degrees(-9)).position(x: 132, y: 48)
            Image("StarPilotMark").resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.6)))
                .shadow(color: purple.opacity(0.5), radius: 12).frame(width: 86, height: 86).position(x: 132, y: 43)
            node("ConnectionWiFi", angle: 155, active: route == "Local Wi-Fi")
            node("ConnectionBluetooth", angle: 110, active: route == "Bluetooth" || pairing)
            node("ConnectionNetwork", angle: -25, active: route == "Tunnel")
        }.frame(width: 264, height: 88).accessibilityHidden(true)
    }
    private func orbitPoint(_ angle: Double) -> CGPoint {
        let theta = angle * .pi / 180, rotation = 12.0 * .pi / 180
        let x = 132 + 116 * cos(theta) * cos(rotation) - 32 * sin(theta) * sin(rotation)
        let y = 48 + 116 * cos(theta) * sin(rotation) + 32 * sin(theta) * cos(rotation)
        return CGPoint(x: x, y: y)
    }
    private func node(_ symbol: String, angle: Double, active: Bool) -> some View {
        return Image(symbol).renderingMode(.template).resizable().scaledToFit().frame(width: 15, height: 15).foregroundStyle(active ? Color.white : Color.white.opacity(0.65))
            .frame(width: 30, height: 30).background(Color(red: 0.09, green: 0.075, blue: 0.15), in: Circle())
            .overlay(Circle().stroke(Color.white.opacity(active ? 0.75 : 0.4)))
            .overlay {
                if active && !route.isEmpty {
                    Circle().stroke(purple.opacity(0.8), lineWidth: 1.5).padding(-3)
                }
            }
            .shadow(color: purple.opacity(active ? 0.65 : 0), radius: 7)
            .scaleEffect(active ? 1.1 : 1)
            .animation(reduceMotion ? nil : CompanionMotion.selection, value: active)
            .position(orbitPoint(angle))
    }
}


private struct TunnelSetupView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var loginURL: URL?
    @State private var showScanner = false
    @State private var error = ""
    @State private var saving = false
    @State private var loginTask: Task<Void, Never>?
    @State private var store = WKWebsiteDataStore.nonPersistent()

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let loginURL {
                    TunnelLoginView(url: loginURL, store: store, diagnostic: { model.connectionLog.record("Tunnel login: " + $0) })
                    Text("Sign in above, then tap Use tunnel. Enter your Galaxy password on this page. The app remembers your sign-in, not your password.").font(.footnote).padding(.horizontal)
                    Button(saving ? "Verifying…" : "Use tunnel") {
                        saving = true; error = ""
                        loginTask = Task { @MainActor in
                            defer { saving = false }
                            model.connectionLog.record("Tunnel login: Use tunnel tapped; checking session cookie")
                            let cookies = await store.httpCookieStore.allCookies()
                            let cookie = TunnelTransport.loginCookie(cookies, url: loginURL)
                            let sessions = cookies.filter { $0.name == "galaxy_session" }
                            let secure = sessions.filter(\.isSecure).count
                            let expired = sessions.filter { $0.expiresDate.map { $0 <= Date() } ?? false }.count
                            model.connectionLog.record("Tunnel login: cookie check; session count=\(sessions.count); secure=\(secure); expired=\(expired); usable=\(cookie != nil)")
                            guard let cookie else {
                                model.connectionLog.record("Tunnel login rejected: no valid secure unexpired session cookie")
                                error = "Finish signing in to Galaxy first."; return
                            }
                            do {
                                try await model.acceptTunnel(url: loginURL, cookie: cookie.value)
                                try Task.checkCancellation()
                                dismiss()
                            } catch {
                                model.connectionLog.record("Tunnel login verification failed; cancelled=\(Task.isCancelled); \(LANTransport.failureCode(error))")
                                if !Task.isCancelled { self.error = error.localizedDescription }
                            }
                        }
                    }.buttonStyle(.borderedProminent).disabled(saving).padding(.bottom)
                } else {
                    Form {
                        Section {
                            TextField("https://galaxy.firestar.link/…", text: $address).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                            Button {
                                Task { @MainActor in
                                    guard DataScannerViewController.isSupported else { error = "QR scanning isn’t supported on this device. Paste your Galaxy link instead."; return }
                                    let allowed = await AVCaptureDevice.requestAccess(for: .video)
                                    guard allowed else { error = "Allow camera access in iPhone Settings to scan, or paste your Galaxy link instead."; return }
                                    guard DataScannerViewController.isAvailable else { error = "Camera unavailable. Try again or paste your Galaxy link."; return }
                                    error = ""; showScanner = true
                                }
                            } label: { Label("Scan comma’s QR code", systemImage: "qrcode.viewfinder") }
                            Button("Sign in") {
                                guard let url = TunnelTransport.endpoint(address) else { error = "Paste your full Galaxy link, including its 16-character code."; return }
                                model.connectionLog.record("Tunnel login started from entered link")
                                error = ""; loginURL = url
                            }
                            if model.transport.connected {
                                Button(model.loadingLegacyURL ? "Getting link…" : "Get link from comma") {
                                    Task {
                                        if let url = await model.fetchLegacyURL() {
                                            address = url.absoluteString
                                            error = ""
                                        } else {
                                            error = model.legacyMessage
                                        }
                                    }
                                }.disabled(model.loadingLegacyURL)
                            }
                        } header: { Text("Your Galaxy link") } footer: { Text("Scan the Galaxy QR code on comma or paste its private link, then sign in with your Galaxy password. Connect over Bluetooth or Local Wi-Fi when setting up Tunnel so the app can confirm the link with your comma. Both phone and comma need internet for Tunnel. Automatic uses your saved connection order.") }
                        if model.tunnel.credential != nil {
                            Section { Button("Forget saved tunnel", role: .destructive) { model.forgetTunnel(); address = "" } }
                        }
                    }
                }
                if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(.red).padding() }
            }.navigationTitle("Galaxy tunnel").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
                .sheet(isPresented: $showScanner) {
                    NavigationStack {
                        GalaxyQRScanner { value in
                            guard let url = TunnelTransport.endpoint(value) else {
                                error = "That isn’t a Galaxy tunnel link. Scan the Galaxy link QR code on comma."; showScanner = false; return
                            }
                            model.connectionLog.record("Tunnel login started from Galaxy QR")
                            address = url.absoluteString; error = ""; showScanner = false; loginURL = url
                        } failed: { message in error = message + " Paste your Galaxy link instead."; showScanner = false }
                        .navigationTitle("Scan Galaxy link").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showScanner = false } } }
                    }
                }
                .onAppear { address = model.tunnel.credential?.url ?? "" }
                .onDisappear { loginTask?.cancel() }
        }
    }
}

private struct TunnelLoginView: UIViewRepresentable {
    let url: URL
    let store: WKWebsiteDataStore
    let diagnostic: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(diagnostic: diagnostic) }
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: url))
        return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    final class Coordinator: NSObject, WKNavigationDelegate {
        let diagnostic: (String) -> Void
        private var attempt = 0
        private var started = ProcessInfo.processInfo.systemUptime
        init(diagnostic: @escaping (String) -> Void) { self.diagnostic = diagnostic }
        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            attempt += 1; started = ProcessInfo.processInfo.systemUptime
            diagnostic("navigation #\(attempt) started")
        }
        func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
            diagnostic("navigation #\(attempt) redirected")
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if let response = navigationResponse.response as? HTTPURLResponse {
                diagnostic("navigation #\(attempt) response: HTTP \(response.statusCode); main frame=\(navigationResponse.isForMainFrame); displayable=\(navigationResponse.canShowMIMEType)")
            }
            decisionHandler(.allow)
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            diagnostic("navigation #\(attempt) finished; elapsed=\(String(format: "%.3f", ProcessInfo.processInfo.systemUptime - started))s")
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            diagnostic("navigation #\(attempt) failed before page load: " + LANTransport.failureCode(error))
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            diagnostic("navigation #\(attempt) failed: " + LANTransport.failureCode(error))
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            diagnostic("web content process terminated")
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url, url.scheme == "https", url.host == "galaxy.firestar.link",
                  url.port == nil, url.user == nil, url.password == nil else {
                diagnostic("navigation blocked: destination outside allowed HTTPS Galaxy host")
                decisionHandler(.cancel); return
            }
            decisionHandler(.allow)
        }
    }
}

private struct GalaxyQRScanner: UIViewControllerRepresentable {
    let scanned: (String) -> Void
    let failed: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced, recognizesMultipleItems: false, isGuidanceEnabled: true, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }
    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        guard !scanner.isScanning, !context.coordinator.finished else { return }
        do { try scanner.startScanning() }
        catch { context.coordinator.finish(error: "Couldn’t start the camera.") }
    }
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let parent: GalaxyQRScanner
        var finished = false
        init(parent: GalaxyQRScanner) { self.parent = parent }
        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !finished else { return }
            for item in addedItems {
                if case .barcode(let code) = item, let value = code.payloadStringValue {
                    finished = true; scanner.stopScanning(); parent.scanned(value); return
                }
            }
        }
        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            finish(error: "Camera unavailable.")
        }
        func finish(error: String) {
            guard !finished else { return }; finished = true
            DispatchQueue.main.async { self.parent.failed(error) }
        }
    }
}
