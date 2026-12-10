import Foundation

enum QuickAction: String, Identifiable {
    case focus, capture, feeling, plan
    var id: String { rawValue }
    var url: URL { URL(string: "lockedin-focus://\(rawValue)")! }
    init?(url: URL) {
        guard url.scheme == "lockedin-focus", url.path.isEmpty, url.query == nil,
              url.fragment == nil, url.user == nil, url.password == nil, url.port == nil,
              let host = url.host, let action = Self(rawValue: host) else { return nil }
        self = action
    }
}
