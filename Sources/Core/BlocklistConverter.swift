import Foundation

/// Turns EasyList-syntax text into WebKit content-blocker rules. Only the subset WebKit can
/// express safely is kept: `||domain^` network rules with simple options, and generic
/// `##selector` hiding rules with plain selectors. Everything else is skipped.
enum BlocklistConverter {
    private static let types: [String: String] = [
        "script": "script", "image": "image", "stylesheet": "style-sheet", "font": "font",
        "media": "media", "subdocument": "document", "xmlhttprequest": "raw", "ping": "ping",
        "websocket": "websocket", "other": "other",
    ]
    private static let domain = try! NSRegularExpression(pattern: "^[a-z0-9-]+(\\.[a-z0-9-]+)+$")
    // #id, .class, or tag/ * with one attribute test. No combinators, pseudo-classes or commas.
    private static let selector = try! NSRegularExpression(
        pattern: "^([#.][A-Za-z0-9_-]+|[a-z]*\\[[a-z-]+([\\^$*]?=\"[^\"\\\\]*\")?\\])$")

    /// Suffix for the compiled lists' ids: the whole VERSION line ("2026-12-22 99525" becomes
    /// "2026-12-22-99525"), so a rebuild on the same day with new rules still recompiles.
    static func cacheVersion(_ versionFile: String?) -> String {
        let line = (versionFile ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let v = line.trimmingCharacters(in: .whitespaces).split(separator: " ").joined(separator: "-")
        return v.isEmpty ? "0" : v
    }

    static func networkRule(_ line: String) -> [String: Any]? {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix("||"), !line.contains("#") else { return nil }
        let body = line.dropFirst(2)
        let parts = body.split(separator: "$", maxSplits: 1, omittingEmptySubsequences: false)
        var host = String(parts[0])
        if host.hasSuffix("^|") { host.removeLast(2) } else if host.hasSuffix("^") { host.removeLast() }
        host = host.lowercased()
        guard matches(domain, host) else { return nil }

        var trigger: [String: Any] = [
            "url-filter": "^https?://([^/]+\\.)?" + host.replacingOccurrences(of: ".", with: "\\.") + "[/:]",
        ]
        var resourceTypes: [String] = []
        if parts.count == 2 {
            for option in parts[1].split(separator: ",").map(String.init) {
                switch option {
                case "third-party", "3p": trigger["load-type"] = ["third-party"]
                case "~third-party", "1p", "first-party": trigger["load-type"] = ["first-party"]
                case "important": break
                default:
                    guard let t = types[option] else { return nil }   // ~type, domain=, redirect= ...
                    resourceTypes.append(t)
                }
            }
        }
        if !resourceTypes.isEmpty { trigger["resource-type"] = resourceTypes }
        return ["trigger": trigger, "action": ["type": "block"]]
    }

    static func cosmeticSelector(_ line: String) -> String? {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix("##") else { return nil }
        let sel = String(line.dropFirst(2))
        return matches(selector, sel) ? sel : nil
    }

    static func convert(_ text: String, selectorsPerRule: Int = 200) -> [[String: Any]] {
        var network: [[String: Any]] = []
        var seen = Set<String>()
        var selectors: [String] = []
        var seenSelectors = Set<String>()
        text.enumerateLines { line, _ in
            if let rule = networkRule(line) {
                let key = line.trimmingCharacters(in: .whitespaces)
                if seen.insert(key).inserted { network.append(rule) }
            } else if let sel = cosmeticSelector(line), seenSelectors.insert(sel).inserted {
                selectors.append(sel)
            }
        }
        let hides = stride(from: 0, to: selectors.count, by: selectorsPerRule).map { start -> [String: Any] in
            let batch = selectors[start..<min(start + selectorsPerRule, selectors.count)]
            return ["trigger": ["url-filter": ".*"],
                    "action": ["type": "css-display-none", "selector": batch.joined(separator: ", ")]]
        }
        return network + hides
    }

    static func chunks(_ rules: [[String: Any]], maxPerFile: Int) -> [[[String: Any]]] {
        stride(from: 0, to: rules.count, by: maxPerFile).map { Array(rules[$0..<min($0 + maxPerFile, rules.count)]) }
    }

    private static func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
}
