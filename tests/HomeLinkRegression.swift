import Foundation

@main
struct HomeLinkRegression {
    static func main() throws {
        let vector = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "tests/Fixtures/HomeLinkVector.json"))) as! [String: Any]
        let phone = vector["phone"] as! String, key = vector["key"] as! String
        let link = "starpilot://home-link?v=1&id=\(phone)&key=\(key)&home=My+House&hook=http%3A%2F%2F192.168.1.10%3A8123%2Fapi%2Fwebhook%2Fabc&hook=https%3A%2F%2Fexample.org%2Fapi%2Fwebhook%2Fabc"
        let code = HomeLinkCode.parse(link)!
        precondition(code.home == "My House" && code.hooks.count == 2 && code.key == Data(0..<32))

        for direction in [HomeSeal.toPhone, HomeSeal.toHome] {
            let row = vector[direction] as! [String: Any]
            let opened = HomeSeal.open(row["sealed"] as! String, code: code, direction: direction)!
            let message = try JSONSerialization.jsonObject(with: opened) as! NSDictionary
            precondition(message == row["message"] as! NSDictionary)
        }
        let sealed = (vector["to-phone"] as! [String: Any])["sealed"] as! String
        precondition(HomeSeal.open(sealed, code: code, direction: HomeSeal.toHome) == nil)
        precondition(HomeSeal.open("AAAA", code: code, direction: HomeSeal.toPhone) == nil)

        for bad in ["https://home-link?v=1", link.replacingOccurrences(of: "v=1", with: "v=2"), link.replacingOccurrences(of: key, with: "short"),
                    link.replacingOccurrences(of: phone, with: "../../etc")] { precondition(HomeLinkCode.parse(bad) == nil) }
        precondition(HomeLinkCode.hook("http://example.org/api/webhook/a") == nil)
        precondition(HomeLinkCode.hook("http://172.32.0.1/api/webhook/a") == nil)
        precondition(HomeLinkCode.hook("https://example.org/other") == nil)
        precondition(HomeLinkCode.hook("http://homeassistant.local:8123/api/webhook/a") != nil)

        let home = """
        {"v":1,"seq":5,"at":1,"home":{"name":"Home","car":{"name":"Car","state":null,"atHome":true,"lastSeen":1.5,"latitude":null,"longitude":null,"locatedAt":null,"etaSeconds":null,"approaching":false},
        "doors":[{"id":"cover.g","name":"Garage","state":"closed"}],"offer":{"id":"a","kind":"garage","title":"Almost home","message":"Open?","expires":100,"entities":[{"id":"cover.g","name":"Garage","door":true}]},
        "drive":null,"health":null,"briefing":null,"usualLeave":null,"offload":null,"notifies":false,"metric":true}}
        """
        let message = try HomeSeal.seal(Data(home.utf8), code: code, direction: HomeSeal.toPhone)
        let update = HomeUpdate.open(message, code: code, after: 4)!
        precondition(update.home.activeOffer(at: Date(timeIntervalSince1970: 99)) != nil && update.home.activeOffer(at: Date(timeIntervalSince1970: 101)) == nil)
        precondition(HomeUpdate.open(message, code: code, after: 5) == nil)

        let request = try JSONSerialization.jsonObject(with: HomeRequest(.garageOpen, code: code, target: "cover.g").body) as! [String: String]
        let inner = try JSONSerialization.jsonObject(with: HomeSeal.open(request["sealed"]!, code: code, direction: HomeSeal.toHome)!) as! [String: Any]
        precondition(request["phone"] == phone && inner["action"] as? String == "garage_open" && (inner["id"] as! String).count == 32 && inner["offer"] == nil)
        if CommandLine.arguments.contains("--emit") { print(request["sealed"]!) }
        print("Home link checks passed")
    }
}
