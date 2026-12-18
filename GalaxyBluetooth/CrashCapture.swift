import Foundation
import MetricKit
import UIKit
import os

// Keeps crash, hang and CPU-exception call stacks from MetricKit, plus a launch marker that
// shows when the previous run ended while the app was in the foreground. Only stacks and
// device, OS, build and playback resource details are stored.
final class CrashCapture: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = CrashCapture()
    static let maximumTotalBytes = 4 * 1024 * 1024
    static let maximumRecordBytes = 768 * 1024
    static let maximumRecords = 40
    static let reportBytes = 256 * 1024
    static let heartbeatSeconds = 15.0

    struct Marker: Codable, Equatable {
        var state: String
        var launchedAt: TimeInterval
        var lastSeen: TimeInterval
        var version: String
        var build: String
        var boot: TimeInterval
        var os: String
        var carPlay: Bool? = nil
        var phoneLiveSince: TimeInterval?
        var availableMiB: [Int]?
        var memoryWarnings: Int?

        mutating func sampleLiveMemory() {
            guard phoneLiveSince != nil else { return }
            // Keep ten minutes of 15-second samples. Headroom is not app RSS.
            var samples = availableMiB ?? []
            samples.append(Int(os_proc_available_memory() / 1_048_576))
            availableMiB = Array(samples.suffix(40))
        }
    }

    private let queue = DispatchQueue(label: "crash-capture", qos: .utility)
    private let directory: URL
    private var markerURL: URL { directory.appendingPathComponent("launch-marker.json") }
    private var recordsURL: URL { directory.appendingPathComponent("crashes", isDirectory: true) }
    private var marker: Marker?
    private var timer: DispatchSourceTimer?
    private var started = false
    private var phoneState = "foreground"
    private var carPlayActive = false
    private(set) var previousRunSummary: String?

    init(directory: URL? = nil) {
        self.directory = directory ?? (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("Diagnostics", isDirectory: true)
    }

    private static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
    private static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }

    static func bootTime() -> TimeInterval {
        var value = timeval()
        var size = MemoryLayout<timeval>.stride
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &value, &size, nil, 0) == 0 else { return 0 }
        return TimeInterval(value.tv_sec)
    }

    private static func stamp(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    @MainActor
    func start() {
        guard !started else { return }
        started = true
        let background = UIApplication.shared.applicationState == .background
        queue.sync { launch(state: background ? "background" : "foreground") }
        MXMetricManager.shared.add(self)
        let payloads = MXMetricManager.shared.pastDiagnosticPayloads
        if !payloads.isEmpty { queue.async { self.store(payloads) } }
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [weak self] _ in
            self?.recordMemoryWarning()
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { [weak self] _ in self?.mark("foreground") }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in self?.mark("background") }
        center.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in self?.mark("terminated") }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        queue.async { self.store(payloads) }
    }

    // MARK: Launch marker

    private func launch(state: String) {
        let now = Date().timeIntervalSince1970
        let boot = Self.bootTime()
        if let old = readMarker(), old.state == "foreground" {
            let restarted = abs(old.boot - boot) > 30
            let seconds = Int(max(0, old.lastSeen - old.launchedAt))
            let summary = "previous run ended abnormally: build \(old.version) (\(old.build)), iOS \(old.os), up \(seconds)s, last seen \(Self.stamp(Date(timeIntervalSince1970: old.lastSeen))), carplay=\(old.carPlay ?? false), device restarted since=\(restarted)"
            previousRunSummary = summary
            var record: [String: Any] = ["type": "previous-run-abnormal", "captured": Self.stamp(Date()), "appVersion": Self.version, "appBuild": Self.build,
                           "previousVersion": old.version, "previousBuild": old.build, "previousOS": old.os,
                           "uptimeSeconds": seconds, "lastSeen": Self.stamp(Date(timeIntervalSince1970: old.lastSeen)),
                           "deviceRestartedSince": restarted, "carPlay": old.carPlay ?? false, "exception": "none reported"]
            if let start = old.phoneLiveSince {
                record["phoneLiveSeconds"] = Int(max(0, old.lastSeen - start))
                record["availableMemoryMiB"] = old.availableMiB ?? []
                record["liveMemoryWarnings"] = old.memoryWarnings ?? 0
            }
            write(record: record, name: "\(Int(now))-previous-run-abnormal.json")
        }
        phoneState = state
        marker = Marker(state: state, launchedAt: now, lastSeen: now, version: Self.version, build: Self.build, boot: boot,
                        os: ProcessInfo.processInfo.operatingSystemVersionString)
        saveMarker()
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + Self.heartbeatSeconds, repeating: Self.heartbeatSeconds)
        source.setEventHandler { [weak self] in
            guard let self, var current = self.marker, current.state == "foreground" else { return }
            current.lastSeen = Date().timeIntervalSince1970
            current.sampleLiveMemory()
            self.marker = current
            self.saveMarker()
        }
        source.resume()
        timer = source
    }

    // The phone can be backgrounded while CarPlay is still running the app, so CarPlay counts as foreground.
    private func mark(_ state: String) {
        queue.async { self.phoneState = state; self.refreshMarker() }
    }

    func setCarPlay(_ active: Bool) {
        queue.async { self.carPlayActive = active; self.refreshMarker() }
    }

    func setPhoneLiveView(_ active: Bool) {
        queue.async {
            self.marker?.phoneLiveSince = active ? Date().timeIntervalSince1970 : nil
            self.marker?.availableMiB = nil
            self.marker?.memoryWarnings = nil
            self.marker?.sampleLiveMemory()
            self.refreshMarker()
        }
    }

    private func recordMemoryWarning() {
        queue.async {
            guard let current = self.marker, current.phoneLiveSince != nil else { return }
            self.marker?.memoryWarnings = (current.memoryWarnings ?? 0) + 1
            self.refreshMarker()
        }
    }

    private func refreshMarker() {
        guard var current = marker else { return }
        current.state = phoneState == "background" && carPlayActive ? "foreground" : phoneState
        current.carPlay = carPlayActive
        current.lastSeen = Date().timeIntervalSince1970
        marker = current
        saveMarker()
    }

    private func readMarker() -> Marker? {
        guard let data = try? Data(contentsOf: markerURL) else { return nil }
        return try? JSONDecoder().decode(Marker.self, from: data)
    }

    private func saveMarker() {
        guard let marker, let data = try? JSONEncoder().encode(marker) else { return }
        prepare(directory)
        try? data.write(to: markerURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func prepare(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        var url = directory; try? url.setResourceValues(values)
    }

    // MARK: Records

    private static let metaKeys = ["exceptionType", "exceptionCode", "signal", "terminationReason", "hangDuration", "totalCPUTime", "totalSampledTime", "writesCaused"]

    private func store(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            let end = Int(payload.timeStampEnd.timeIntervalSince1970)
            var diagnostics: [(String, Data)] = []
            for item in payload.crashDiagnostics ?? [] { diagnostics.append(("crash", item.jsonRepresentation())) }
            for item in payload.hangDiagnostics ?? [] { diagnostics.append(("hang", item.jsonRepresentation())) }
            for item in payload.cpuExceptionDiagnostics ?? [] { diagnostics.append(("cpu-exception", item.jsonRepresentation())) }
            for item in payload.diskWriteExceptionDiagnostics ?? [] { diagnostics.append(("disk-write-exception", item.jsonRepresentation())) }
            for (index, entry) in diagnostics.enumerated() {
                let parsed = try? JSONSerialization.jsonObject(with: entry.1)
                let meta = ((parsed as? [String: Any])?["diagnosticMetaData"] as? [String: Any]) ?? [:]
                let exception = Self.metaKeys.compactMap { key in meta[key].map { "\(key)=\($0)" } }.joined(separator: " ")
                var record: [String: Any] = ["type": entry.0, "captured": Self.stamp(Date()), "payloadBegin": Self.stamp(payload.timeStampBegin),
                                             "payloadEnd": Self.stamp(payload.timeStampEnd), "appVersion": Self.version, "appBuild": Self.build,
                                             "reportedBuild": meta["appBuildVersion"] ?? "unknown", "exception": exception.isEmpty ? "unknown" : exception]
                if entry.1.count > Self.maximumRecordBytes {
                    record["diagnostic"] = "dropped: \(entry.1.count) bytes exceeds the per-record limit"
                } else {
                    record["diagnostic"] = parsed ?? String(decoding: entry.1, as: UTF8.self)
                }
                write(record: record, name: "\(end)-\(entry.0)-\(index).json")
            }
        }
    }

    private func write(record: [String: Any], name: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
        prepare(recordsURL)
        let url = recordsURL.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        prune()
    }

    private func stored() -> [(url: URL, size: Int)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: recordsURL, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return urls.filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .map { ($0, (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private func prune() {
        var total = 0
        for (index, item) in stored().enumerated() {
            total += item.size
            if index >= Self.maximumRecords || total > Self.maximumTotalBytes { try? FileManager.default.removeItem(at: item.url) }
        }
    }

    var recordCount: Int { queue.sync { stored().count } }

    func clear() {
        queue.sync { for item in stored() { try? FileManager.default.removeItem(at: item.url) } }
    }

    // Newest records first, trimmed to the budget; named files let a reader match them to the export.
    func report(maximumBytes: Int = CrashCapture.reportBytes) -> String {
        queue.sync {
            var text = "Crash diagnostics (MetricKit call stacks plus device, OS and build; iOS can deliver them up to a day after a crash)\n"
            text += "Previous run: \(previousRunSummary ?? "ended normally or first launch")\n"
            let items = stored()
            if items.isEmpty { return text + "No crash diagnostics saved yet." }
            var omitted = 0
            for item in items {
                guard let data = try? Data(contentsOf: item.url) else { continue }
                let entry = "Record \(item.url.lastPathComponent)\n" + String(decoding: data, as: UTF8.self) + "\n"
                if text.utf8.count + entry.utf8.count > maximumBytes { omitted += 1; continue }
                text += entry
            }
            if omitted > 0 { text += "\(omitted) older record(s) omitted from this report; use Export crash diagnostics for the full set.\n" }
            return text
        }
    }
}
