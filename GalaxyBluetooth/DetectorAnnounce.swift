import Foundation

enum DetectorAnnounce {
    static let modelLimit = 64

    static func modelField(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(String.UnicodeScalarView(trimmed.unicodeScalars.prefix(modelLimit)))
    }

    static func body(host: String, roadMask: Bool, model: String) -> [String: Any] {
        var fields: [String: Any] = ["enabled": true, "host": host, "roadMask": roadMask]
        if let model = modelField(model) { fields["model"] = model }
        return fields
    }
}
