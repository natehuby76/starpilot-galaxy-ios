import Foundation
import Network
import CoreML
import ImageIO
import UIKit
import SwiftUI
import CryptoKit

let magic: [UInt8] = [0x53, 0x50, 0x4F, 0x31]
let partSize = 1200
let scoreLogit: Float = -0.62
let maxRows = 120
let shownClasses = [0, 1, 2, 3, 4, 5, 10, 11]

struct DetectorModelFile: Codable { let path: String; let sha256: String; let size: Int; let url: String }
struct DetectorModelEntry: Codable, Identifiable {
    let id: String; let name: String; let version: String; let files: [DetectorModelFile]
    var description: String? = nil
    var recommended: Bool? = nil
    var scores: [String: Double]? = nil
    var released: String? = nil
    var sizeBytes: Int { files.reduce(0) { $0 + $1.size } }
}
struct DetectorCatalog: Codable { let manifest_version: Int; let models: [DetectorModelEntry] }

final class DetectorModelStore: ObservableObject {
    static let shared = DetectorModelStore()
    static let catalogURL = URL(string: "https://huggingface.co/Natehuby76/starpilot-render-detector/resolve/main/coreml/detector_models_v1.json")!
    static let selectionKey = "galaxy.app.detectorModel"
    static let bundledID = "bundled"
    static let bundledName = "Lookout Big (bundled)"
    @Published var entries: [DetectorModelEntry] = []
    @Published var status = ""
    @Published var busy = false
    @Published var activeID: String?
    @Published var progress = 0.0
    @Published var selected = UserDefaults.standard.string(forKey: DetectorModelStore.selectionKey) ?? DetectorModelStore.bundledID

    private static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DetectorModels", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()
    private static var catalogCache: URL { root.appendingPathComponent("catalog.json") }

    private init() {
        if let data = try? Data(contentsOf: Self.catalogCache), let catalog = Self.validate(data) { entries = catalog.models }
    }

    static func safeID(_ value: String) -> Bool { !value.isEmpty && value.count <= 64 && value.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." } && !value.hasPrefix(".") }
    static func safePath(_ value: String) -> Bool {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        return !value.isEmpty && !value.hasPrefix("/") && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    static func validate(_ data: Data) -> DetectorCatalog? {
        guard data.count < 1_000_000, let catalog = try? JSONDecoder().decode(DetectorCatalog.self, from: data), catalog.manifest_version == 1 else { return nil }
        let models = catalog.models.filter { entry in
            safeID(entry.id) && safeID(entry.version) && entry.id != bundledID && !entry.files.isEmpty && entry.files.count <= 16
                && entry.files.allSatisfy { f in
                    safePath(f.path) && f.size > 0 && f.size < 400_000_000 && f.sha256.count == 64 && f.sha256.allSatisfy(\.isHexDigit)
                        && URL(string: f.url).map { $0.scheme == "https" && $0.host == "huggingface.co" } == true
                }
        }
        return DetectorCatalog(manifest_version: 1, models: models)
    }

    private static func compiledURL(_ entry: DetectorModelEntry) -> URL { root.appendingPathComponent("\(entry.id)-\(entry.version).mlmodelc", isDirectory: true) }
    func isInstalled(_ entry: DetectorModelEntry) -> Bool { FileManager.default.fileExists(atPath: Self.compiledURL(entry).path) }

    static func selectedModel() -> (url: URL, name: String) {
        let bundled = (Bundle.main.url(forResource: "StarPilotDetector", withExtension: "mlmodelc")!, bundledName)
        let id = UserDefaults.standard.string(forKey: selectionKey) ?? bundledID
        guard id != bundledID, let data = try? Data(contentsOf: catalogCache), let catalog = validate(data),
              let entry = catalog.models.first(where: { $0.id == id }), FileManager.default.fileExists(atPath: compiledURL(entry).path) else { return bundled }
        return (compiledURL(entry), entry.name)
    }

    private func say(_ text: String) async { await MainActor.run { status = text } }

    func refresh() async {
        do {
            var request = URLRequest(url: Self.catalogURL, timeoutInterval: 15)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if http.statusCode == 404 { await say("No model catalog published yet"); return }
            guard http.statusCode == 200, let catalog = Self.validate(data) else { await say("Model catalog unreadable (HTTP \(http.statusCode))"); return }
            try data.write(to: Self.catalogCache, options: .atomic)
            await MainActor.run { entries = catalog.models; status = catalog.models.isEmpty ? "Catalog has no models" : "\(catalog.models.count) model(s) available" }
        } catch { await say("Model catalog offline") }
    }

    private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func use(_ entry: DetectorModelEntry?) async {
        guard let entry else { select(Self.bundledID); await say("Using the bundled model"); return }
        guard isInstalled(entry) else { return }
        select(entry.id)
        await say("Using \(entry.name)")
    }

    func download(_ entry: DetectorModelEntry) async {
        guard !busy else { return }
        await MainActor.run { busy = true; activeID = entry.id; progress = 0 }
        let ok = await install(entry)
        await MainActor.run { busy = false; activeID = nil; progress = 0 }
        if ok { select(entry.id) }
    }

    func delete(_ entry: DetectorModelEntry) async {
        try? FileManager.default.removeItem(at: Self.compiledURL(entry))
        if UserDefaults.standard.string(forKey: Self.selectionKey) == entry.id { select(Self.bundledID) }
        await say("Deleted \(entry.name)")
        await MainActor.run { objectWillChange.send() }
    }

    private func select(_ id: String) {
        UserDefaults.standard.set(id, forKey: Self.selectionKey)
        DispatchQueue.main.async { self.selected = id; DetectorOffloadService.shared.reloadModel() }
    }

    private final class Watch { var token: NSKeyValueObservation? }

    private func fetch(_ url: URL, _ onFraction: @escaping (Double) -> Void) async throws -> (URL, URLResponse) {
        try await withCheckedThrowingContinuation { cont in
            let watch = Watch()
            let task = URLSession.shared.downloadTask(with: url) { temp, response, error in
                watch.token?.invalidate()
                if let error { cont.resume(throwing: error); return }
                guard let temp, let response else { cont.resume(throwing: URLError(.badServerResponse)); return }
                let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                do { try FileManager.default.moveItem(at: temp, to: keep); cont.resume(returning: (keep, response)) } catch { cont.resume(throwing: error) }
            }
            watch.token = task.progress.observe(\.fractionCompleted) { p, _ in onFraction(p.fractionCompleted) }
            task.resume()
        }
    }

    private func install(_ entry: DetectorModelEntry) async -> Bool {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("detector-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: work) }
        let total = Double(max(entry.sizeBytes, 1))
        var done = 0.0
        do {
            let package = work.appendingPathComponent("model.mlpackage", isDirectory: true)
            try fm.createDirectory(at: package, withIntermediateDirectories: true)
            for file in entry.files {
                await say("Downloading \(entry.name)")
                let base = done
                let (temp, response) = try await fetch(URL(string: file.url)!) { fraction in
                    DispatchQueue.main.async { self.progress = (base + fraction * Double(file.size)) / total }
                }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { try? fm.removeItem(at: temp); await say("Download failed for \(file.path)"); return false }
                let size = (try fm.attributesOfItem(atPath: temp.path)[.size] as? Int) ?? -1
                guard size == file.size, try Self.sha256(of: temp) == file.sha256.lowercased() else { try? fm.removeItem(at: temp); await say("Download failed verification: \(file.path)"); return false }
                let dest = package.appendingPathComponent(file.path)
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: temp, to: dest)
                done += Double(file.size)
            }
            await say("Compiling \(entry.name) for this iPhone")
            await MainActor.run { progress = 1 }
            let compiled = try await MLModel.compileModel(at: package)
            let final = Self.compiledURL(entry)
            try? fm.removeItem(at: final)
            try fm.moveItem(at: compiled, to: final)
            await say("\(entry.name) ready")
            return true
        } catch { await say("Install failed: \(error.localizedDescription)"); return false }
    }
}

struct DetectorModelList: View {
    let accent: Color
    let muted: Color
    @ObservedObject private var store = DetectorModelStore.shared
    @State private var confirming: String?

    private func mb(_ bytes: Int) -> String { String(format: "%.0f MB", Double(bytes) / 1_048_576) }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 10, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.2), in: Capsule()).foregroundStyle(color)
    }

    var body: some View {
        VStack(spacing: 0) {
            line(id: DetectorModelStore.bundledID, name: "Lookout Big", detail: "Ships with the app. Fallback if a download fails.", tags: [("Bundled", .gray)], installed: true, entry: nil)
            ForEach(store.entries) { entry in
                Divider().overlay(accent.opacity(0.12)).padding(.leading, 13)
                line(id: entry.id, name: entry.name, detail: detail(entry), tags: tags(entry), installed: store.isInstalled(entry), entry: entry)
            }
            Divider().overlay(accent.opacity(0.12)).padding(.leading, 13)
            HStack {
                Text(store.status.isEmpty ? "Model list" : store.status).font(.caption2).foregroundStyle(muted)
                Spacer()
                Button("Refresh") { Task { await store.refresh() } }.font(.caption2.weight(.semibold)).tint(accent).disabled(store.busy)
            }.padding(.horizontal, 13).padding(.vertical, 8)
        }
        .task { await store.refresh() }
    }

    private func tags(_ entry: DetectorModelEntry) -> [(String, Color)] {
        var result: [(String, Color)] = []
        if entry.recommended == true { result.append(("Recommended", accent)) }
        if store.isInstalled(entry) { result.append(("Downloaded", .blue)) }
        return result
    }

    private func detail(_ entry: DetectorModelEntry) -> String {
        var parts: [String] = []
        if let text = entry.description, !text.isEmpty { parts.append(text) }
        var facts = [mb(entry.sizeBytes), "v" + entry.version]
        facts += (entry.scores ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key) \(String(format: "%.2f", $0.value))" }
        parts.append(facts.joined(separator: " · "))
        return parts.joined(separator: "\n")
    }

    private func line(id: String, name: String, detail: String, tags: [(String, Color)], installed: Bool, entry: DetectorModelEntry?) -> some View {
        let active = store.selected == id && (entry == nil || installed)
        let working = store.activeID == id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(name).font(.footnote.weight(.medium))
                        ForEach(Array(tags.enumerated()), id: \.offset) { tag($0.element.0, $0.element.1) }
                    }
                    Text(detail).font(.caption2).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if active {
                    Label("Active", systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(.green).labelStyle(.titleAndIcon)
                } else if !working {
                    if let entry, !installed {
                        Button("Download") { Task { await store.download(entry) } }.buttonStyle(.bordered).tint(accent).controlSize(.small).disabled(store.busy)
                    } else {
                        Button("Use") { Task { await store.use(entry) } }.buttonStyle(.bordered).tint(accent).controlSize(.small).disabled(store.busy)
                    }
                }
                if let entry, installed, !working {
                    if confirming == id {
                        Button("Delete?") { confirming = nil; Task { await store.delete(entry) } }.buttonStyle(.bordered).tint(.red).controlSize(.small)
                    } else {
                        Button { confirming = id } label: { Image(systemName: "trash") }.buttonStyle(.plain).foregroundStyle(muted).disabled(store.busy)
                    }
                }
            }
            if working { ProgressView(value: store.progress).tint(accent) }
        }.padding(.horizontal, 13).padding(.vertical, 8)
    }
}

final class DetectorOffloadService: ObservableObject {
    static let shared = DetectorOffloadService()
    private var started = false

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in self?.backgrounded = true }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in self?.backgrounded = false; self?.reopenSocket("returned to foreground") }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.applyPreference() }
    }
    @Published var status = "starting"
    @Published var addresses = ""
    @Published var announced = ""
    @Published var backgrounded = false
    @Published var avgMs = 0.0
    @Published var replies = 0
    @Published var lastReply: Date?
    @Published var roadStatus = "off"
    weak var transport: PreferredTransport?
    var onEvent: ((String) -> Void)?
    private var announceTask: Task<Void, Never>?
    private var announcedHost = ""
    private var announcedModel = ""
    private var lastAnnounce = Date.distantPast
    private var modelStore: MLModel?
    private let modelLock = NSLock()
    private var model: MLModel? {
        get { modelLock.lock(); defer { modelLock.unlock() }; return modelStore }
        set { modelLock.lock(); modelStore = newValue; modelLock.unlock() }
    }
    private let loadQueue = DispatchQueue(label: "galaxy.offload.model", qos: .userInitiated)
    private var loadGeneration = 0
    private var boundInterface: String?
    private let loopLock = NSLock()
    private var loopGenerationStore = 0
    private var loopGeneration: Int {
        get { loopLock.lock(); defer { loopLock.unlock() }; return loopGenerationStore }
        set { loopLock.lock(); loopGenerationStore = newValue; loopLock.unlock() }
    }
    private var current: UInt32 = 0
    private var doneSeq: UInt32?
    private var dups = 0
    private var parts: [Int: Data] = [:]
    private var partCount = 0
    private var sentNs: UInt64 = 0
    private var firstArrival = Date()
    private var frames = 0
    private var totalMs = 0.0
    private let roadQueue = DispatchQueue(label: "galaxy.road.mask", qos: .userInitiated)
    private let roadLock = NSLock()
    private var roadBusy = false
    private var roadModel: MLModel?
    private var roadFrame = 0, roadRuns = 0, roadSkipped = 0, roadSentPackets = 0, roadErr = 0
    private var roadMsTotal = 0.0
    private var lastPlanes: ([UInt8], [UInt8], [UInt8])?
    private var announcedRoad = false
    private var linkTicks = 0, linkLast = CFAbsoluteTimeGetCurrent(), linkWorst = 0.0, linkSum = 0.0
    private var link: CADisplayLink?
    private var rx = 0, bad = 0, inferFail = 0, sendErr = 0, sent = 0, dropped = 0, firstErr = ""

    func applyPreference() {
        if UserDefaults.standard.bool(forKey: AppPreference.detectorOffload) {
            start()
            if started, sock >= 0 { if roadWanted { startDisplayMonitor() } else if link != nil { link?.invalidate(); link = nil } }
        } else { stop() }
    }

    @Published var modelName = DetectorModelStore.bundledName

    private func loadModel() -> Bool {
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .cpuAndNeuralEngine
        let pick = DetectorModelStore.selectedModel()
        do {
            model = try MLModel(contentsOf: pick.url, configuration: cfg)
            DispatchQueue.main.async { self.modelName = pick.name; self.onEvent?("model loaded: \(pick.name)") }
            return true
        } catch {
            if let url = Bundle.main.url(forResource: "StarPilotDetector", withExtension: "mlmodelc"), let fallback = try? MLModel(contentsOf: url, configuration: cfg) {
                model = fallback
                DispatchQueue.main.async { self.modelName = DetectorModelStore.bundledName + " (fallback)"; self.onEvent?("model \(pick.name) failed to load, using \(DetectorModelStore.bundledName) (fallback)") }
                return true
            }
            let message = "model error \(error)"
            DispatchQueue.main.async { self.stop(); self.status = message }
            return false
        }
    }

    func reloadModel() { if started { loadQueue.async { [weak self] in _ = self?.loadModel() } } }

    func refreshAddresses() { addresses = localAddresses().joined(separator: "\n") }

    func stop() {
        guard started else { return }
        started = false
        loopGeneration += 1
        if sock >= 0 { close(sock); sock = -1 }
        boundInterface = nil
        status = "off"
        announceTask?.cancel(); announceTask = nil
        stopRoad()
        announcedHost = ""; announcedModel = ""; lastAnnounce = .distantPast
        announced = ""
        Task { @MainActor in await self.post(["enabled": false]) }
    }

    @MainActor private func post(_ fields: [String: Any]) async -> Int? {
        guard let transport, transport.connected, let body = try? JSONSerialization.data(withJSONObject: fields) else { return nil }
        return try? await transport.request(path: "/api/companion/offload", method: "POST", headers: ["Content-Type": "application/json"], body: body).status
    }

    @MainActor private func announce() async {
        let typed = (UserDefaults.standard.string(forKey: "galaxy.app.offloadHostOverride") ?? "").trimmingCharacters(in: .whitespaces)
        let manual = !typed.isEmpty && typed.allSatisfy { $0.isNumber || $0 == "." || $0 == ":" } ? (typed.contains(":") ? typed : typed + ":5601") : nil
        if let wanted = offloadInterface(), wanted != boundInterface { reopenSocket("network interface changed to \(wanted)") }
        guard let host = manual ?? offloadInterface().flatMap({ name in localAddresses().first(where: { $0.hasPrefix(name + " ") }).map { String($0.dropFirst(name.count + 1)) + ":5601" } }) else {
            announced = "no Wi-Fi address"; announcedHost = ""; return
        }
        let road = ((UserDefaults.standard.object(forKey: AppPreference.roadMask) as? Bool) ?? true)
        let model = modelName
        if host == announcedHost, road == announcedRoad, model == announcedModel, Date().timeIntervalSince(lastAnnounce) < 30 { return }
        guard let code = await post(DetectorAnnounce.body(host: host, roadMask: road, model: model)) else { announced = "waiting for comma"; return }
        if code == 200 {
            if model != announcedModel { onEvent?("comma told model: \(model)") }
            announcedHost = host; announcedRoad = road; announcedModel = model; lastAnnounce = Date(); announced = "comma has \(host)"
        } else { announced = "comma refused: HTTP \(code)" }
    }

    func start() {
        guard !started else { return }
        started = true
        addresses = localAddresses().joined(separator: "\n")
        status = "loading model"
        loadGeneration += 1
        let generation = loadGeneration
        loadQueue.async { [weak self] in
            guard let self else { return }
            let loaded = self.loadModel()
            DispatchQueue.main.async {
                guard loaded, self.started, generation == self.loadGeneration, self.sock < 0 else { return }
                self.beginListening()
            }
        }
    }

    private func beginListening() {
        guard openSocket() else { started = false; return }
        if roadWanted { startDisplayMonitor() }
        announceTask = Task { @MainActor in
            while !Task.isCancelled {
                await self.announce()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func offloadInterface() -> String? {
        let names = localAddresses().map { String($0.split(separator: " ")[0]) }.filter { !$0.hasPrefix("pdp") }
        return names.contains("en0") ? "en0" : names.first
    }

    private func openSocket() -> Bool {
        let name = offloadInterface()
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { status = "socket failed \(errno)"; return false }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var buf: Int32 = 2 * 1024 * 1024
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &buf, socklen_t(MemoryLayout<Int32>.size))
        var wait = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        if name == "en0" {
            var wifi = if_nametoindex("en0")
            if wifi != 0 { setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &wifi, socklen_t(MemoryLayout<UInt32>.size)) }
        }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(5601).bigEndian
        addr.sin_addr.s_addr = INADDR_ANY
        let rc = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard rc == 0 else { let code = errno; close(fd); status = "bind failed \(code)"; return false }
        boundInterface = name
        loopGeneration += 1
        let generation = loopGeneration
        sock = fd
        status = "listening on 5601"
        Thread.detachNewThread { [weak self] in self?.loop(fd, generation) }
        return true
    }

    func reopenSocket(_ reason: String) {
        guard started, sock >= 0 else { return }
        loopGeneration += 1
        close(sock); sock = -1
        announcedHost = ""; announcedModel = ""; lastAnnounce = .distantPast
        if !openSocket() { status = status + " after " + reason; started = false; announceTask?.cancel(); announceTask = nil }
    }

    private var sock: Int32 = -1

    private func loop(_ fd: Int32, _ generation: Int) {
        var pkt = [UInt8](repeating: 0, count: 4096)
        while started && generation == loopGeneration {
            var from = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &pkt, pkt.count, 0, $0, &len) } }
            if n < 0 {
                let code = errno
                if code == EAGAIN || code == EWOULDBLOCK || code == EINTR { continue }
                if code == EBADF || code == ENOTSOCK {
                    if started && generation == loopGeneration {
                        DispatchQueue.main.async { if generation == self.loopGeneration { self.reopenSocket("socket was closed") } }
                    }
                    break
                }
                usleep(50_000)
                continue
            }
            if n == 0 { continue }
            // This detached thread has no run loop to drain Core ML temporaries.
            autoreleasepool {
                handle(Data(pkt[0..<n]), from)
            }
        }
    }

    private func reply(_ out: Data, _ to: sockaddr_in) {
        var dest = to
        let n = out.withUnsafeBytes { raw in
            withUnsafePointer(to: &dest) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(sock, raw.baseAddress, out.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        }
        if n < 0 { sendErr += 1; firstErr = "send errno \(errno)" } else { sent += 1 }
    }

    private func report() {
        let m = "rx \(rx) bad \(bad) inferFail \(inferFail) sent \(sent) sendErr \(sendErr) drop \(dropped) dup \(dups) frames \(frames) avg \(String(format: "%.1f", frames > 0 ? totalMs / Double(frames) : 0)) ms dec/pack/pred/rows \(String(format: "%.1f/%.1f/%.1f/%.1f", frames > 0 ? tDec * 1000 / Double(frames) : 0, frames > 0 ? tPack * 1000 / Double(frames) : 0, frames > 0 ? tPred * 1000 / Double(frames) : 0, frames > 0 ? tRows * 1000 / Double(frames) : 0)) \(firstErr)"
        DispatchQueue.main.async { self.status = m }
    }

    private func handle(_ d: Data, _ from: sockaddr_in) {
        rx += 1
        if rx % 10 == 1 { report() }
        guard d.count >= 24, Array(d[0..<4]) == magic, d[4] == 1 else { bad += 1; return }
        let idx = Int(d.u16(6)), count = Int(d.u16(8))
        let seq = d.u32(10)
        if seq == doneSeq { dups += 1; return }
        if seq != current {
            if seq < current && current - seq < 1000 { return }
            current = seq; parts = [:]; partCount = count; sentNs = d.u64(14); firstArrival = Date()
        }
        parts[idx] = d.subdata(in: 22..<d.count)
        guard parts.count == partCount else { return }
        var blob = Data()
        for i in 0..<partCount { guard let p = parts[i] else { return }; blob.append(p) }
        parts = [:]
        if Date().timeIntervalSince(firstArrival) > 0.14 { dropped += 1; doneSeq = seq; return }
        let t0 = Date()
        guard let rows = infer(blob) else { inferFail += 1; firstErr = "infer failed blob \(blob.count)"; report(); return }
        let ms = Date().timeIntervalSince(t0) * 1000
        var out = Data(magic)
        out.append(2); out.append(0)
        out.append(le32(seq)); out.append(le64(sentNs))
        out.append(lef(Float(ms)))
        out.append(lef(Float(Date().timeIntervalSince(firstArrival) * 1000)))
        out.append(le16(UInt16(rows.count)))
        for r in rows { out.append(r) }
        reply(out, from)
        scheduleRoad(seq, sentNs, from)
        doneSeq = seq
        frames += 1; totalMs += ms
        let avg = totalMs / Double(frames), done = frames
        DispatchQueue.main.async { self.avgMs = avg; self.replies = done; self.lastReply = Date() }
        if frames % 15 == 0 { report() }
    }

    private func gray(_ data: Data, _ w: Int, _ h: Int) -> [UInt8]? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
              img.width == w, img.height == h else { return nil }
        var px = [UInt8](repeating: 0, count: w * h)
        let ok = px.withUnsafeMutableBytes { p -> Bool in
            guard let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? px : nil
    }

    private var tDec = 0.0, tPack = 0.0, tPred = 0.0, tRows = 0.0

    private func infer(_ blob: Data) -> [Data]? {
        guard blob.count > 12 else { return nil }
        let yl = Int(blob.u32(0)), ul = Int(blob.u32(4)), vl = Int(blob.u32(8))
        guard 12 + yl + ul + vl == blob.count else { return nil }
        let t0 = CFAbsoluteTimeGetCurrent()
        let yd = blob.subdata(in: 12..<12 + yl), ud = blob.subdata(in: 12 + yl..<12 + yl + ul), vd = blob.subdata(in: 12 + yl + ul..<blob.count)
        var planes = [[UInt8]?](repeating: nil, count: 3)
        let lock = NSLock()
        let jobs: [(Data, Int, Int)] = [(yd, 640, 384), (ud, 320, 192), (vd, 320, 192)]
        DispatchQueue.concurrentPerform(iterations: 3) { k in
            let r = autoreleasepool { gray(jobs[k].0, jobs[k].1, jobs[k].2) }
            lock.lock(); planes[k] = r; lock.unlock()
        }
        guard let Y = planes[0], let U = planes[1], let V = planes[2], let model else { return nil }
        lastPlanes = (Y, U, V)
        let t1 = CFAbsoluteTimeGetCurrent()
        guard let arr = try? MLMultiArray(shape: [1, 6, 192, 320], dataType: .float16) else { return nil }
        let plane = 192 * 320
        let p = arr.dataPointer.bindMemory(to: Float16.self, capacity: 6 * plane)
        var tmp = [UInt8](repeating: 0, count: plane)
        Y.withUnsafeBufferPointer { yp in
            tmp.withUnsafeMutableBufferPointer { tp in
                for a in 0..<2 { for b in 0..<2 {
                    for i in 0..<192 {
                        let srow = yp.baseAddress! + (2 * i + a) * 640 + b
                        let drow = tp.baseAddress! + i * 320
                        for j in 0..<320 { drow[j] = srow[2 * j] }
                    }
                    convert(tp.baseAddress!, p + (a * 2 + b) * plane)
                } }
            }
        }
        U.withUnsafeBufferPointer { convert($0.baseAddress!, p + 4 * plane) }
        V.withUnsafeBufferPointer { convert($0.baseAddress!, p + 5 * plane) }
        let t2 = CFAbsoluteTimeGetCurrent()
        guard let o = try? model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["images": arr])),
              let r = o.featureValue(for: o.featureNames.first!)?.multiArrayValue else { return nil }
        let t3 = CFAbsoluteTimeGetCurrent()
        // Core ML can pad each 16-value prediction to a 32-value row.
        // Keep the wire index logical and use the physical stride for both reads.
        guard r.dataType == .float16, r.shape == [1, 5040, 16],
              r.strides[2].intValue == 1 else { return nil }
        let rowStride = r.strides[1].intValue
        guard rowStride >= 16 else { return nil }
        let q = r.dataPointer.assumingMemoryBound(to: Float16.self)
        var scored = [(Float, Int)]()
        for i in 0..<5040 {
            let base = q + i * rowStride
            var best = 0
            for k in 1..<12 where base[k] > base[best] { best = k }
            if shownClasses.contains(best), Float(base[best]) >= scoreLogit { scored.append((Float(base[best]), i)) }
        }
        scored.sort { $0.0 > $1.0 }
        var out = [Data]()
        for (_, i) in scored.prefix(maxRows) {
            var row = Data(capacity: 34)
            row.append(le16(UInt16(i)))
            let src = UnsafeRawBufferPointer(start: q + i * rowStride, count: 32)
            row.append(contentsOf: src)
            out.append(row)
        }
        let t4 = CFAbsoluteTimeGetCurrent()
        tDec += t1 - t0; tPack += t2 - t1; tPred += t3 - t2; tRows += t4 - t3
        return out
    }


    private var roadWanted: Bool { ((UserDefaults.standard.object(forKey: AppPreference.roadMask) as? Bool) ?? true) }

    private func loadRoad() -> MLModel? {
        if let roadModel { return roadModel }
        guard let url = Bundle.main.url(forResource: "YOLOPRoad", withExtension: "mlmodelc") else { return nil }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .cpuAndGPU
        roadModel = try? MLModel(contentsOf: url, configuration: cfg)
        return roadModel
    }

    private func stopRoad() {
        roadModel = nil
        link?.invalidate(); link = nil
        DispatchQueue.main.async { self.roadStatus = "off" }
    }

    private func scheduleRoad(_ seq: UInt32, _ sentNs: UInt64, _ from: sockaddr_in) {
        guard roadWanted, ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue, let planes = lastPlanes else { return }
        roadFrame += 1
        guard roadFrame % 3 == 0 else { return }
        roadLock.lock()
        if roadBusy { roadSkipped += 1; roadLock.unlock(); return }
        roadBusy = true
        roadLock.unlock()
        roadQueue.async { [self] in
            autoreleasepool { runRoad(planes, seq, sentNs, from) }
            roadLock.lock(); roadBusy = false; roadLock.unlock()
        }
    }

    private func runRoad(_ planes: ([UInt8], [UInt8], [UInt8]), _ seq: UInt32, _ sentNs: UInt64, _ from: sockaddr_in) {
        guard let model = loadRoad() else { roadErr += 1; publishRoad("road model missing"); return }
        let t0 = CFAbsoluteTimeGetCurrent()
        let S = RoadMask.size
        guard let arr = try? MLMultiArray(shape: [1, 3, NSNumber(value: S), NSNumber(value: S)], dataType: .float32) else { roadErr += 1; return }
        RoadMask.fillInput(arr.dataPointer.bindMemory(to: Float.self, capacity: 3 * S * S), y: planes.0, u: planes.1, v: planes.2)
        guard let o = try? model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["images": arr])),
              let drive = o.featureValue(for: "drive_area_seg")?.multiArrayValue,
              let lane = o.featureValue(for: "lane_line_seg")?.multiArrayValue else { roadErr += 1; publishRoad("road inference failed"); return }
        let driveOn = RoadPlane(drive), laneOn = RoadPlane(lane)
        let bits = RoadMask.pack(drive: { driveOn.on($0, $1) }, lane: { laneOn.on($0, $1) })
        let ms = Float((CFAbsoluteTimeGetCurrent() - t0) * 1000)
        let packets = RoadMask.packets(bits, magic: magic, seq: seq, sentNs: sentNs, ms: ms)
        for pkt in packets { reply(pkt, from) }
        let count = packets.count
        roadRuns += 1; roadMsTotal += Double(ms); roadSentPackets += count
        if roadRuns % 10 == 1 { publishRoad(nil) }
    }

    private func publishRoad(_ note: String?) {
        let avg = roadRuns > 0 ? roadMsTotal / Double(roadRuns) : 0
        let fps = linkTicks > 0 ? Double(linkTicks) / max(0.001, linkSum) : 0
        let m = note ?? String(format: "runs %d skipped %d err %d avg %.1f ms | display %.0f fps, worst frame %.0f ms", roadRuns, roadSkipped, roadErr, avg, fps, linkWorst * 1000)
        DispatchQueue.main.async { self.roadStatus = m }
    }

    private func startDisplayMonitor() {
        guard link == nil else { return }
        let l = CADisplayLink(target: DisplayTick { [weak self] in self?.tick() }, selector: #selector(DisplayTick.fire))
        l.add(to: .main, forMode: .common)
        link = l
    }

    private func tick() {
        let now = CFAbsoluteTimeGetCurrent(), dt = now - linkLast
        linkLast = now
        guard dt < 1 else { return }
        linkTicks += 1; linkSum += dt; linkWorst = max(linkWorst, dt)
        if linkSum >= 10 { if roadWanted { publishRoad(nil) }; linkTicks = 0; linkSum = 0; linkWorst = 0 }
    }

    @inline(__always) private func convert(_ src: UnsafePointer<UInt8>, _ dst: UnsafeMutablePointer<Float16>) {
        for k in 0..<(192 * 320) { dst[k] = Float16(src[k]) }
    }

    private func localAddresses() -> [String] {
        var res = [String](); var ifa: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifa) == 0, let first = ifa else { return res }
        defer { freeifaddrs(ifa) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let a = p.pointee
            guard a.ifa_addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(a.ifa_addr, socklen_t(a.ifa_addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let name = String(cString: a.ifa_name), ip = String(cString: host)
            if name.hasPrefix("en") || name.hasPrefix("bridge") || name.hasPrefix("pdp") { res.append("\(name) \(ip)") }
        }
        return res
    }
}

private struct RoadPlane {
    let pointer: UnsafeRawPointer
    let half: Bool
    let channel: Int, row: Int, column: Int
    init(_ array: MLMultiArray) {
        let strides = array.strides.map { $0.intValue }
        pointer = UnsafeRawPointer(array.dataPointer)
        half = array.dataType == .float16
        channel = strides[1]; row = strides[2]; column = strides[3]
    }
    @inline(__always) func on(_ y: Int, _ x: Int) -> Bool {
        let i0 = y * row + x * column, i1 = channel + i0
        if half { let q = pointer.assumingMemoryBound(to: Float16.self); return q[i1] > q[i0] }
        let q = pointer.assumingMemoryBound(to: Float.self); return q[i1] > q[i0]
    }
}

final class DisplayTick: NSObject {
    let body: () -> Void
    init(_ body: @escaping () -> Void) { self.body = body }
    @objc func fire() { body() }
}

extension Data {
    func u16(_ o: Int) -> UInt16 { UInt16(self[startIndex + o]) | UInt16(self[startIndex + o + 1]) << 8 }
    func u32(_ o: Int) -> UInt32 { UInt32(u16(o)) | UInt32(u16(o + 2)) << 16 }
    func u64(_ o: Int) -> UInt64 { UInt64(u32(o)) | UInt64(u32(o + 4)) << 32 }
}
func le16(_ v: UInt16) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
func le32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
func le64(_ v: UInt64) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
func lef(_ v: Float) -> Data { le32(v.bitPattern) }
func lef16(_ v: Float16) -> Data { le16(v.bitPattern) }
