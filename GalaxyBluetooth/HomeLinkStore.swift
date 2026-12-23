import SwiftUI
import Security
import UserNotifications

@MainActor
final class HomeLinkStore: ObservableObject {
    static let shared = HomeLinkStore()
    nonisolated static let notificationType = "home"

    enum Failure: LocalizedError {
        case unreadable, unreachable, refused, storage
        var errorDescription: String? {
            switch self {
            case .unreadable: String(localized: "That isn’t a Home Assistant link code. In Home Assistant, open StarPilot, then Configure, then Link a phone.")
            case .unreachable: String(localized: "Your home didn’t answer. Connect to your home Wi-Fi or your comma, then try again.")
            case .refused: String(localized: "Your home didn’t do that. Check that it’s still offered and try again.")
            case .storage: String(localized: "Couldn’t save the link on this iPhone.")
            }
        }
    }

    @Published private(set) var code: HomeLinkCode?
    @Published private(set) var home: HomeSnapshot?
    @Published private(set) var updatedAt: Date?
    @Published private(set) var working: HomeAction?
    @Published var problem: String?
    @Published var notice: String?
    @Published private(set) var dismissedOffer: String?

    var transport: (any GalaxyRequestTransport)?
    private var sequence: Int64 = 0
    private var refreshing = false
    private var lastRefresh = Date.distantPast
    private var hurryUntil = Date.distantPast
    private var workingHook: URL?
    private var hooksRetry = Date.distantPast
    private var notifiedOffer: String?
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    init() { code = HomeLinkKeychain.load() }

    var linked: Bool { code != nil }
    var stale: Bool { updatedAt.map { Date().timeIntervalSince($0) > 180 } ?? true }
    var offer: HomeSnapshot.Offer? {
        guard !stale, let offer = home?.activeOffer(at: Date()), offer.id != dismissedOffer else { return nil }
        return offer
    }

    nonisolated static func handles(_ url: URL) -> Bool { url.scheme == "starpilot" && url.host == "home-link" }

    func link(_ text: String) async -> Bool {
        problem = nil
        guard let new = HomeLinkCode.parse(text) else { problem = Failure.unreadable.errorDescription; return false }
        let previous = code
        reset()
        code = new
        var reached = await sync(timeout: 8)
        if !reached { reached = await relaySync() }
        guard reached else {
            code = previous
            problem = Failure.unreachable.errorDescription
            return false
        }
        guard HomeLinkKeychain.save(new) else { code = previous; problem = Failure.storage.errorDescription; return false }
        notice = String(localized: "Linked to \(new.home).")
        if home?.notifies != true {
            Task {
                try? await Task.sleep(for: .seconds(1))
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            }
        }
        return true
    }

    func unlink() {
        HomeLinkKeychain.remove()
        reset()
        code = nil
    }

    private func reset() {
        home = nil; updatedAt = nil; sequence = 0; workingHook = nil; hooksRetry = .distantPast
        notifiedOffer = nil; dismissedOffer = nil; lastRefresh = .distantPast
    }

    /// Called every few seconds while the app is running.
    func tick(watching: Bool) {
        guard linked, !refreshing else { return }
        let interval: TimeInterval = Date() < hurryUntil || offer != nil || home?.car.approaching == true ? 3 : watching ? 6 : 20
        guard Date().timeIntervalSince(lastRefresh) >= interval else { return }
        Task { await refresh() }
    }

    func refresh() async {
        guard let code, !refreshing else { return }
        refreshing = true
        lastRefresh = Date()
        defer { refreshing = false }
        if let transport, transport.connected, let response = try? await transport.request(path: "/api/home/box?phone=\(code.id)", method: "GET", headers: [:], body: Data()),
           response.status == 200, let box = try? JSONDecoder().decode(Box.self, from: response.bodyData), let sealed = box.sealed, (box.ageMs ?? 0) < 120_000 {
            guard self.code == code else { return }
            receive(sealed, code: code, age: (box.ageMs ?? 0) / 1000)
            if (box.ageMs ?? 0) < 45_000 { return }
        }
        if Date() >= hooksRetry || workingHook != nil { _ = await sync(timeout: 5) }
    }

    private struct Box: Decodable { let sealed: String?, ageMs: Double? }
    private struct Answer: Decodable { let done: Bool, sealed: String }

    private func receive(_ sealed: String, code: HomeLinkCode, age: TimeInterval = 0) {
        guard let update = HomeUpdate.open(sealed, code: code, after: sequence) else { return }
        sequence = update.seq
        home = update.home
        updatedAt = Date().addingTimeInterval(-age)
        announce(update.home)
    }

    private func sync(timeout: TimeInterval) async -> Bool {
        guard let code, let request = try? HomeRequest(.sync, code: code) else { return false }
        return await direct(request, code: code, timeout: timeout) != nil
    }

    /// The first link can go through the car when this iPhone is not at home.
    private func relaySync() async -> Bool {
        guard let code, let transport, transport.connected else { return false }
        for _ in 0..<8 {
            if let request = try? HomeRequest(.sync, code: code) { _ = await relay(request) }
            if let response = try? await transport.request(path: "/api/home/box?phone=\(code.id)", method: "GET", headers: [:], body: Data()),
               response.status == 200, let sealed = (try? JSONDecoder().decode(Box.self, from: response.bodyData))?.sealed {
                receive(sealed, code: code)
                if home != nil { return true }
            }
            try? await Task.sleep(for: .seconds(2))
        }
        return false
    }

    /// Straight to Home Assistant. Nil when it could not be reached.
    private func direct(_ request: HomeRequest, code: HomeLinkCode, timeout: TimeInterval) async -> Bool? {
        for hook in ([workingHook].compactMap { $0 } + code.hooks.filter { $0 != workingHook }) {
            var message = URLRequest(url: hook, timeoutInterval: timeout)
            message.httpMethod = "POST"
            message.setValue("application/json", forHTTPHeaderField: "Content-Type")
            message.httpBody = request.body
            guard let (data, response) = try? await session.data(for: message, delegate: nil), (response as? HTTPURLResponse)?.statusCode == 200,
                  let answer = try? JSONDecoder().decode(Answer.self, from: data), self.code == code,
                  HomeSeal.open(answer.sealed, code: code, direction: HomeSeal.toPhone) != nil else { continue }
            workingHook = hook
            receive(answer.sealed, code: code)
            return answer.done
        }
        workingHook = nil
        hooksRetry = Date().addingTimeInterval(30)
        return nil
    }

    private func relay(_ request: HomeRequest) async -> Bool {
        guard let transport, transport.connected else { return false }
        let response = try? await transport.request(path: "/api/home/request", method: "POST", headers: ["Content-Type": "application/json"], body: request.body)
        return response?.status == 200
    }

    func perform(_ action: HomeAction, door: String? = nil, offer: HomeSnapshot.Offer? = nil) async {
        guard let code, working == nil else { return }
        working = action
        problem = nil
        defer { working = nil }
        if action == .dismiss { dismissedOffer = offer?.id }
        guard let request = try? HomeRequest(action, code: code, target: door, offer: offer?.id) else { return }
        let before = home?.doors
        switch await direct(request, code: code, timeout: 5) {
        case true?:
            hurryUntil = Date().addingTimeInterval(30)
        case false?:
            problem = Failure.refused.errorDescription
        case nil:
            guard await relay(request) else {
                if action != .dismiss { problem = Failure.unreachable.errorDescription }
                return
            }
            hurryUntil = Date().addingTimeInterval(30)
            guard action == .garageOpen || action == .garageClose else { return }
            // Through the car there is no direct answer, so the door itself has to show it.
            for _ in 0..<20 {
                try? await Task.sleep(for: .seconds(2))
                await refresh()
                if home?.doors != before { return }
            }
            problem = String(localized: "Your home hasn’t confirmed that yet. Check the door before you drive in.")
        }
    }

    /// Only when Home Assistant has no phone to notify, so nothing arrives twice.
    private func announce(_ home: HomeSnapshot) {
        guard home.notifies != true, let offer = home.activeOffer(at: Date()), offer.id != notifiedOffer,
              UIApplication.shared.applicationState != .active else { return }
        notifiedOffer = offer.id
        let content = UNMutableNotificationContent()
        content.title = offer.title
        content.body = offer.message
        content.sound = .default
        content.interruptionLevel = .active
        content.userInfo = ["type": Self.notificationType]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "home-offer", content: content, trigger: nil))
    }

    #if targetEnvironment(simulator)
    func preview(_ home: HomeSnapshot) {
        code = HomeLinkCode(id: "0011223344556677", key: Data(count: 32), home: "Home", hooks: [])
        self.home = home
        updatedAt = Date()
        lastRefresh = .distantFuture
    }
    #endif
}

private enum HomeLinkKeychain {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: "link.galaxy.home", kSecAttrAccount as String: "home"]

    static func load() -> HomeLinkCode? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(HomeLinkCode.self, from: data)
    }

    static func save(_ code: HomeLinkCode) -> Bool {
        guard let data = try? JSONEncoder().encode(code) else { return false }
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func remove() { SecItemDelete(query as CFDictionary) }
}
