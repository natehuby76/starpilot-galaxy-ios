import Foundation

@main struct UpdateRelayRegression {
    static func main() {
        let user = "u1234567890123456789012x", pass = "p1234567890123456789012y"
        let auth = "Basic " + Data("\(user):\(pass)".utf8).base64EncodedString()
        func head(_ target: String, _ extra: String = "Proxy-Authorization: \(auth)") -> String {
            "CONNECT \(target) HTTP/1.1\r\nHost: \(target)\r\n\(extra)"
        }

        let ok = UpdateRelay.parseConnect(head("github.com:443"), user: user, password: pass)
        precondition(ok?.host == "github.com" && ok?.port == 443)
        precondition(UpdateRelay.parseConnect(head("github.com:443", ""), user: user, password: pass) == nil)
        precondition(UpdateRelay.parseConnect(head("github.com:443", "Proxy-Authorization: Basic AAAA"), user: user, password: pass) == nil)
        precondition(UpdateRelay.parseConnect(head("github.com:443", "proxy-authorization: " + auth), user: user, password: pass) != nil)
        precondition(UpdateRelay.parseConnect("GET http://github.com/ HTTP/1.1\r\nProxy-Authorization: \(auth)", user: user, password: pass) == nil)
        precondition(UpdateRelay.parseConnect(head("github.com"), user: user, password: pass) == nil)
        precondition(UpdateRelay.parseConnect(head("github.com:abc"), user: user, password: pass) == nil)

        precondition(UpdateRelay.hostAllowed("github.com", port: 443))
        precondition(UpdateRelay.hostAllowed("GitLab.com", port: 443))
        precondition(UpdateRelay.hostAllowed("update.firestar.link", port: 443))
        precondition(UpdateRelay.hostAllowed("codeload.github.com", port: 443))
        precondition(UpdateRelay.hostAllowed("objects.githubusercontent.com", port: 443))
        precondition(!UpdateRelay.hostAllowed("github.com", port: 80))
        precondition(!UpdateRelay.hostAllowed("github.com", port: 22))
        precondition(!UpdateRelay.hostAllowed("evilgithub.com", port: 443))
        precondition(!UpdateRelay.hostAllowed("github.com.evil.test", port: 443))
        precondition(!UpdateRelay.hostAllowed(".github.com", port: 443))
        precondition(!UpdateRelay.hostAllowed("192.168.10.1", port: 443))
        precondition(!UpdateRelay.hostAllowed("", port: 443))
        print("update relay ok")
    }
}
