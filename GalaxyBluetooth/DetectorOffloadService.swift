import Foundation
import Network
import CoreML
import ImageIO
import UIKit

let magic: [UInt8] = [0x53, 0x50, 0x4F, 0x31]
let partSize = 1200
let scoreLogit: Float = -0.62
let maxRows = 120

final class DetectorOffloadService: ObservableObject {
    static let shared = DetectorOffloadService()
    private var started = false

    private init() {
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.applyPreference() }
    }
    @Published var status = "starting"
    @Published var addresses = ""
    @Published var announced = ""
    weak var transport: PreferredTransport?
    private var announceTask: Task<Void, Never>?
    private var announcedHost = ""
    private var lastAnnounce = Date.distantPast
    private var model: MLModel?
    private var current: UInt32 = 0
    private var parts: [Int: Data] = [:]
    private var partCount = 0
    private var sentNs: UInt64 = 0
    private var firstArrival = Date()
    private var frames = 0
    private var totalMs = 0.0
    private var rx = 0, bad = 0, inferFail = 0, sendErr = 0, sent = 0, firstErr = ""

    func applyPreference() {
        if UserDefaults.standard.bool(forKey: AppPreference.detectorOffload) { start() } else { stop() }
    }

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
        guard let host = localAddresses().first(where: { $0.hasPrefix("en0 ") }).map({ String($0.dropFirst(4)) + ":5601" }) else {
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
        do {
            let url = Bundle.main.url(forResource: "StarPilotDetector", withExtension: "mlmodelc")!
            let cfg = MLModelConfiguration()
            cfg.computeUnits = .cpuAndNeuralEngine
            model = try MLModel(contentsOf: url, configuration: cfg)
        } catch { status = "model error \(error)"; return }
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
        let m = "rx \(rx) bad \(bad) inferFail \(inferFail) sent \(sent) sendErr \(sendErr) frames \(frames) avg \(String(format: "%.1f", frames > 0 ? totalMs / Double(frames) : 0)) ms dec/pack/pred/rows \(String(format: "%.1f/%.1f/%.1f/%.1f", frames > 0 ? tDec * 1000 / Double(frames) : 0, frames > 0 ? tPack * 1000 / Double(frames) : 0, frames > 0 ? tPred * 1000 / Double(frames) : 0, frames > 0 ? tRows * 1000 / Double(frames) : 0)) \(firstErr)"
        DispatchQueue.main.async { self.status = m }
    }

    private func handle(_ d: Data, _ from: sockaddr_in) {
        rx += 1
        if rx % 10 == 1 { report() }
        guard d.count >= 24, Array(d[0..<4]) == magic, d[4] == 1 else { bad += 1; return }
        let idx = Int(d.u16(6)), count = Int(d.u16(8))
        let seq = d.u32(10)
        if seq != current {
            if seq < current && current - seq < 1000 { return }
            current = seq; parts = [:]; partCount = count; sentNs = d.u64(14); firstArrival = Date()
        }
        parts[idx] = d.subdata(in: 22..<d.count)
        guard parts.count == partCount else { return }
        var blob = Data()
        for i in 0..<partCount { guard let p = parts[i] else { return }; blob.append(p) }
        parts = [:]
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
        frames += 1; totalMs += ms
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
