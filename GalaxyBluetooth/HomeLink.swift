import Foundation
import CryptoKit

/// What the link code from Home Assistant contains. The key never leaves this iPhone after that.
struct HomeLinkCode: Codable, Equatable {
    let id: String
    let key: Data
    let home: String
    let hooks: [URL]

    static func parse(_ text: String) -> HomeLinkCode? {
        guard text.utf8.count <= 4096, let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "starpilot", parts.host == "home-link" else { return nil }
        // Home Assistant writes spaces as "+".
        let items = (parts.percentEncodedQuery ?? "").split(separator: "&").compactMap { pair -> (String, String)? in
            let sides = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard sides.count == 2, let value = sides[1].replacingOccurrences(of: "+", with: "%20").removingPercentEncoding else { return nil }
            return (String(sides[0]), value)
        }
        func first(_ name: String) -> String? { items.first { $0.0 == name }?.1 }
        guard first("v") == "1", let id = first("id"), id.range(of: "^[0-9a-f]{16}$", options: .regularExpression) != nil,
              let encoded = first("key"), encoded.count == 43,
              let key = Data(base64Encoded: encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "="),
              key.count == 32 else { return nil }
        let name = (first("home") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hooks = items.filter { $0.0 == "hook" }.prefix(2).compactMap { hook($0.1) }
        return HomeLinkCode(id: id, key: key, home: name.isEmpty ? "Home" : String(name.prefix(40)), hooks: hooks)
    }

    /// Plain HTTP is only used inside the home network. The messages are sealed either way.
    static func hook(_ text: String) -> URL? {
        guard let url = URL(string: text), let host = url.host, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.hasPrefix("/api/webhook/") else { return nil }
        return url.scheme == "https" || (url.scheme == "http" && isHomeHost(host)) ? url : nil
    }

    static func isHomeHost(_ host: String) -> Bool {
        let numbers = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        if numbers.count == 4, !numbers.contains(nil) {
            let first = numbers[0]!, second = numbers[1]!
            return first == 10 || (first == 192 && second == 168) || (first == 172 && (16...31).contains(second)) || (first == 169 && second == 254)
        }
        return host.hasSuffix(".local") || !host.contains(".")
    }
}

enum HomeSeal {
    static let toPhone = "to-phone", toHome = "to-home"

    private static func key(_ code: HomeLinkCode, _ direction: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: code.key), info: Data("starpilot-home/1/\(direction)".utf8), outputByteCount: 32)
    }

    static func seal(_ message: Data, code: HomeLinkCode, direction: String) throws -> String {
        try ChaChaPoly.seal(message, using: key(code, direction), authenticating: Data(code.id.utf8)).combined.base64EncodedString()
    }

    static func open(_ sealed: String, code: HomeLinkCode, direction: String) -> Data? {
        guard let raw = Data(base64Encoded: sealed), let box = try? ChaChaPoly.SealedBox(combined: raw) else { return nil }
        return try? ChaChaPoly.open(box, using: key(code, direction), authenticating: Data(code.id.utf8))
    }
}

struct HomeSnapshot: Decodable, Equatable {
    struct Car: Decodable, Equatable {
        let name: String?, state: String?, atHome: Bool?, lastSeen: Double?
        let latitude: Double?, longitude: Double?, locatedAt: Double?, etaSeconds: Double?, approaching: Bool?
    }
    struct Door: Decodable, Equatable, Identifiable {
        let id: String, name: String, state: String?
        var closed: Bool { state == "closed" }
        var moving: Bool { state == "opening" || state == "closing" }
        var known: Bool { closed || moving || state == "open" }
    }
    struct Item: Decodable, Equatable, Identifiable { let id: String, name: String, door: Bool }
    struct Offer: Decodable, Equatable, Identifiable {
        let id: String, kind: String, title: String, message: String, expires: Double, entities: [Item]
        var isGarage: Bool { kind == "garage" }
        var hasDoors: Bool { entities.contains { $0.door } }
        var hasLights: Bool { entities.contains { !$0.door } }
    }
    struct Drive: Decodable, Equatable {
        let end: Double, distanceKm: Double, minutes: Int, assistedPercent: Int, takeovers: Int?
        let energy: Double?, energyUnit: String?, cost: Double?
        private enum CodingKeys: String, CodingKey {
            case end, minutes, takeovers, energy, cost
            case distanceKm = "distance_km", assistedPercent = "assisted_percent", energyUnit = "energy_unit"
        }
    }
    struct Health: Decodable, Equatable { let alerts: [String], voltage: Double?, temperature: Double?, freeGiB: Double? }
    struct Briefing: Decodable, Equatable { let at: Double, title: String, lines: [String] }
    struct Offload: Decodable, Equatable { let state: String, detail: String?, finished: Double? }

    let name: String?, car: Car, doors: [Door], offer: Offer?, drive: Drive?, health: Health?
    let briefing: Briefing?, usualLeave: String?, offload: Offload?, notifies: Bool?, metric: Bool?

    func activeOffer(at now: Date) -> Offer? { offer.flatMap { $0.expires > now.timeIntervalSince1970 ? $0 : nil } }
}

struct HomeUpdate: Decodable {
    let v: Int, seq: Int64, at: Double, home: HomeSnapshot

    static func open(_ sealed: String, code: HomeLinkCode, after sequence: Int64) -> HomeUpdate? {
        guard let data = HomeSeal.open(sealed, code: code, direction: HomeSeal.toPhone),
              let update = try? JSONDecoder().decode(HomeUpdate.self, from: data), update.v == 1, update.seq > sequence else { return nil }
        return update
    }
}

enum HomeAction: String { case sync, garageOpen = "garage_open", garageClose = "garage_close", lightsOff = "lights_off", arrival, dismiss }

struct HomeRequest {
    let body: Data

    /// The same sealed request may go out over two routes. Home acts on it once.
    init(_ action: HomeAction, code: HomeLinkCode, target: String? = nil, offer: String? = nil, now: Date = Date()) throws {
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        var message: [String: Any] = ["v": 1, "id": id, "at": now.timeIntervalSince1970, "action": action.rawValue]
        message["target"] = target
        message["offer"] = offer
        let sealed = try HomeSeal.seal(JSONSerialization.data(withJSONObject: message), code: code, direction: HomeSeal.toHome)
        body = try JSONSerialization.data(withJSONObject: ["phone": code.id, "sealed": sealed])
    }
}
