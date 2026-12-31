import Foundation

@MainActor final class FakeRoute: GalaxyRequestTransport {
    var connected = true
    var posts = 0
    var reads = 0
    let post: () throws -> (Int, String)
    let read: (Int) throws -> (Int, String)
    init(post: @escaping () throws -> (Int, String), read: @escaping (Int) throws -> (Int, String) = { _ in throw URLError(.timedOut) }) {
        self.post = post; self.read = read
    }
    func request(path: String, method: String, headers: [String: String], body: Data) async throws -> BridgeResponse {
        let (status, text): (Int, String)
        if method == "POST" { posts += 1; (status, text) = try post() } else { reads += 1; (status, text) = try read(reads) }
        return BridgeResponse(id: "", session: "", counter: 0, status: status, headers: [:], body: Data(text.utf8).base64EncodedString())
    }
}

@main struct ZeroGRegression {
    @MainActor static func check(_ body: String, _ read: @escaping (Int) throws -> (Int, String)) async throws -> (Int, [String: Any], Int) {
        var clock = 0.0, reads = 0
        let response = try await ZeroG.result(of: Data(body.utf8), now: { clock }, pause: { clock += Double($0) / 1e9 }) {
            reads += 1
            let (status, text) = try read(reads)
            return BridgeResponse(id: "", session: "", counter: 0, status: status, headers: [:], body: Data(text.utf8).base64EncodedString())
        }
        return (response.status, try JSONSerialization.jsonObject(with: response.bodyData) as! [String: Any], reads)
    }

    @MainActor static func main() async throws {
        precondition(ZeroG.timeout(method: "POST", path: "/api/zerog")! > 1200)
        precondition(ZeroG.timeout(method: "GET", path: "/api/zerog")! > 15)
        precondition(ZeroG.timeout(method: "GET", path: "/api/zerog/panels") == nil)
        precondition(ZeroG.timeout(method: "POST", path: "/api/settings/confirm") == nil)

        let install = #"{"action":"apply","revision":"a"}"#
        let busy = (409, #"{"error":"ZeroG is busy. Try again shortly."}"#)
        let done = try await check(install) {
            if $0 == 100 { throw URLError(.timedOut) }
            return $0 < 100 ? busy : (200, #"{"revision":"b","parked":true}"#)
        }
        precondition(done.0 == 200 && done.1["message"] as? String == "ZeroG finished." && done.1["parked"] as? Bool == true && done.2 == 101)
        let failed = try await check(install) { _ in (200, #"{"revision":"a"}"#) }
        precondition(failed.0 == 409 && failed.2 == 1)
        let slow = try await check(install) { _ in busy }
        precondition(slow.0 == 504 && slow.2 == 400)
        let store = try await check(#"{"action":"refreshStore","revision":"a"}"#) { _ in (200, #"{"revision":"a","storeDue":false}"#) }
        precondition(store.0 == 200)
        let inspect = try await check(#"{"action":"inspect","revision":"a"}"#) { _ in fatalError() }
        precondition(inspect.0 == 504)

        func send(_ route: FakeRoute, bluetooth: Bool = false) async throws -> (BridgeResponse, [Bool]) {
            let off = FakeRoute(post: { fatalError() }); off.connected = false
            let transport = PreferredTransport(lan: bluetooth ? off : route, bluetooth: bluetooth ? route : off, invalidateLAN: { _ in })
            var awake: [Bool] = []
            transport.onBuild = { awake.append($0) }
            return (try await transport.request(path: "/api/zerog", method: "POST", headers: [:], body: Data(install.utf8)), awake)
        }
        let normal = FakeRoute(post: { (409, #"{"error":"Native build failed."}"#) })
        let direct = try await send(normal)
        precondition(direct.0.status == 409 && normal.reads == 0 && direct.1 == [true, false])
        let changed: (Int) throws -> (Int, String) = { _ in (200, #"{"revision":"b"}"#) }
        let dropped = FakeRoute(post: { throw URLError(.networkConnectionLost) }, read: changed)
        let lan = try await send(dropped)
        precondition(lan.0.status == 200 && dropped.posts == 1 && dropped.reads == 1 && lan.1 == [true, false])
        let bridge = FakeRoute(post: { (502, #"{"error":"Local Galaxy did not answer."}"#) }, read: changed)
        let bluetooth = try await send(bridge, bluetooth: true)
        precondition(bluetooth.0.status == 200 && bridge.posts == 1 && bridge.reads == 1)
        print("ZeroG changes survive slow builds and dropped connections, and are never sent twice")
    }
}
