import Foundation

/// The car as last seen by this iPhone, kept so its spot is there when the comma is asleep.
@MainActor
final class CarStore: ObservableObject {
    static let shared = CarStore()

    @Published private(set) var status: CarStatus?
    var transport: (any GalaxyRequestTransport)?
    private var refreshing = false
    private var generation = 0
    private var lastRefresh = Date.distantPast
    private var lastStats = Date.distantPast
    private var usesOlderPages = false
    private static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("last-car.json")

    init() { status = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode(CarStatus.self, from: $0) } }

    var live: Bool { transport?.connected == true && status.map { Date().timeIntervalSince1970 - $0.seen < 60 } == true }

    func tick(watching: Bool) {
        guard transport?.connected == true, !refreshing else { return }
        let interval: TimeInterval = !watching ? 120 : status?.driving == true ? 5 : 15
        guard Date().timeIntervalSince(lastRefresh) >= interval else { return }
        Task { await refresh() }
    }

    func refresh() async {
        guard let transport, transport.connected, !refreshing else { return }
        refreshing = true
        lastRefresh = Date()
        defer { refreshing = false }
        let started = generation
        guard let new = await read(transport), generation == started else { return }
        status = new.keeping(status)
        save()
    }

    private func read(_ transport: any GalaxyRequestTransport) async -> CarStatus? {
        func get(_ path: String) async -> BridgeResponse? { try? await transport.request(path: path, method: "GET", headers: [:], body: Data()) }
        if !usesOlderPages {
            guard let response = await get("/api/home/status") else { return nil }
            if response.status == 200 { return CarStatus.home(response.bodyData, now: Date().timeIntervalSince1970) }
            guard response.status == 404 else { return nil }
            usesOlderPages = true
        }
        guard let state = await get("/api/device/state"), state.status == 200 else {
            usesOlderPages = false
            return nil
        }
        var stats: Data?
        if Date().timeIntervalSince(lastStats) > 120, let response = await get("/api/drives/stats"), response.status == 200 {
            stats = response.bodyData
            lastStats = Date()
        }
        return CarStatus.older(state: state.bodyData, stats: stats, now: Date().timeIntervalSince1970)
    }

    func forget() {
        generation += 1
        status = nil
        usesOlderPages = false
        lastRefresh = .distantPast; lastStats = .distantPast
        try? FileManager.default.removeItem(at: Self.file)
    }

    private func save() {
        guard let status, let data = try? JSONEncoder().encode(status) else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var file = Self.file, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }

    #if targetEnvironment(simulator)
    func preview(_ status: CarStatus) { self.status = status; lastRefresh = .distantFuture }
    #endif
}
