import Foundation

@main struct DetectorAnnounceRegression {
    static func check(_ ok: Bool, _ msg: String) { if !ok { print("FAIL: \(msg)"); exit(1) } }
    static func main() {
        let body = DetectorAnnounce.body(host: "192.168.10.50:5601", roadMask: true, model: "Lookout Teacher S")
        check(body["model"] as? String == "Lookout Teacher S", "model name sent")
        check(body["enabled"] as? Bool == true && body["host"] as? String == "192.168.10.50:5601" && body["roadMask"] as? Bool == true, "existing fields kept")
        check(DetectorAnnounce.body(host: "h", roadMask: false, model: "  ")["model"] == nil, "blank model left out")
        let long = DetectorAnnounce.body(host: "h", roadMask: false, model: String(repeating: "é", count: 80))["model"] as? String
        check(long?.unicodeScalars.count == 64, "model capped at 64")
        let json = try! JSONSerialization.data(withJSONObject: body)
        check(String(decoding: json, as: UTF8.self).contains("\"model\":\"Lookout Teacher S\""), "json carries model")
        print("Detector announce regression passed")
    }
}
