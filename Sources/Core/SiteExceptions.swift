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

    /// One rule that cancels every earlier rule on these sites (and their subdomains).
    /// Nil when there are no exceptions, since WebKit rejects an empty if-domain list.
    static func ruleListJSON(hosts: [String]) -> String? {
        guard !hosts.isEmpty else { return nil }
        let rule: [String: Any] = ["trigger": ["url-filter": ".*", "if-domain": hosts.map { "*" + $0 }],
                                   "action": ["type": "ignore-previous-rules"]]
        guard let data = try? JSONSerialization.data(withJSONObject: [rule]) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
