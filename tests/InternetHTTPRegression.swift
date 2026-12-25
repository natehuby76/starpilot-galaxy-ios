import Foundation
@main struct InternetHTTPRegression {
    static func main() async throws {
        let url = URL(string: "https://api.mapbox.com/directions")!
        let route = Data("route".utf8)
        let online = try await InternetHTTP.get(url, direct: { _ in (route, 200) }, cellular: { _ in preconditionFailure("Working Wi-Fi is enough") })
        precondition(online == (route, 200))
        for code in [URLError.Code.timedOut, .notConnectedToInternet, .cannotFindHost, .secureConnectionFailed] {
            let fallback = try await InternetHTTP.get(url, direct: { _ in throw URLError(code) }, cellular: { asked in precondition(asked == url); return (route, 200) })
            precondition(fallback == (route, 200), "Wi-Fi without internet uses cellular")
        }
        let refused = try await InternetHTTP.get(url, direct: { _ in (Data(), 401) }, cellular: { _ in preconditionFailure("An answer from the internet is final") })
        precondition(refused.1 == 401)
        do {
            _ = try await InternetHTTP.get(url, direct: { _ in throw URLError(.cancelled) }, cellular: { _ in preconditionFailure("A cancelled request stays cancelled") })
            preconditionFailure("Expected cancellation")
        } catch let error as URLError { precondition(error.code == .cancelled) }
        do {
            _ = try await InternetHTTP.get(url, direct: { _ in throw URLError(.timedOut) }, cellular: { _ in throw URLError(.notConnectedToInternet) })
            preconditionFailure("Expected no internet")
        } catch let error as URLError { precondition(error.code == .timedOut) }

        let reply = "HTTP/1.1 200 OK\r\nVary: Origin\r\nVary: Accept-Encoding\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nroute\r\n0\r\n\r\n"
        var parser = LANHTTPParser(limit: 1024, headOnly: false, repeatedHeaders: true)
        var parsed: LocalResponse?
        for byte in Data(reply.utf8) { parsed = try parser.consume(Data([byte]), ended: false) ?? parsed }
        precondition(parsed?.status == 200 && parsed?.body == route)
        var strict = LANHTTPParser(limit: 1024, headOnly: false)
        do { _ = try strict.consume(Data(reply.utf8), ended: false); preconditionFailure("Local replies stay strict") } catch is URLError {}
        var lengths = LANHTTPParser(limit: 1024, headOnly: false, repeatedHeaders: true)
        do {
            _ = try lengths.consume(Data("HTTP/1.1 200 OK\r\nContent-Length: 5\r\nContent-Length: 6\r\n\r\nroute".utf8), ended: false)
            preconditionFailure("Conflicting lengths are invalid")
        } catch is URLError {}
        print("Internet fallback checks passed")
    }
}
