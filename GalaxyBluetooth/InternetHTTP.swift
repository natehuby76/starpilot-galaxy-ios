import Foundation
import Network

/// Reads from the internet even when the phone's Wi-Fi has none, such as comma's hotspot.
enum InternetHTTP {
    typealias Load = (URL) async throws -> (Data, Int)
    static let wifiTimeout: TimeInterval = 6
    static let cellularTimeout: TimeInterval = 12
    static let limit = 8 << 20

    static func get(_ url: URL, direct: Load = InternetHTTP.direct, cellular: Load = { try await CellularHTTP.get($0) }) async throws -> (Data, Int) {
        do { return try await direct(url) }
        catch let failure as URLError where failure.code != .cancelled {
            try Task.checkCancellation()
            do { return try await cellular(url) }
            catch is CancellationError { throw CancellationError() }
            catch { throw failure }
        }
    }

    static func direct(_ url: URL) async throws -> (Data, Int) {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: wifiTimeout))
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http.statusCode)
    }
}

@MainActor
final class CellularHTTP {
    private let connection: NWConnection
    private let request: Data
    private var parser = LANHTTPParser(limit: InternetHTTP.limit, headOnly: false, repeatedHeaders: true)
    private var continuation: CheckedContinuation<(Data, Int), Error>?
    private var timeout: Task<Void, Never>?
    private var finished = false

    private init(host: String, target: String) {
        let parameters = NWParameters.tls
        parameters.requiredInterfaceType = .cellular
        connection = NWConnection(host: NWEndpoint.Host(host), port: .https, using: parameters)
        request = Data("GET \(target) HTTP/1.1\r\nHost: \(host)\r\nConnection: close\r\nAccept: application/json\r\nAccept-Encoding: identity\r\n\r\n".utf8)
    }

    static func get(_ url: URL) async throws -> (Data, Int) {
        guard url.scheme == "https", url.port == nil, let host = url.host,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        let client = CellularHTTP(host: host, target: parts.percentEncodedPath + (parts.percentEncodedQuery.map { "?" + $0 } ?? ""))
        return try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { client.start($0) }
        }, onCancel: { Task { @MainActor in client.finish(.failure(CancellationError())) } })
    }

    private func start(_ callback: CheckedContinuation<(Data, Int), Error>) {
        guard !finished else { callback.resume(throwing: CancellationError()); return }
        continuation = callback
        timeout = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(InternetHTTP.cellularTimeout))
            guard !Task.isCancelled else { return }
            self?.finish(.failure(URLError(.timedOut)))
        }
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, !self.finished else { return }
                switch state {
                case .ready: self.send()
                case .failed, .cancelled: self.finish(.failure(URLError(.notConnectedToInternet)))
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func send() {
        connection.send(content: request, completion: .contentProcessed { [weak self] error in
            Task { @MainActor in
                guard let self, !self.finished else { return }
                if error != nil { self.finish(.failure(URLError(.networkConnectionLost))) } else { self.receive() }
            }
        })
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, ended, error in
            Task { @MainActor in
                guard let self, !self.finished else { return }
                guard error == nil else { self.finish(.failure(URLError(.networkConnectionLost))); return }
                do {
                    if let result = try self.parser.consume(data ?? Data(), ended: ended) { self.finish(.success((result.body, result.status))) }
                    else { self.receive() }
                } catch { self.finish(.failure(error)) }
            }
        }
    }

    private func finish(_ result: Result<(Data, Int), Error>) {
        guard !finished else { return }
        finished = true
        timeout?.cancel()
        connection.stateUpdateHandler = nil
        connection.cancel()
        let callback = continuation
        continuation = nil
        callback?.resume(with: result)
    }
}
