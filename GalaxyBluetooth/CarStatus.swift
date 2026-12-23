import Foundation

struct CarStatus: Codable, Equatable {
    struct Drive: Codable, Equatable {
        var end: Double, distanceKm: Double, minutes: Int, assistedPercent: Int, takeovers: Int?
    }
    var state: String?
    var latitude: Double?, longitude: Double?, locatedAt: Double?
    var etaSeconds: Double?
    var voltage: Double?, freeGiB: Double?
    var drive: Drive?
    var metric: Bool?
    var seen: Double

    var driving: Bool { state == "driving" }
    var alert: String? {
        if state == "parked", let voltage, voltage > 0, voltage < 11.8 { return "battery" }
        if let freeGiB, freeGiB < 2 { return "storage" }
        return nil
    }

    private static func object(_ data: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] }

    static func home(_ data: Data, now: Double) -> CarStatus? {
        guard let value = object(data), value["schemaVersion"] as? Int == 1 else { return nil }
        var status = CarStatus(seen: now)
        status.state = value["state"] as? String
        if let place = value["location"] as? [String: Any], let latitude = place["latitude"] as? Double, let longitude = place["longitude"] as? Double,
           abs(latitude) <= 90, abs(longitude) <= 180 {
            status.latitude = latitude; status.longitude = longitude
            status.locatedAt = place["live"] as? Bool == true ? now : place["recordedAt"] as? Double
        }
        if let trip = value["trip"] as? [String: Any], trip["arrived"] as? Bool != true { status.etaSeconds = trip["remainingSeconds"] as? Double }
        let health = value["health"] as? [String: Any]
        status.voltage = health?["batteryVoltage"] as? Double
        status.freeGiB = health?["freeGiB"] as? Double
        status.drive = drive(value["lastDrive"] as? [String: Any])
        return status
    }

    /// Older StarPilot versions have no single status page, so the parts they do have are read instead.
    static func older(state: Data, stats: Data?, now: Double) -> CarStatus? {
        guard let value = object(state) else { return nil }
        var status = CarStatus(seen: now)
        status.state = value["state"] as? String
        if let stats = stats.flatMap(object) {
            status.drive = drive(stats["lastDrive"] as? [String: Any])
            status.metric = stats["isMetric"] as? Bool
        }
        return status
    }

    private static func drive(_ value: [String: Any]?) -> Drive? {
        guard let value, let meters = value["distanceMeters"] as? Double, let seconds = value["durationSeconds"] as? Double, seconds > 0,
              meters >= 0, meters < 1e8, seconds < 1e7, let start = value["startTime"] as? Double else { return nil }
        let engaged = min(max(value["engagedSeconds"] as? Double ?? 0, 0), seconds)
        return Drive(end: value["endTime"] as? Double ?? start + seconds, distanceKm: meters / 1000, minutes: Int((seconds / 60).rounded()),
                     assistedPercent: Int((100 * engaged / seconds).rounded()), takeovers: value["takeovers"] as? Int)
    }

    /// What the car did not say this time stays as it was last known.
    func keeping(_ old: CarStatus?) -> CarStatus {
        guard let old else { return self }
        var result = self
        if latitude == nil { result.latitude = old.latitude; result.longitude = old.longitude; result.locatedAt = old.locatedAt }
        result.drive = drive ?? old.drive
        result.metric = metric ?? old.metric
        return result
    }
}
