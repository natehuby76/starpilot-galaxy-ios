import Foundation
import Network

/// Lets the comma's own updater download through this iPhone when the comma has no internet (comma hotspot).
/// The comma still performs the fetch, checks and install. This only relays its HTTPS to a short allowlist of hosts.
final class UpdateRelay: @unchecked Sendable {
    static let allowedHosts = ["github.com", "gitlab.com", "update.firestar.link"]
    static let allowedSuffixes = [".github.com", ".gitlab.com", ".githubusercontent.com"]
    static let idleLimit: TimeInterval = 90

    let user: String
    let password: String
    private let queue = DispatchQueue(label: "galaxy.update.relay")
    private var listener: NWListener?
    private var clients: [ObjectIdentifier: Connection] = [:]
    private var onPort: (@Sendable (UInt16?) -> Void)?
    private let cellularOnly: Bool
    private(set) var bytes: UInt64 = 0
    private(set) var failure = ""

    init(cellularOnly: Bool) {
        self.cellularOnly = cellularOnly
        func token() -> String {
            let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
            return String((0..<24).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] })
        }
        user = token(); password = token()
    }

    static func hostAllowed(_ host: String, port: Int) -> Bool {
        let host = host.lowercased()
        guard port == 443, !host.isEmpty, host.count < 254 else { return false }
        return allowedHosts.contains(host) || allowedSuffixes.contains(where: { host.hasSuffix($0) && host.count > $0.count })
    }

    /// "Basic base64(user:pass)" compared in constant time.
    static func authorized(_ header: String?, user: String, password: String) -> Bool {
        let expected = Array(("Basic " + Data("\(user):\(password)".utf8).base64EncodedString()).utf8)
        let given = Array((header ?? "").utf8)
        guard given.count == expected.count else { return false }
        return zip(given, expected).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    /// Returns (host, port) from the request head only when it is a well-formed CONNECT with valid credentials.
    static func parseConnect(_ head: String, user: String, password: String) -> (host: String, port: Int)? {
        let lines = head.components(separatedBy: "\r\n")
        let first = (lines.first ?? "").split(separator: " ")
        guard first.count == 3, first[0] == "CONNECT", first[2].hasPrefix("HTTP/1.") else { return nil }
        let target = first[1].split(separator: ":", omittingEmptySubsequences: false)
        guard target.count == 2, let port = Int(target[1]) else { return nil }
        var auth: String?
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            if line[..<colon].lowercased() == "proxy-authorization" {
                auth = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        guard authorized(auth, user: user, password: password) else { return nil }
        return (String(target[0]), port)
    }

    func start(_ ready: @escaping @Sendable (UInt16?) -> Void) {
        queue.async { [self] in
            do {
                let listener = try NWListener(using: .tcp)
                self.listener = listener
                var announced = false
                listener.stateUpdateHandler = { [weak self] state in
                    switch state {
                    case .ready:
                        if !announced { announced = true; ready(listener.port?.rawValue) }
                    case .failed(let error):
                        self?.failure = "relay: \(error.localizedDescription)"
                        if !announced { announced = true; ready(nil) }
                    default: break
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
                listener.start(queue: queue)
            } catch {
                failure = "relay: \(error.localizedDescription)"
                ready(nil)
            }
        }
    }

    func stop() {
        queue.async { [self] in
            listener?.cancel(); listener = nil
            for client in clients.values { client.cancel() }
            clients.removeAll()
        }
    }

    func totalBytes() -> UInt64 { queue.sync { bytes } }

    private func accept(_ raw: NWConnection) {
        let client = Connection(raw: raw, relay: self)
        clients[ObjectIdentifier(client)] = client
        client.start()
    }

    fileprivate func finished(_ client: Connection) { clients.removeValue(forKey: ObjectIdentifier(client)) }
    fileprivate func add(_ count: Int) { bytes += UInt64(count) }
    fileprivate func upstreamParameters() -> NWParameters {
        let parameters = NWParameters.tcp
        if cellularOnly { parameters.requiredInterfaceType = .cellular }
        return parameters
    }
    fileprivate var workQueue: DispatchQueue { queue }

    fileprivate final class Connection: @unchecked Sendable {
        let raw: NWConnection
        var upstream: NWConnection?
        weak var relay: UpdateRelay?
        var head = Data()
        var lastActivity = Date()
        var done = false

        init(raw: NWConnection, relay: UpdateRelay) { self.raw = raw; self.relay = relay }

        func start() {
            guard let relay else { return }
            raw.start(queue: relay.workQueue)
            readHead()
            watch()
        }

        func watch() {
            guard let relay else { return }
            relay.workQueue.asyncAfter(deadline: .now() + 10) { [weak self] in
                guard let self, !self.done else { return }
                if Date().timeIntervalSince(self.lastActivity) > UpdateRelay.idleLimit { self.cancel() } else { self.watch() }
            }
        }

        func readHead() {
            raw.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
                guard let self, let relay = self.relay, !self.done else { return }
                if let data { self.head.append(data) }
                if let end = self.head.range(of: Data("\r\n\r\n".utf8)) {
                    let text = String(decoding: self.head[..<end.lowerBound], as: UTF8.self)
                    let rest = Data(self.head[end.upperBound...])
                    guard let target = UpdateRelay.parseConnect(text, user: relay.user, password: relay.password) else {
                        return self.reject("HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=\"update\"\r\n\r\n")
                    }
                    guard UpdateRelay.hostAllowed(target.host, port: target.port) else {
                        return self.reject("HTTP/1.1 403 Forbidden\r\n\r\n")
                    }
                    self.connectUpstream(host: target.host, port: target.port, early: rest)
                } else if self.head.count > 8192 || complete || error != nil {
                    self.cancel()
                } else {
                    self.readHead()
                }
            }
        }

        func reject(_ response: String) {
            raw.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] _ in self?.cancel() })
        }

        func connectUpstream(host: String, port: Int, early: Data) {
            guard let relay, let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else { return cancel() }
            let upstream = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: relay.upstreamParameters())
            self.upstream = upstream
            upstream.stateUpdateHandler = { [weak self] state in
                guard let self, !self.done else { return }
                switch state {
                case .ready:
                    self.raw.send(content: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8), completion: .contentProcessed { [weak self] error in
                        guard let self, error == nil else { return self?.cancel() ?? () }
                        if !early.isEmpty { upstream.send(content: early, completion: .contentProcessed { _ in }) }
                        self.pump(from: self.raw, to: upstream)
                        self.pump(from: upstream, to: self.raw)
                    })
                case .failed, .cancelled:
                    self.reject("HTTP/1.1 502 Bad Gateway\r\n\r\n")
                default: break
                }
            }
            upstream.start(queue: relay.workQueue)
        }

        func pump(from: NWConnection, to: NWConnection) {
            from.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
                guard let self, !self.done else { return }
                if let data, !data.isEmpty {
                    self.lastActivity = Date()
                    self.relay?.add(data.count)
                    to.send(content: data, completion: .contentProcessed { [weak self] sendError in
                        guard let self else { return }
                        if sendError != nil { self.cancel() } else if !complete && error == nil { self.pump(from: from, to: to) } else { self.cancel() }
                    })
                } else if complete || error != nil {
                    self.cancel()
                } else {
                    self.pump(from: from, to: to)
                }
            }
        }

        func cancel() {
            guard !done else { return }
            done = true
            raw.cancel(); upstream?.cancel()
            relay?.finished(self)
        }
    }
}
