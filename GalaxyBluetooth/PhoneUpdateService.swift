import Foundation
import Network
import UIKit
import SwiftUI

@MainActor
final class PhoneUpdateService: ObservableObject {
    static let shared = PhoneUpdateService()
    weak var transport: PreferredTransport?

    enum Phase: Equatable { case idle, checking, upToDate, available, installing, restarting, done, failed }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var message = ""
    @Published private(set) var percent: Double?
    @Published private(set) var installedText = ""
    @Published private(set) var targetText = ""
    @Published private(set) var canRollback = false
    @Published private(set) var cellularMB = 0.0
    @Published private(set) var logsBusy = false
    @Published private(set) var logsMessage = ""
    @Published var logsFile: URL?

    private var relay: UpdateRelay?
    private var relayPort: UInt16 = 0
    private var heartbeat: Task<Void, Never>?
    private var job: Task<Void, Never>?
    private var idleTimerWasDisabled = false

    var busy: Bool { [.checking, .installing, .restarting].contains(phase) }
    var canStart: Bool { transport?.connected == true && transport?.usesLAN == true && !busy }

    private struct Fail: Error { let text: String }

    // MARK: Flow

    var canStop: Bool { busy && phase != .restarting && !pastPointOfNoReturn }
    private var pastPointOfNoReturn = false
    private var generation = 0
    private var leased = false
    private var lastAck = Date.distantPast

    func refresh() {
        guard !busy, transport?.connected == true, transport?.usesLAN == true else { return }
        Task { _ = try? await refreshStatus() }
    }

    func check() {
        guard !busy else { return }
        run(.checking) { [self] gen in
            let status = try await refreshStatus()
            guard status.parked else { throw Fail(text: status.reason ?? "Park the car and switch the comma offroad first.") }
            try await begin(gen)
            message = "Asking GitHub through your iPhone…"
            let request = try await post("/api/software/action", ["action": "check"])
            try await waitForRequest(gen, id: request, timeout: 100, label: "Checking for updates")
            let after = try await refreshStatus()
            await endRelay()
            if after.osRequired {
                phase = .failed
                message = "This update needs a new operating system image. That download can’t go through the phone, so use Wi-Fi with internet."
            } else if after.updateAvailable {
                phase = .available
                message = "Update ready: \(targetText)"
            } else {
                phase = .upToDate
                message = "Comma is up to date."
            }
        }
    }

    func install() {
        guard phase == .available || phase == .failed else { return }
        run(.installing) { [self] gen in
            let status = try await refreshStatus()
            guard status.parked else { throw Fail(text: status.reason ?? "Park the car and switch the comma offroad first.") }
            guard status.canUpdate else { throw Fail(text: status.reason ?? "The comma updater isn’t ready. Try checking again.") }
            guard !status.osRequired else { throw Fail(text: "This update needs a new operating system image. Use Wi-Fi with internet.") }
            guard Self.validCommit(status.commit) else { throw Fail(text: "The comma didn’t report its installed version.") }
            try await begin(gen)
            message = "Downloading through your iPhone…"
            let request = try await post("/api/software/action", ["action": "update", "branch": status.target])
            try await watchInstall(gen, from: status, request: request)
        }
    }

    func rollback() {
        guard !busy, canRollback else { return }
        run(.installing) { [self] gen in
            let status = try await refreshStatus()
            guard status.parked else { throw Fail(text: status.reason ?? "Park the car and switch the comma offroad first.") }
            guard Self.validCommit(status.commit) else { throw Fail(text: "The comma didn’t report its installed version.") }
            message = "Restoring the previous version…"
            let request = try await post("/api/software/action", ["action": "rollback", "branch": status.branch])
            try await watchInstall(gen, from: status, request: request)
        }
    }

    func cancel() {
        guard canStop else { return }
        generation += 1
        job?.cancel()
        phase = .idle; message = "Stopped. The comma keeps its current version."
        Task { await endRelay() }
        keepAwake(false)
    }

    private static func validCommit(_ value: String) -> Bool {
        value.count == 40 && value.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    private func run(_ start: Phase, _ body: @escaping @MainActor (Int) async throws -> Void) {
        generation += 1
        let gen = generation
        job?.cancel()
        phase = start; percent = nil; message = ""; pastPointOfNoReturn = false
        keepAwake(true)
        job = Task { [self] in
            await endRelay()
            do { try await body(gen) }
            catch is CancellationError {}
            catch let fail as Fail { if gen == generation { phase = .failed; message = fail.text } }
            catch { if gen == generation { phase = .failed; message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription } }
            if gen == generation { await endRelay(); keepAwake(false) }
        }
    }

    private func keepAwake(_ on: Bool) {
        if on { idleTimerWasDisabled = UIApplication.shared.isIdleTimerDisabled; UIApplication.shared.isIdleTimerDisabled = true }
        else { UIApplication.shared.isIdleTimerDisabled = idleTimerWasDisabled }
    }

    // MARK: Relay

    private func begin(_ gen: Int) async throws {
        guard let transport, transport.connected, transport.usesLAN else {
            throw Fail(text: "Connect to the comma over Local Wi-Fi or its hotspot first.")
        }
        let relay = UpdateRelay(cellularOnly: true)
        let port: UInt16? = await withCheckedContinuation { continuation in relay.start { continuation.resume(returning: $0) } }
        guard let port else {
            relay.stop()
            throw Fail(text: "Couldn’t start the phone relay (\(relay.failure)). Allow Local Network access for this app in Settings.")
        }
        guard gen == generation else { relay.stop(); throw CancellationError() }
        self.relay = relay; relayPort = port; leased = false
        try await sendLease()
        leased = true; lastAck = Date()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard let self, !Task.isCancelled, gen == self.generation else { return }
                do { try await self.sendLease(); self.lastAck = Date() }
                catch let fail as Fail { self.leaseLost(gen, fail.text); return }
                catch { if Date().timeIntervalSince(self.lastAck) > 12 { self.leaseLost(gen, "Lost contact with the comma while it was downloading."); return } }
            }
        }
    }

    private func leaseLost(_ gen: Int, _ text: String) {
        guard gen == generation, busy, !pastPointOfNoReturn else { return }
        generation += 1
        job?.cancel()
        phase = .failed; message = text
        Task { await endRelay() }
        keepAwake(false)
    }

    private func sendLease() async throws {
        guard let relay, let transport else { return }
        let body = try JSONSerialization.data(withJSONObject: ["port": Int(relayPort), "protocol": 1, "user": relay.user, "pass": relay.password])
        let response = try await transport.request(path: "/api/companion/update-source", method: "POST", headers: ["Content-Type": "application/json"], body: body)
        cellularMB = Double(relay.totalBytes()) / 1_048_576
        switch response.status {
        case 200: return
        case 404, 405: throw Fail(text: "This comma build can’t take a phone update source yet. Install the latest Nate-testing build on it once, then retry.")
        case 400: throw Fail(text: "The comma must see this iPhone on its own hotspot (172.31.254.x) to use it as the update source.")
        default: throw Fail(text: Self.errorText(response) ?? "The comma refused phone updates (HTTP \(response.status)).")
        }
    }

    private func endRelay() async {
        heartbeat?.cancel(); heartbeat = nil
        guard let relay else { return }
        let owned = leased
        leased = false
        cellularMB = Double(relay.totalBytes()) / 1_048_576
        self.relay = nil
        relay.stop()
        if owned, let transport, transport.connected, let body = try? JSONSerialization.data(withJSONObject: ["release": true]) {
            _ = try? await transport.request(path: "/api/companion/update-source", method: "POST", headers: ["Content-Type": "application/json"], body: body)
        }
    }

    // MARK: Comma status

    private struct Snapshot {
        var parked = false, reason: String?, osRequired = false, updateAvailable = false, canUpdate = false
        var branch = "", target = "", commit = "", display = "", progressStage = "", progressDetail = ""
        var progressPercent: Double?, requestState = "", requestError = "", requestID = "", requestAction = "", requestOutcome = "", canRollback = false
    }

    private func parse(_ json: [String: Any]) -> Snapshot {
        var s = Snapshot()
        let installed = json["installed"] as? [String: Any] ?? [:]
        let updater = json["updater"] as? [String: Any] ?? [:]
        let operations = json["operations"] as? [String: Any] ?? [:]
        s.branch = installed["branch"] as? String ?? ""
        s.commit = installed["commit"] as? String ?? ""
        s.display = installed["displayVersion"] as? String ?? installed["version"] as? String ?? ""
        s.target = (updater["targetBranch"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? s.branch
        s.parked = operations["parked"] as? Bool ?? false
        s.reason = operations["reason"] as? String
        s.canUpdate = operations["canFastUpdate"] as? Bool ?? false
        s.canRollback = operations["canRollback"] as? Bool ?? false
        let os = updater["osUpdate"] as? [String: Any]
        s.osRequired = (os?["required"] as? Bool ?? false) && (os?["branch"] as? String) == s.target
        s.updateAvailable = (updater["targetChangeFound"] as? Bool ?? false) || (updater["finalizedUpdateReady"] as? Bool ?? false)
        if let progress = operations["progress"] as? [String: Any] {
            s.progressStage = progress["stage"] as? String ?? ""
            s.progressDetail = progress["detail"] as? String ?? ""
            s.progressPercent = progress["percent"] as? Double
        }
        if let request = operations["request"] as? [String: Any] {
            s.requestState = request["state"] as? String ?? ""
            s.requestError = request["error"] as? String ?? ""
            s.requestID = request["id"] as? String ?? ""
            s.requestAction = request["action"] as? String ?? ""
            s.requestOutcome = request["outcome"] as? String ?? ""
        }
        return s
    }

    private func refreshStatus() async throws -> Snapshot {
        guard let transport else { throw Fail(text: "Not connected to the comma.") }
        let response = try await transport.request(path: "/api/software/status?history=0", method: "GET", headers: [:], body: Data())
        guard response.status == 200, let json = try JSONSerialization.jsonObject(with: response.bodyData) as? [String: Any] else {
            throw Fail(text: Self.errorText(response) ?? "The comma software status isn’t available (HTTP \(response.status)).")
        }
        let s = parse(json)
        let short = String(s.commit.prefix(7))
        installedText = [s.branch, s.display, short].filter { !$0.isEmpty }.joined(separator: " · ")
        targetText = s.target
        canRollback = s.canRollback
        return s
    }

    /// Returns the id of the request the comma accepted.
    @discardableResult
    private func post(_ path: String, _ fields: [String: Any]) async throws -> String {
        guard let transport else { throw Fail(text: "Not connected to the comma.") }
        let body = try JSONSerialization.data(withJSONObject: fields)
        let response = try await transport.request(path: path, method: "POST", headers: ["Content-Type": "application/json"], body: body)
        guard response.status == 200 else { throw Fail(text: Self.errorText(response) ?? "The comma refused the request (HTTP \(response.status)).") }
        guard let json = try? JSONSerialization.jsonObject(with: response.bodyData) as? [String: Any] else { return "" }
        let operations = json["operations"] as? [String: Any] ?? json
        return (operations["request"] as? [String: Any])?["id"] as? String ?? ""
    }

    private func waitForRequest(_ gen: Int, id: String, timeout: TimeInterval, label: String) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        var misses = 0
        while Date() < deadline {
            try Task.checkCancellation()
            guard gen == generation else { throw CancellationError() }
            try await Task.sleep(for: .seconds(2))
            let s: Snapshot
            do { s = try await refreshStatus(); misses = 0 }
            catch let fail as Fail { throw fail }
            catch { misses += 1; if misses > 5 { throw error }; continue }
            if let relay { cellularMB = Double(relay.totalBytes()) / 1_048_576 }
            guard id.isEmpty || s.requestID == id else { continue }
            if s.requestState == "failed" { throw Fail(text: s.requestError.isEmpty ? "\(label) failed." : s.requestError) }
            if s.requestState == "complete" { return }
            message = s.progressDetail.isEmpty ? label + "…" : s.progressDetail
        }
        throw Fail(text: "\(label) took too long. The comma keeps its current version.")
    }

    private func watchInstall(_ gen: Int, from start: Snapshot, request id: String) async throws {
        var offlineSince: Date?
        var misses = 0
        var released = false
        let deadline = Date().addingTimeInterval(1800)
        let known: Set<String> = ["applying", "agnos", "submodules", "rebooting", "complete"]
        while Date() < deadline {
            try Task.checkCancellation()
            guard gen == generation else { throw CancellationError() }
            try await Task.sleep(for: .seconds(2))
            if let relay { cellularMB = Double(relay.totalBytes()) / 1_048_576 }
            let s: Snapshot
            do { s = try await refreshStatus(); misses = 0 }
            catch let fail as Fail where offlineSince == nil && !released && !pastPointOfNoReturn { throw fail }
            catch is CancellationError { throw CancellationError() }
            catch {
                misses += 1
                if released || pastPointOfNoReturn || misses > 5 {
                    phase = .restarting; pastPointOfNoReturn = true
                    offlineSince = offlineSince ?? Date()
                    message = "Comma is restarting. Reconnecting automatically…"
                    if Date().timeIntervalSince(offlineSince!) > 420 { throw Fail(text: "The comma hasn’t come back after 7 minutes. It keeps trying to boot; check it.") }
                } else if misses > 5 { throw error }
                continue
            }
            offlineSince = nil
            let mine = id.isEmpty || s.requestID == id
            if mine, s.requestState == "failed" { throw Fail(text: s.requestError.isEmpty ? "The comma update failed. Nothing was changed." : s.requestError) }
            if s.progressStage == "error" { throw Fail(text: s.progressDetail.isEmpty ? "The comma update failed. Nothing was changed." : s.progressDetail) }
            if Self.validCommit(s.commit), s.commit != start.commit {
                phase = .done; percent = nil
                message = "Updated to \(installedText). The previous version stays available under Previous version."
                return
            }
            if mine, s.requestState == "complete", s.requestOutcome == "up_to_date", s.commit == start.commit {
                phase = .upToDate; message = "Comma is already on the newest version."
                return
            }
            percent = s.progressPercent
            if !s.progressDetail.isEmpty { message = s.progressDetail }
            if known.contains(s.progressStage), !released {
                released = true; pastPointOfNoReturn = true
                await endRelay()
            }
            if s.progressStage == "rebooting" || s.progressStage == "complete" || (mine && s.requestOutcome == "restarting") { phase = .restarting; pastPointOfNoReturn = true }
        }
        throw Fail(text: "The update didn’t finish in 30 minutes. The comma keeps its current version unless it reports otherwise.")
    }

    private static func errorText(_ response: BridgeResponse) -> String? {
        guard let json = (try? JSONSerialization.jsonObject(with: response.bodyData)) as? [String: Any],
              let text = json["error"] as? String, !text.isEmpty else { return nil }
        return String(text.prefix(240))
    }

    // MARK: StarPort logs

    func downloadStarPortLogs() {
        guard !logsBusy, let transport, transport.connected else { logsMessage = "Connect to the comma first."; return }
        logsBusy = true; logsMessage = "Downloading from the comma…"
        Task { [self] in
            defer { logsBusy = false }
            do {
                let response = try await transport.request(path: "/api/starport/logs/bundle", method: "GET", headers: [:], body: Data())
                guard response.status == 200 else {
                    logsMessage = response.status == 404 ? "This comma has no StarPort logs yet." : (Self.errorText(response) ?? "The comma couldn’t send logs (HTTP \(response.status)).")
                    return
                }
                let data = response.bodyData
                guard data.count > 22, data.prefix(2) == Data([0x50, 0x4B]) else { logsMessage = "The comma sent something that isn’t a zip."; return }
                let name = Self.logName(response.headers)
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("starport-logs-" + UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let url = directory.appendingPathComponent(name)
                try data.write(to: url, options: .completeFileProtection)
                logsMessage = "\(name) · \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))"
                logsFile = url
            } catch {
                logsMessage = "Couldn’t download logs: " + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    func clearLogsFile() {
        if let url = logsFile { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        logsFile = nil
    }

    private static func logName(_ headers: [String: String]) -> String {
        let disposition = headers.first { $0.key.lowercased() == "content-disposition" }?.value ?? ""
        if let range = disposition.range(of: #"starpilot-starport-logs-[0-9-]{1,32}\.zip"#, options: .regularExpression) {
            return String(disposition[range])
        }
        let formatter = DateFormatter(); formatter.dateFormat = "yyyyMMdd-HHmmss"; formatter.locale = Locale(identifier: "en_US_POSIX")
        return "starpilot-starport-logs-\(formatter.string(from: Date())).zip"
    }
}
