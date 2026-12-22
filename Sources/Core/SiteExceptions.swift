import Foundation

/// Sites where the user turned blocking off. Stored without a leading "www.".
enum SiteExceptions {
    static func normalise(_ host: String) -> String {
        let h = host.lowercased()
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    static func contains(_ hosts: [String], host: String?) -> Bool {
        guard let host else { return false }
        let h = normalise(host)
        return hosts.contains { h == $0 || h.hasSuffix("." + $0) }
    }

    /// The saved hosts with a private session's changes on top: true adds a host, false removes it.
    static func overlaid(_ saved: [String], with overlay: [String: Bool]) -> [String] {
        saved.filter { overlay[$0] != false }
            + overlay.filter { $0.value && !saved.contains($0.key) }.map(\.key).sorted()
    }
}
