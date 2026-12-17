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
let maxRows = 40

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

struct DetectorModelPickerView: View {
    @ObservedObject private var store = DetectorModelStore.shared
    @ObservedObject private var offload = DetectorOffloadService.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete: DetectorModelEntry?

    private func mb(_ bytes: Int) -> String { String(format: "%.0f MB", Double(bytes) / 1_048_576) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(store.status.isEmpty ? "Pull down to check for new models" : store.status)
                        .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12, alignment: .top)], spacing: 12) {
                        bundledCard
                        ForEach(store.entries) { entry in card(entry) }
                    }
                }.padding(16)
            }
            .refreshable { await store.refresh() }
            .navigationTitle("Detector models")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .task { await store.refresh() }
            .confirmationDialog("Delete this model from the iPhone?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
                Button("Delete", role: .destructive) { if let entry = confirmDelete { Task { await store.delete(entry) } } }
            } message: { Text("You can download it again later. The app falls back to the bundled model.") }
        }
        .preferredColorScheme(.dark)
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption2.weight(.bold)).padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.22), in: Capsule()).foregroundStyle(color)
    }

    private func chip(_ text: String) -> some View {
        Text(text).font(.caption.monospacedDigit()).padding(.horizontal, 8).padding(.vertical, 3)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private var bundledCard: some View {
        let active = store.selected == DetectorModelStore.bundledID
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Lookout Big").font(.headline)
                badge("Bundled", .gray)
                if active { badge("Active", .green) }
                Spacer(minLength: 0)
            }
            Text("Ships inside the app. Always available, and the fallback if a download fails.").font(.footnote).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if !active { Button("Use") { Task { await store.use(nil) } }.buttonStyle(.borderedProminent).disabled(store.busy) }
        }.padding(14).frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(active ? Color.green.opacity(0.7) : Color.white.opacity(0.1), lineWidth: active ? 2 : 1))
    }

    private func card(_ entry: DetectorModelEntry) -> some View {
        let installed = store.isInstalled(entry)
        let active = store.selected == entry.id && installed
        let working = store.activeID == entry.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(entry.name).font(.headline)
                if entry.recommended == true { badge("Recommended", .purple) }
                if installed { badge("Downloaded", .blue) }
                if active { badge("Active", .green) }
                Spacer(minLength: 0)
            }
            if let text = entry.description, !text.isEmpty { Text(text).font(.footnote).foregroundStyle(.secondary) }
            HStack(spacing: 6) {
                chip(mb(entry.sizeBytes)); chip("v" + entry.version)
                ForEach((entry.scores ?? [:]).sorted { $0.key < $1.key }, id: \.key) { chip("\($0.key) \(String(format: "%.2f", $0.value))") }
            }
            Spacer(minLength: 0)
            if working {
                ProgressView(value: store.progress).tint(.purple)
            } else {
                HStack(spacing: 10) {
                    if !installed { Button("Download") { Task { await store.download(entry) } }.buttonStyle(.borderedProminent).disabled(store.busy) }
                    else if !active { Button("Use") { Task { await store.use(entry) } }.buttonStyle(.borderedProminent).disabled(store.busy) }
                    if installed { Button("Delete", role: .destructive) { confirmDelete = entry }.buttonStyle(.bordered).disabled(store.busy) }
                }
            }
        }.padding(14).frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(active ? Color.green.opacity(0.7) : Color.white.opacity(0.1), lineWidth: active ? 2 : 1))
    }
}

final class DetectorOffloadService: ObservableObject {
    static let shared = DetectorOffloadService()
    private var started = false

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in self?.backgrounded = true }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in self?.backgrounded = false }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.applyPreference() }
    }
    @Published var status = "starting"
    @Published var addresses = ""
    @Published var announced = ""
    @Published var backgrounded = false
    @Published var avgMs = 0.0
    @Published var replies = 0
    @Published var lastReply: Date?
    weak var transport: PreferredTransport?
    private var announceTask: Task<Void, Never>?
    private var announcedHost = ""
    private var lastAnnounce = Date.distantPast
    private var model: MLModel?
    private var current: UInt32 = 0
    private var doneSeq: UInt32?
    private var dups = 0
    private var parts: [Int: Data] = [:]
    private var partCount = 0
    private var sentNs: UInt64 = 0
    private var firstArrival = Date()
    private var frames = 0
    private var totalMs = 0.0
    private var rx = 0, bad = 0, inferFail = 0, sendErr = 0, sent = 0, dropped = 0, firstErr = ""

    func applyPreference() {
        if UserDefaults.standard.bool(forKey: AppPreference.detectorOffload) { start() } else { stop() }
    }

    @Published var modelName = DetectorModelStore.bundledName

    private func loadModel() -> Bool {
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .cpuAndNeuralEngine
        let pick = DetectorModelStore.selectedModel()
        do {
            model = try MLModel(contentsOf: pick.url, configuration: cfg)
            DispatchQueue.main.async { self.modelName = pick.name }
            return true
        } catch {
            if let url = Bundle.main.url(forResource: "StarPilotDetector", withExtension: "mlmodelc"), let fallback = try? MLModel(contentsOf: url, configuration: cfg) {
                model = fallback
                DispatchQueue.main.async { self.modelName = DetectorModelStore.bundledName + " (fallback)" }
                return true
            }
            status = "model error \(error)"; started = false
            return false
        }
    }

    func reloadModel() { if started { _ = loadModel() } }

    func refreshAddresses() { addresses = localAddresses().joined(separator: "\n") }

    func stop() {
        guard started else { return }
        started = false
        if sock >= 0 { close(sock); sock = -1 }
        status = "off"
        announceTask?.cancel(); announceTask = nil
        announcedHost = ""; lastAnnounce = .distantPast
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
        guard let host = manual ?? localAddresses().first(where: { $0.hasPrefix("en0 ") }).map({ String($0.dropFirst(4)) + ":5601" }) else {
            announced = "no Wi-Fi address"; announcedHost = ""; return
        }
        if host == announcedHost, Date().timeIntervalSince(lastAnnounce) < 30 { return }
        guard let code = await post(["enabled": true, "host": host]) else { announced = "waiting for comma"; return }
        if code == 200 { announcedHost = host; lastAnnounce = Date(); announced = "comma has \(host)" }
        else { announced = "comma refused: HTTP \(code)" }
    }

    func start() {
        guard !started else { return }
        started = true
        addresses = localAddresses().joined(separator: "\n")
        guard loadModel() else { return }
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var buf: Int32 = 2 * 1024 * 1024
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &buf, socklen_t(MemoryLayout<Int32>.size))
        var wifi = if_nametoindex("en0")
        if wifi != 0 { setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &wifi, socklen_t(MemoryLayout<UInt32>.size)) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(5601).bigEndian
        addr.sin_addr.s_addr = INADDR_ANY
        let rc = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard rc == 0 else { status = "bind failed \(errno)"; return }
        status = "listening on 5601"
        sock = fd
        announceTask = Task { @MainActor in
            while !Task.isCancelled {
                await self.announce()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        Thread.detachNewThread { [weak self] in self?.loop(fd) }
    }

    private var sock: Int32 = -1

    private func loop(_ fd: Int32) {
        var pkt = [UInt8](repeating: 0, count: 4096)
        while started {
            var from = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &pkt, pkt.count, 0, $0, &len) } }
            if n < 0 && (errno == EBADF || errno == ENOTSOCK) { break }
            if n <= 0 { continue }
            handle(Data(pkt[0..<n]), from)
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
        doneSeq = seq
        frames += 1; totalMs += ms
        let avg = totalMs / Double(frames), count = frames
        DispatchQueue.main.async { self.avgMs = avg; self.replies = count; self.lastReply = Date() }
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
            let r = gray(jobs[k].0, jobs[k].1, jobs[k].2)
            lock.lock(); planes[k] = r; lock.unlock()
        }
        guard let Y = planes[0], let U = planes[1], let V = planes[2], let model else { return nil }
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
        let q = r.dataPointer.bindMemory(to: Float16.self, capacity: 5040 * 16)
        var scored = [(Float, Int)]()
        for i in 0..<5040 {
            let base = q + i * 16
            var m = base[0]
            for k in 1..<12 { m = max(m, base[k]) }
            if Float(m) >= scoreLogit { scored.append((Float(m), i)) }
        }
        scored.sort { $0.0 > $1.0 }
        var out = [Data]()
        for (_, i) in scored.prefix(maxRows) {
            var row = Data(capacity: 34)
            row.append(le16(UInt16(i)))
            let src = UnsafeRawBufferPointer(start: q + i * 16, count: 32)
            row.append(contentsOf: src)
            out.append(row)
        }
        let t4 = CFAbsoluteTimeGetCurrent()
        tDec += t1 - t0; tPack += t2 - t1; tPred += t3 - t2; tRows += t4 - t3
        return out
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
