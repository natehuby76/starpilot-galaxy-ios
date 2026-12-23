import Foundation

@main struct CarStatusRegression {
    static func main() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: "tests/Fixtures/CarStatus.json"))
        guard let status = CarStatus.home(data, now: 1_700_002_000) else { fatalError("Car status was not read") }
        precondition(status.state == "parked" && status.latitude == 43.6 && status.locatedAt == 1_700_000_000.5 && status.etaSeconds == 600)
        precondition(status.alert == "battery" && status.freeGiB == 40.5)
        precondition(status.drive == .init(end: 1_700_001_560, distanceKm: 18.4, minutes: 26, assistedPercent: 82, takeovers: 3))
        let saved = try JSONDecoder().decode(CarStatus.self, from: JSONEncoder().encode(status))
        precondition(saved == status)

        let older = CarStatus.older(state: Data(#"{"state":"driving","maxAgeMs":2000}"#.utf8), stats: nil, now: 1_700_003_000)
        guard let kept = older?.keeping(status) else { fatalError("Older status was not read") }
        precondition(kept.driving && kept.latitude == 43.6 && kept.locatedAt == 1_700_000_000.5 && kept.drive == status.drive)
        precondition(kept.etaSeconds == nil && kept.voltage == nil && kept.alert == nil)
        let stats = Data(#"{"isMetric":false,"lastDrive":{"startTime":100.0,"distanceMeters":1000.0,"durationSeconds":60.0,"engagedSeconds":90.0}}"#.utf8)
        let drive = CarStatus.older(state: Data(#"{"state":null}"#.utf8), stats: stats, now: 1)
        precondition(drive?.metric == false && drive?.drive?.assistedPercent == 100 && drive?.drive?.end == 160)
        precondition(CarStatus.home(Data("[]".utf8), now: 1) == nil && CarStatus.home(Data(#"{"schemaVersion":2}"#.utf8), now: 1) == nil)
        print("Car status checks passed")
    }
}
