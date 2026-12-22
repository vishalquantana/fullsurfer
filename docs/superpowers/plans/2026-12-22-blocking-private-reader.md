# FullSurfer 1.1 (blocking, private tabs, reader, double-tap bubble) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship FullSurfer 1.1 with five changes, keeping the page chrome-free until a one-finger double tap:
- real on-device blocking of ads, trackers and cookie banners
- turning blocking off for one site
- private tabs
- reader mode
- a double-tap action bubble

**Architecture:**
- **Pure logic** goes in `Sources/Core/` and is unit-tested by a new host-less `FullSurferTests` target. It covers EasyList conversion, the exception rule JSON, bubble placement and filtering private tabs out of saved state.
- **Generated blocklists** are JSON resources produced by a hand-run Swift tool. They're compiled with `WKContentRuleListStore` and cached by version.
- **Cookie banners** use DuckDuckGo's self-starting `autoconsent.standalone.js`. It's wrapped in a per-site guard and injected as a user script.
- **Private tabs** share one non-persistent `WKWebsiteDataStore`.
- **Reader mode** runs Readability.js in the page and renders the result in a JS-off overlay web view.

**Tech Stack:** Swift 5, SwiftUI, WebKit (WKContentRuleList, WKUserScript), XCTest, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-22-blocking-private-reader-design.md`

## Global Constraints

- Nothing new may appear on the page by default. New UI appears only in the double-tap bubble, the command panel, the curved tab view, toasts or sheets.
- iOS deployment target stays at 17.0. No Swift packages; vendored JS/CSS only.
- No network calls of our own at runtime. Lists are bundled; rule updates are out of scope.
- `MARKETING_VERSION` "1.1" and `CURRENT_PROJECT_VERSION` "5" on all three targets.
- Attribution:
  - EasyList and EasyPrivacy (CC BY-SA 3.0, https://easylist.to)
  - DuckDuckGo autoconsent (MPL 2.0, https://github.com/duckduckgo/autoconsent)
  - Mozilla Readability (Apache 2.0, https://github.com/mozilla/readability)
- Copy style: plain, short sentences, no em dashes. Toasts follow the existing style (e.g. "Blocking off for example.com").
- Project file is generated: after touching `project.yml` or adding files, run `xcodegen generate`.
- Before each commit, scan for private IDs (team ID, bundle IDs from `Local.xcconfig`): `git diff --cached | grep -E "$(grep -E 'DEVELOPMENT_TEAM|APP_BUNDLE_ID' Local.xcconfig | sed 's/.*= *//' | paste -sd'|' -)"` must print nothing.

Simulator used for tests and builds below: `SIM="platform=iOS Simulator,name=iPhone 17 Pro"`. If it doesn't exist, pick one from `xcrun simctl list devices available | grep iPhone`.

---

### Task 1: Core logic module + unit-test target

**Files:**
- Create: `Sources/Core/BlocklistConverter.swift`
- Create: `Sources/Core/SiteExceptions.swift`
- Create: `Sources/Core/BubbleLayout.swift`
- Create: `Sources/Core/TabPersistence.swift`
- Create: `Tests/BlocklistConverterTests.swift`
- Create: `Tests/SiteExceptionsTests.swift`
- Create: `Tests/BubbleLayoutTests.swift`
- Create: `Tests/TabPersistenceTests.swift`
- Modify: `project.yml` (add the test target)

**Interfaces:**
- Produces:
  - `enum BlocklistConverter { static func networkRule(_ line: String) -> [String: Any]?; static func cosmeticSelector(_ line: String) -> String?; static func convert(_ text: String, selectorsPerRule: Int = 200) -> [[String: Any]]; static func chunks(_ rules: [[String: Any]], maxPerFile: Int) -> [[[String: Any]]] }`
  - `enum SiteExceptions { static func normalise(_ host: String) -> String; static func contains(_ hosts: [String], host: String?) -> Bool; static func ruleListJSON(hosts: [String]) -> String? }`
  - `enum BubbleLayout { static let size: CGSize; static func centre(tap: CGPoint, in bounds: CGRect) -> CGPoint }`
  - `enum TabPersistence { struct Entry { let url: String; let id: String; let isPrivate: Bool }; static func saved(_ entries: [Entry], current: Int) -> (urls: [String], ids: [String], current: Int) }`

- [ ] **Step 1: Add the test target to `project.yml`**

Append under `targets:`:

```yaml
  # Pure logic only (Sources/Core), so no host app is needed.
  FullSurferTests:
    type: bundle.unit-test
    platform: iOS
    sources: [Tests, Sources/Core]
    settings:
      base:
        GENERATE_INFOPLIST_FILE: YES
        SWIFT_VERSION: "5.0"
        PRODUCT_BUNDLE_IDENTIFIER: $(APP_BUNDLE_ID).tests
schemes:
  FullSurfer:
    build:
      targets:
        FullSurfer: all
    test:
      targets: [FullSurferTests]
```

`Sources/Core` is also inside `Sources`, so the app target compiles it too. No other change is needed.

- [ ] **Step 2: Write the failing tests**

`Tests/BlocklistConverterTests.swift`:

```swift
import XCTest

final class BlocklistConverterTests: XCTestCase {
    func testPlainDomainRuleBlocksAllLoads() throws {
        let rule = try XCTUnwrap(BlocklistConverter.networkRule("||ads.example.com^"))
        let trigger = rule["trigger"] as! [String: Any]
        XCTAssertEqual(trigger["url-filter"] as? String, "^https?://([^/]+\\.)?ads\\.example\\.com[/:]")
        XCTAssertNil(trigger["load-type"])
        XCTAssertEqual((rule["action"] as! [String: Any])["type"] as? String, "block")
    }

    func testThirdPartyAndTypeOptions() throws {
        let rule = try XCTUnwrap(BlocklistConverter.networkRule("||track.example.net^$third-party,script,image"))
        let trigger = rule["trigger"] as! [String: Any]
        XCTAssertEqual(trigger["load-type"] as? [String], ["third-party"])
        XCTAssertEqual(trigger["resource-type"] as? [String], ["script", "image"])
    }

    func testFirstPartyOption() throws {
        let rule = try XCTUnwrap(BlocklistConverter.networkRule("||x.example^$~third-party"))
        XCTAssertEqual((rule["trigger"] as! [String: Any])["load-type"] as? [String], ["first-party"])
    }

    func testUnsupportedLinesAreSkipped() {
        for line in ["! comment", "[Adblock Plus 2.0]", "@@||good.example^", "/banner/*/img^",
                     "||a.example^$domain=b.example", "||a.example^$redirect=noop.js",
                     "||a.example/path^", "||a.example^$~script", "example.com##.ad", ""] {
            XCTAssertNil(BlocklistConverter.networkRule(line), line)
        }
    }

    func testCosmeticSelectorsOnlySafeGenericOnes() {
        XCTAssertEqual(BlocklistConverter.cosmeticSelector("##.ad-banner"), ".ad-banner")
        XCTAssertEqual(BlocklistConverter.cosmeticSelector("###sponsored_box"), "#sponsored_box")
        XCTAssertEqual(BlocklistConverter.cosmeticSelector("##div[id^=\"ad-\"]"), "div[id^=\"ad-\"]")
        XCTAssertNil(BlocklistConverter.cosmeticSelector("example.com##.ad"))   // site-specific
        XCTAssertNil(BlocklistConverter.cosmeticSelector("##.ad:has(> img)"))   // extended syntax
        XCTAssertNil(BlocklistConverter.cosmeticSelector("#@#.ad"))             // exception
        XCTAssertNil(BlocklistConverter.cosmeticSelector("##body > div"))       // combinators not allowed
    }

    func testConvertBatchesSelectors() {
        let text = (1...5).map { "##.ad\($0)" }.joined(separator: "\n") + "\n||t.example^\n"
        let rules = BlocklistConverter.convert(text, selectorsPerRule: 2)
        let hides = rules.filter { (($0["action"] as! [String: Any])["type"] as! String) == "css-display-none" }
        XCTAssertEqual(hides.count, 3)
        XCTAssertEqual((hides[0]["action"] as! [String: Any])["selector"] as? String, ".ad1, .ad2")
        XCTAssertEqual(rules.count, 4)
    }

    func testConvertDeduplicatesNetworkRules() {
        let rules = BlocklistConverter.convert("||t.example^\n||t.example^\n")
        XCTAssertEqual(rules.count, 1)
    }

    func testChunks() {
        let rules = Array(repeating: ["x": 1] as [String: Any], count: 5)
        XCTAssertEqual(BlocklistConverter.chunks(rules, maxPerFile: 2).map(\.count), [2, 2, 1])
    }
}
```

`Tests/SiteExceptionsTests.swift`:

```swift
import XCTest

final class SiteExceptionsTests: XCTestCase {
    func testNormalise() {
        XCTAssertEqual(SiteExceptions.normalise("WWW.Example.COM"), "example.com")
        XCTAssertEqual(SiteExceptions.normalise("news.example.com"), "news.example.com")
    }

    func testContainsMatchesSubdomains() {
        XCTAssertTrue(SiteExceptions.contains(["example.com"], host: "www.example.com"))
        XCTAssertTrue(SiteExceptions.contains(["example.com"], host: "a.b.example.com"))
        XCTAssertFalse(SiteExceptions.contains(["example.com"], host: "notexample.com"))
        XCTAssertFalse(SiteExceptions.contains(["example.com"], host: nil))
    }

    func testRuleListJSON() throws {
        XCTAssertNil(SiteExceptions.ruleListJSON(hosts: []))
        let json = try XCTUnwrap(SiteExceptions.ruleListJSON(hosts: ["a.com", "b.org"]))
        let rules = try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [[String: Any]]
        XCTAssertEqual(rules.count, 1)
        let trigger = rules[0]["trigger"] as! [String: Any]
        XCTAssertEqual(trigger["url-filter"] as? String, ".*")
        XCTAssertEqual(trigger["if-domain"] as? [String], ["*a.com", "*b.org"])
        XCTAssertEqual((rules[0]["action"] as! [String: Any])["type"] as? String, "ignore-previous-rules")
    }
}
```

`Tests/BubbleLayoutTests.swift`:

```swift
import XCTest

final class BubbleLayoutTests: XCTestCase {
    let screen = CGRect(x: 0, y: 0, width: 800, height: 600)

    func testSitsAboveTheFingerInTheMiddle() {
        let c = BubbleLayout.centre(tap: CGPoint(x: 400, y: 300), in: screen)
        XCTAssertEqual(c.x, 400)
        XCTAssertLessThan(c.y, 300)
    }

    func testSitsBelowTheFingerNearTheTop() {
        let c = BubbleLayout.centre(tap: CGPoint(x: 400, y: 40), in: screen)
        XCTAssertGreaterThan(c.y, 40)
    }

    func testClampsInsideTheScreen() {
        let c = BubbleLayout.centre(tap: CGPoint(x: 5, y: 595), in: screen)
        XCTAssertEqual(c.x, 12 + BubbleLayout.size.width / 2)
        XCTAssertLessThanOrEqual(c.y + BubbleLayout.size.height / 2, 600 - 12)
    }
}
```

`Tests/TabPersistenceTests.swift`:

```swift
import XCTest

final class TabPersistenceTests: XCTestCase {
    typealias E = TabPersistence.Entry

    func testPrivateTabsAreDropped() {
        let out = TabPersistence.saved([E(url: "https://a", id: "1", isPrivate: false),
                                        E(url: "https://p", id: "2", isPrivate: true),
                                        E(url: "https://b", id: "3", isPrivate: false)], current: 2)
        XCTAssertEqual(out.urls, ["https://a", "https://b"])
        XCTAssertEqual(out.ids, ["1", "3"])
        XCTAssertEqual(out.current, 1)
    }

    func testCurrentPrivateFallsBackToPreviousNormalTab() {
        let out = TabPersistence.saved([E(url: "https://a", id: "1", isPrivate: false),
                                        E(url: "https://p", id: "2", isPrivate: true)], current: 1)
        XCTAssertEqual(out.current, 0)
    }

    func testAllPrivate() {
        let out = TabPersistence.saved([E(url: "https://p", id: "2", isPrivate: true)], current: 0)
        XCTAssertEqual(out.urls, [])
        XCTAssertEqual(out.current, 0)
    }
}
```

- [ ] **Step 3: Run the tests and watch them fail to compile**

Run: `xcodegen generate && xcodebuild test -project FullSurfer.xcodeproj -scheme FullSurfer -destination "$SIM" -only-testing:FullSurferTests 2>&1 | tail -20`
Expected: FAIL with "cannot find 'BlocklistConverter' in scope" (and the others).

- [ ] **Step 4: Implement the four core files**

`Sources/Core/BlocklistConverter.swift`:

```swift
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
```

`Sources/Core/SiteExceptions.swift`:

```swift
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
```

`Sources/Core/BubbleLayout.swift`:

```swift
import CoreGraphics

/// Where the double-tap bubble sits: above the finger (below it near the top edge),
/// always fully on screen.
enum BubbleLayout {
    static let size = CGSize(width: 292, height: 78)
    static let margin: CGFloat = 12
    static let lift: CGFloat = 40

    static func centre(tap: CGPoint, in bounds: CGRect) -> CGPoint {
        let half = CGSize(width: size.width / 2, height: size.height / 2)
        var y = tap.y < 120 ? tap.y + lift + half.height : tap.y - lift - half.height
        let x = min(max(tap.x, bounds.minX + margin + half.width), bounds.maxX - margin - half.width)
        y = min(max(y, bounds.minY + margin + half.height), bounds.maxY - margin - half.height)
        return CGPoint(x: x, y: y)
    }
}
```

`Sources/Core/TabPersistence.swift`:

```swift
import Foundation

/// What gets written to UserDefaults for the tab list. Private tabs are never saved.
enum TabPersistence {
    struct Entry {
        let url: String
        let id: String
        let isPrivate: Bool
    }

    static func saved(_ entries: [Entry], current: Int) -> (urls: [String], ids: [String], current: Int) {
        let kept = entries.enumerated().filter { !$0.element.isPrivate }
        // The selected tab, or the nearest normal tab before it.
        let selected = kept.lastIndex { $0.offset <= current } ?? 0
        return (kept.map(\.element.url), kept.map(\.element.id), selected)
    }
}
```

- [ ] **Step 5: Run the tests and confirm they pass**

Run: `xcodebuild test -project FullSurfer.xcodeproj -scheme FullSurfer -destination "$SIM" -only-testing:FullSurferTests 2>&1 | grep -E "Executed|error|failed" | tail -5`
Expected: `Executed 17 tests, with 0 failures`.

- [ ] **Step 6: Commit**

```bash
git add project.yml Sources/Core Tests
git commit -m "Add core logic for blocklists, site exceptions, bubble layout and tab saving, with unit tests"
```

---

### Task 2: Bundled EasyList + EasyPrivacy blocklists

**Files:**
- Create: `Tools/blocklists/main.swift`
- Create (generated): `Sources/Resources/Blocklists/blocklist-*.json`, `Sources/Resources/Blocklists/VERSION`
- Modify: `Sources/BrowserModel.swift` (delete `AdDomains`; rewrite `adRules`, `applyAdRules`, `compileAdRules`, and the `makeWebView` rule line)

**Interfaces:**
- Consumes: `BlocklistConverter.convert`, `BlocklistConverter.chunks`
- Produces:
  - `BrowserModel.blockLists: [WKContentRuleList]` (private), with `applyRules()` replacing `applyAdRules()` and `addRules(to: WKUserContentController)`.
  - Task 3 adds the exception list to `addRules`.

- [ ] **Step 1: Write the tool**

`Tools/blocklists/main.swift`:

```swift
// Regenerates Sources/Resources/Blocklists from EasyList + EasyPrivacy (CC BY-SA 3.0).
// Run by hand (LITE download, about 2 MB):
//   swiftc -O Tools/blocklists/main.swift Sources/Core/BlocklistConverter.swift -o /tmp/fs-blocklists && /tmp/fs-blocklists
import Foundation

let sources = ["https://easylist.to/easylist/easylist.txt", "https://easylist.to/easylist/easyprivacy.txt"]
let out = URL(fileURLWithPath: "Sources/Resources/Blocklists", isDirectory: true)
try? FileManager.default.removeItem(at: out)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

var text = ""
for source in sources {
    var request = URLRequest(url: URL(string: source)!)
    request.setValue("FullSurferBlocklistBuilder/1.0", forHTTPHeaderField: "User-Agent")
    let sem = DispatchSemaphore(value: 0)
    var body: String?
    URLSession.shared.dataTask(with: request) { data, _, _ in
        body = data.flatMap { String(data: $0, encoding: .utf8) }
        sem.signal()
    }.resume()
    sem.wait()
    guard let body else { fatalError("Could not download \(source)") }
    text += body + "\n"
}

let rules = BlocklistConverter.convert(text)
let files = BlocklistConverter.chunks(rules, maxPerFile: 40_000)
for (i, chunk) in files.enumerated() {
    let data = try JSONSerialization.data(withJSONObject: chunk)
    try data.write(to: out.appendingPathComponent("blocklist-\(i + 1).json"))
}
let stamp = ISO8601DateFormatter().string(from: Date()).prefix(10)
try "\(stamp) \(rules.count)\n".write(to: out.appendingPathComponent("VERSION"), atomically: true, encoding: .utf8)
print("Wrote \(rules.count) rules in \(files.count) files (\(stamp))")
```

The User-Agent is neutral, with no contact details.

- [ ] **Step 2: Run the tool (a LITE job). Check `cat ~/.cache/netmode` first; it's fine on either mode.**

Run: `swiftc -O Tools/blocklists/main.swift Sources/Core/BlocklistConverter.swift -o /tmp/fs-blocklists && /tmp/fs-blocklists && ls -la Sources/Resources/Blocklists`
Expected: `Wrote N rules in M files`, where N is roughly 20,000 to 60,000 and M is 1 or 2. Files are under 5 MB each.

- [ ] **Step 3: Make sure WebKit accepts every generated file**

Add a temporary test at `Tests/BlocklistCompileTests.swift`. Keep it: it guards future regenerations. It needs WebKit, which is available to iOS unit tests.

```swift
import XCTest
import WebKit

final class BlocklistCompileTests: XCTestCase {
    func testBundledListsCompile() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Sources/Resources/Blocklists").standardized
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let json = try String(contentsOf: file, encoding: .utf8)
            let done = expectation(description: file.lastPathComponent)
            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "test-\(file.lastPathComponent)", encodedContentRuleList: json) { list, error in
                XCTAssertNotNil(list, "\(file.lastPathComponent): \(String(describing: error))")
                done.fulfill()
            }
            wait(for: [done], timeout: 120)
        }
    }
}
```

Run: `xcodegen generate && xcodebuild test -project FullSurfer.xcodeproj -scheme FullSurfer -destination "$SIM" -only-testing:FullSurferTests/BlocklistCompileTests 2>&1 | grep -E "Executed|error:" | tail -5`
Expected: PASS. If WebKit rejects a selector or filter, the error names the rule index. Tighten the matching regex in `BlocklistConverter`, add a failing case to `BlocklistConverterTests`, regenerate, and rerun.

- [ ] **Step 4: Replace the built-in list in `BrowserModel.swift`**

Delete the whole `enum AdDomains { ... }` block.

Replace `private var adRules: WKContentRuleList?` with:

```swift
    private var blockLists: [WKContentRuleList] = []
```

In `makeWebView`, replace `if blockAds, let adRules { c.userContentController.add(adRules) }` with `addRules(to: c.userContentController)`.

In `toggleAds()`, replace `applyAdRules()` with `applyRules()`.

Replace `applyAdRules()` and `compileAdRules()` with:

```swift
    /// Adds the bundled block lists to one controller (and, from Task 3, the site exceptions after them).
    private func addRules(to controller: WKUserContentController) {
        guard blockAds else { return }
        blockLists.forEach(controller.add)
    }

    private func applyRules() {
        for tab in tabs {
            let controller = tab.webView.configuration.userContentController
            controller.removeAllContentRuleLists()
            addRules(to: controller)
        }
    }

    // Bundled EasyList + EasyPrivacy. Compiled once per list version, then looked up instantly.
    private func compileAdRules() {
        let bundle = Bundle.main
        let version = (bundle.url(forResource: "VERSION", withExtension: nil)
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "0")
            .split(separator: " ").first.map(String.init) ?? "0"
        let files = (bundle.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("blocklist-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let store = WKContentRuleListStore.default()!
        var compiled: [Int: WKContentRuleList] = [:]
        let group = DispatchGroup()
        for (i, file) in files.enumerated() {
            let id = "\(file.deletingPathExtension().lastPathComponent)-\(version)"
            group.enter()
            store.lookUpContentRuleList(forIdentifier: id) { found, _ in
                if let found {
                    DispatchQueue.main.async { compiled[i] = found; group.leave() }
                    return
                }
                let json = (try? String(contentsOf: file, encoding: .utf8)) ?? "[]"
                store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: json) { list, _ in
                    DispatchQueue.main.async { if let list { compiled[i] = list }; group.leave() }
                }
            }
        }
        group.notify(queue: .main) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.blockLists = compiled.keys.sorted().compactMap { compiled[$0] }
                self.applyRules()
            }
        }
        // Old compiled versions (including the original "ads-v1") are just disk space.
        store.getAvailableContentRuleListIdentifiers { ids in
            for old in ids ?? [] where !old.hasSuffix("-\(version)") && old != "exceptions" {
                store.removeContentRuleList(forIdentifier: old) { _ in }
            }
        }
    }
```

`XcodeGen` adds `.json` files under `Sources/` as resources automatically. Resources are flat in the bundle, which is why `subdirectory: nil` is used.

- [ ] **Step 5: Build, then check that blocking works in the simulator**

Run: `xcodegen generate && xcodebuild build -project FullSurfer.xcodeproj -scheme FullSurfer -destination "$SIM" 2>&1 | grep -E "error:|BUILD" | tail -5`
Expected: `** BUILD SUCCEEDED **`.

Also confirm the resources were copied:
`find ~/Library/Developer/Xcode/DerivedData -path "*Debug-iphonesimulator/FullSurfer.app/blocklist-1.json" | head -1` should print a path.

- [ ] **Step 6: Commit**

```bash
git add Tools/blocklists Sources/Resources/Blocklists Sources/BrowserModel.swift Tests/BlocklistCompileTests.swift
git commit -m "Block ads and trackers with bundled EasyList and EasyPrivacy rules"
```

---

### Task 3: Turn blocking off for one site

**Files:**
- Modify: `Sources/BrowserModel.swift` (state, toggle, exception list in `addRules`)
- Modify: `Sources/CommandPanel.swift` (`tools` row)

**Interfaces:**
- Consumes: `SiteExceptions.normalise`, `SiteExceptions.contains`, `SiteExceptions.ruleListJSON`, and `addRules`/`applyRules` from Task 2.
- Produces:
  - `@Published var unblockedHosts: [String]`
  - `var currentSiteUnblocked: Bool`
  - `func toggleBlockingForCurrentSite()`
  - Task 4 relies on `unblockedHosts`.

- [ ] **Step 1: Add the state and the exception list to the model**

Next to the other `@Published` settings, add:

```swift
    @Published var unblockedHosts = UserDefaults.standard.stringArray(forKey: "unblockedHosts") ?? []
```

Next to `blockLists`, add:

```swift
    private var exceptionList: WKContentRuleList?
```

Change `addRules(to:)` so exceptions go last, which they must for `ignore-previous-rules` to work:

```swift
    private func addRules(to controller: WKUserContentController) {
        guard blockAds else { return }
        blockLists.forEach(controller.add)
        if let exceptionList { controller.add(exceptionList) }
    }
```

Add, under `// MARK: Ad blocking`:

```swift
    var currentSiteUnblocked: Bool { SiteExceptions.contains(unblockedHosts, host: currentTab?.url?.host) }

    func toggleBlockingForCurrentSite() {
        guard let raw = currentTab?.url?.host else { return flash("No site open") }
        let host = SiteExceptions.normalise(raw)
        let turningOff = !currentSiteUnblocked
        if turningOff { unblockedHosts.append(host) } else { unblockedHosts.removeAll { SiteExceptions.contains([$0], host: raw) } }
        UserDefaults.standard.set(unblockedHosts, forKey: "unblockedHosts")
        compileExceptions { [weak self] in
            guard let self else { return }
            self.applyRules()
            self.installScriptsEverywhere()
            self.currentTab?.webView.reload()
        }
        flash(turningOff ? "Blocking off for \(host)" : "Blocking on for \(host)")
    }

    private func compileExceptions(then done: (() -> Void)? = nil) {
        guard let json = SiteExceptions.ruleListJSON(hosts: unblockedHosts) else {
            exceptionList = nil
            done?()
            return
        }
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "exceptions", encodedContentRuleList: json
        ) { [weak self] list, _ in
            MainActor.assumeIsolated {
                self?.exceptionList = list
                done?()
            }
        }
    }

    private func installScriptsEverywhere() {
        for tab in tabs { installScripts(on: tab.webView.configuration.userContentController) }
    }
```

In `compileAdRules()`'s `group.notify` block, replace `self.applyRules()` with:

```swift
                self.compileExceptions { self.applyRules() }
```

- [ ] **Step 2: Add the panel control**

In `CommandPanel.swift` `tools`, directly after the ads control:

```swift
            if model.blockAds {
                control(model.currentSiteUnblocked ? "shield.slash" : "checkmark.shield") {
                    model.toggleBlockingForCurrentSite()
                }
            }
```

`installScriptsEverywhere` is defined here; Task 4 makes it matter for cookie banners.

- [ ] **Step 3: Build**

Run: `xcodebuild build -project FullSurfer.xcodeproj -scheme FullSurfer -destination "$SIM" 2>&1 | grep -E "error:|BUILD" | tail -5`
Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 4: Commit**

```bash
git add Sources/BrowserModel.swift Sources/CommandPanel.swift
git commit -m "Let blocking be turned off for one site"
```

---

### Task 4: Decline cookie banners (DuckDuckGo autoconsent)

**Files:**
- Create: `Sources/Resources/autoconsent.standalone.js` (vendored, v19.5.0)
- Create: `Sources/Resources/LICENSE-autoconsent.txt`
- Modify: `Sources/BrowserModel.swift` (`installScripts`)

**Interfaces:**
- Consumes: `blockAds` and `unblockedHosts` (Task 3).
- Produces: `private static let autoconsentSource: String?`

- [ ] **Step 1: Vendor the bundle (a LITE download, about 1 MB)**

```bash
TMP=$(mktemp -d) && (cd "$TMP" && npm pack @duckduckgo/autoconsent@19.5.0 --silent && tar xzf *.tgz)
# Quieter console: the standalone bundle logs lifecycle and rule steps by default.
sed -e 's/lifecycle: true/lifecycle: false/' -e 's/rulesteps: true/rulesteps: false/' -e 's/waits: true/waits: false/' \
  "$TMP/package/dist/autoconsent.standalone.js" > Sources/Resources/autoconsent.standalone.js
cp "$TMP/package/LICENSE"* Sources/Resources/LICENSE-autoconsent.txt
grep -c "autoAction: \"optOut\"" Sources/Resources/autoconsent.standalone.js
```

Expected: the last command prints `1`. The standalone bundle starts itself with the default config `autoAction: "optOut"` and its rules built in, so it needs no native message bridge.

- [ ] **Step 2: Inject it with a per-site guard**

In `BrowserModel`, add next to `tapKeysScript`:

```swift
    private static let autoconsentSource: String? = Bundle.main
        .url(forResource: "autoconsent.standalone", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
```

Replace `installScripts(on:)` with:

```swift
    private func installScripts(on controller: WKUserContentController) {
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: "window.__tapKeys = \(tapKeys);",
                                              injectionTime: .atDocumentStart, forMainFrameOnly: false))
        controller.addUserScript(WKUserScript(source: Self.tapKeysScript,
                                              injectionTime: .atDocumentStart, forMainFrameOnly: false))
        // Cookie banners: answer "reject all" for the user, except on sites where blocking is off.
        if blockAds, let consent = Self.autoconsentSource,
           let skip = try? JSONSerialization.data(withJSONObject: unblockedHosts),
           let skipJSON = String(data: skip, encoding: .utf8) {
            let guarded = """
            (function () {
              var skip = \(skipJSON);
              var h = location.hostname.toLowerCase().replace(/^www\\./, '');
              if (skip.some(function (d) { return h === d || h.endsWith('.' + d); })) return;
              \(consent)
            })();
            """
            controller.addUserScript(WKUserScript(source: guarded, injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: false))
        }
    }
```

In `toggleAds()`, after `applyRules()`, add `installScriptsEverywhere()`.

- [ ] **Step 3: Build and try it on a site with a consent banner**

Run: `xcodebuild build -project FullSurfer.xcodeproj -scheme FullSurfer -destination "$SIM" 2>&1 | grep -E "error:|BUILD" | tail -3`
Expected: `** BUILD SUCCEEDED **`.

Launch in the simulator on a cookie-banner site:

```bash
xcrun simctl boot "iPhone 17 Pro" 2>/dev/null; APP=$(find ~/Library/Developer/Xcode/DerivedData -path "*Debug-iphonesimulator/FullSurfer.app" -maxdepth 5 | head -1)
BID=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$APP/Info.plist")
xcrun simctl install booted "$APP" && xcrun simctl launch booted "$BID" -seenGestureHint YES -demoURLs "https://www.theguardian.com/international"
sleep 12 && xcrun simctl io booted screenshot /tmp/fs-consent.png
```

Then Read `/tmp/fs-consent.png`. Expected: the Guardian front page with no consent dialog covering it. If a dialog is still showing, note which one (CMP name) in the task report. Don't loop on it, because some CMPs need eval rules the standalone bundle can't run.

- [ ] **Step 4: Commit**

```bash
git add Sources/Resources/autoconsent.standalone.js Sources/Resources/LICENSE-autoconsent.txt Sources/BrowserModel.swift
git commit -m "Decline cookie banners with DuckDuckGo autoconsent, skipped on sites with blocking off"
```

---

### Task 5: Private tabs

**Files:**
- Modify: `Sources/BrowserModel.swift` (`Tab.isPrivate`, data store, `makeWebView`, `register`, `newTab`, `closeTab`, `snapshot`, `save`, `activate`, `createWebViewWith`)
- Modify: `Sources/CommandPanel.swift` (plus context menu, address bar badge, tab strip tint)
- Modify: `Sources/TabOverview.swift` (`TabCard` border + badge)
- Modify: `Sources/FullSurferApp.swift` (`Theme.privatePurple`)

**Interfaces:**
- Consumes: `TabPersistence.saved`
- Produces:
  - `Tab.isPrivate: Bool`
  - `func newPrivateTab()`
  - `Theme.privatePurple: Color`
  - Task 7 calls `newPrivateTab()`.

- [ ] **Step 1: Model changes**

In `Tab`, add `let isPrivate: Bool`. Change its init to `init(webView: WKWebView, id: UUID = UUID(), isPrivate: Bool = false)` and set `self.isPrivate = isPrivate`.

In `BrowserModel`, add:

```swift
    // Shared by every private tab; dropped when the last one closes, so the next starts clean.
    private var privateStore: WKWebsiteDataStore?
```

Change `makeWebView(configuration:)` to `makeWebView(configuration: WKWebViewConfiguration? = nil, isPrivate: Bool = false)`. Inside the default config closure, before `return c`, add:

```swift
            if isPrivate {
                if privateStore == nil { privateStore = .nonPersistent() }
                c.websiteDataStore = privateStore!
            }
```

Change `register(_ wv: WKWebView, id: UUID = UUID())` to `register(_ wv: WKWebView, id: UUID = UUID(), isPrivate: Bool = false)`, and build the tab with `Tab(webView: wv, id: id, isPrivate: isPrivate)`.

Add, after `newTab()`:

```swift
    func newPrivateTab() {
        let tab = register(makeWebView(isPrivate: true), isPrivate: true)
        tab.deferredURL = Self.home
        activate(tabs.count - 1)
        flash("Private tab")
    }
```

In `closeTab(_:)`, after `tabs.remove(at: i)`, add:

```swift
        if tab.isPrivate, !tabs.contains(where: \.isPrivate) { privateStore = nil }
```

In `activate(_:)`, just before `refresh()`, add `if tab.isPrivate, current != previousIndex { flash("Private tab") }`. Do this by capturing `let previousIndex = current` at the top of the function, before `current` changes.

In `snapshot(_:then:)`, wrap the disk write. Change `let file = Self.snapshotFile(tab.id)` and the `DispatchQueue.global...` block so they run only `if !tab.isPrivate { ... }`.

Replace the body of `save()` with:

```swift
    func save() {
        let entries = tabs.map { tab -> TabPersistence.Entry in
            var url = ""
            if let u = tab.url, let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http" {
                url = u.absoluteString
            }
            return .init(url: url, id: tab.id.uuidString, isPrivate: tab.isPrivate)
        }
        let out = TabPersistence.saved(entries, current: current)
        UserDefaults.standard.set(out.urls, forKey: "tabs")
        UserDefaults.standard.set(out.ids, forKey: "tabIDs")
        UserDefaults.standard.set(out.current, forKey: "current")
    }
```

In `webView(_:createWebViewWith:for:windowFeatures:)`, popups inherit privacy. Find the opener with `let opener = tabs.first { $0.webView === webView }` and register with `register(wv, isPrivate: opener?.isPrivate ?? false)`. WebKit already gives the popup the opener's data store through `configuration`.

`openInTab` (copied links and the share sheet) keeps using `register(makeWebView())`, so those always open normal tabs.

- [ ] **Step 2: Theme colour**

In `FullSurferApp.swift` `enum Theme`, add:

```swift
    static let privatePurple = Color(red: 0.58, green: 0.42, blue: 0.95)
```

- [ ] **Step 3: Command panel cues**

In `controls`, give the `plus` control a context menu by wrapping it:

```swift
            control("plus") {
                model.newTab()
                editingNewTab = model.currentTab?.id
                address = ""
                addressFocused = true
            }
            .contextMenu {
                Button("New private tab", systemImage: "eye.slash") { model.newPrivateTab(); model.closePanel() }
            }
```

In `addressBar`, replace `Image(systemName: "globe").foregroundStyle(.white.opacity(0.5))` with:

```swift
            if model.currentTab?.isPrivate == true {
                Label("Private", systemImage: "eye.slash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.privatePurple)
                    .labelStyle(.titleAndIcon)
            } else {
                Image(systemName: "globe").foregroundStyle(.white.opacity(0.5))
            }
```

In `tabStrip`, change the capsule background to `.background((tab.isPrivate ? Theme.privatePurple : .white).opacity(active ? 0.24 : 0.1), in: Capsule())`.

- [ ] **Step 4: Curved tab view cue**

In `TabCard.body`, change the stroke overlay to:

```swift
                .overlay(shape.stroke(active ? Theme.rust : tab.isPrivate ? Theme.privatePurple : .white.opacity(0.16),
                                      lineWidth: active || tab.isPrivate ? 2 : 1))
                .overlay(alignment: .topLeading) {
                    if tab.isPrivate {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 30, height: 30)
                            .background(Theme.privatePurple.opacity(0.85), in: Circle())
                            .foregroundStyle(.white)
                            .padding(8)
                    }
                }
```

- [ ] **Step 5: Build and run the unit tests**

Run: `xcodebuild test -project FullSurfer.xcodeproj -scheme FullSurfer -destination "$SIM" 2>&1 | grep -E "Executed|error:|BUILD" | tail -4`
Expected: all tests pass and the build succeeds.

- [ ] **Step 6: Commit**

```bash
git add Sources
git commit -m "Add private tabs: shared non-persistent storage, never saved, cleared when the last one closes"
```

---

### Task 6: Reader mode

**Files:**
- Create: `Sources/Resources/Readability.js` (vendored)
- Create: `Sources/Resources/LICENSE-readability.txt`
- Create: `Sources/Resources/reader.css`
- Create: `Sources/ReaderView.swift`
- Modify: `Sources/BrowserModel.swift` (`ReaderArticle`, `toggleReader`, clear on navigation)
- Modify: `Sources/FullSurferApp.swift` (overlay)

**Interfaces:**
- Consumes: `textSize(for:)`. Make it `func textSize(for host: String?) -> Double`, internal rather than private.
- Produces:
  - `struct ReaderArticle: Equatable { let title: String; let byline: String?; let html: String; let url: URL }`
  - `@Published var reader: ReaderArticle?`
  - `func toggleReader()`
  - `func closeReader()`
  - `func openFromReader(_ url: URL)`

- [ ] **Step 1: Vendor Readability (a LITE download)**

```bash
TMP=$(mktemp -d) && (cd "$TMP" && npm pack @mozilla/readability --silent && tar xzf *.tgz)
cp "$TMP/package/Readability.js" Sources/Resources/Readability.js
cp "$TMP/package/LICENSE.md" Sources/Resources/LICENSE-readability.txt
grep -c "function Readability" Sources/Resources/Readability.js
```

Expected: `1`.

- [ ] **Step 2: Reader stylesheet**

`Sources/Resources/reader.css`:

```css
:root { color-scheme: light dark; --bg: #f6f2ea; --ink: #1d2433; --muted: #5b6478; --link: #a8432d; }
@media (prefers-color-scheme: dark) { :root { --bg: #11151f; --ink: #e9e5dc; --muted: #9aa3b5; --link: #e0896f; } }
html { -webkit-text-size-adjust: var(--fs-text, 100%); }
body { margin: 0; background: var(--bg); color: var(--ink);
       font: 20px/1.65 ui-serif, "New York", Georgia, serif; }
main { max-width: 66ch; margin: 0 auto; padding: 56px 24px 96px; }
h1 { font: 700 1.6em/1.2 ui-serif, Georgia, serif; margin: 0 0 .4em; }
.byline { color: var(--muted); font: 15px/1.4 -apple-system, sans-serif; margin: 0 0 2em; }
img, video, figure { max-width: 100%; height: auto; border-radius: 8px; }
figure { margin: 1.5em 0; }
figcaption { color: var(--muted); font: 14px/1.4 -apple-system, sans-serif; }
a { color: var(--link); }
pre, code { font: 15px/1.5 ui-monospace, Menlo, monospace; white-space: pre-wrap; }
blockquote { margin: 1.2em 0; padding-left: 1em; border-left: 3px solid var(--muted); color: var(--muted); }
```

- [ ] **Step 3: Model**

Add above `BrowserModel`:

```swift
struct ReaderArticle: Equatable {
    let title: String
    let byline: String?
    let html: String
    let url: URL
}
```

In `BrowserModel`, add `@Published var reader: ReaderArticle?`, and add:

```swift
    // MARK: Reader

    private static let readabilitySource: String? = Bundle.main
        .url(forResource: "Readability", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    func toggleReader() {
        if reader != nil { return closeReader() }
        guard let tab = currentTab, let url = tab.url, let source = Self.readabilitySource else { return }
        let script = source + """
        ;(function () {
          var a = new Readability(document.cloneNode(true)).parse();
          if (!a || !a.textContent || a.textContent.length < 500) return null;
          return { title: a.title || document.title, byline: a.byline || a.siteName || '', html: a.content };
        })();
        """
        tab.webView.evaluateJavaScript(script) { [weak self] result, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let dict = result as? [String: Any], let html = dict["html"] as? String else {
                    return self.flash("No article on this page")
                }
                let byline = (dict["byline"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                self.reader = ReaderArticle(title: dict["title"] as? String ?? "", byline: byline, html: html, url: url)
            }
        }
    }

    func closeReader() { reader = nil }

    /// A link tapped in reader view opens in the tab behind it.
    func openFromReader(_ url: URL) {
        reader = nil
        go(url.absoluteString)
    }
```

In `webView(_:didCommit:)`, add at the top: `if webView === currentTab?.webView { reader = nil }`. In `activate(_:)`, add `reader = nil` next to `current = index`.

Make `textSize(for:)` internal by removing `private`.

- [ ] **Step 4: Reader view**

`Sources/ReaderView.swift`:

```swift
import SwiftUI
import WebKit

/// Just the words and pictures. JavaScript is off; links go back to the tab.
struct ReaderView: UIViewRepresentable {
    @EnvironmentObject var model: BrowserModel
    let article: ReaderArticle

    private static let css: String = Bundle.main.url(forResource: "reader", withExtension: "css")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = context.coordinator
        wv.isOpaque = false
        wv.backgroundColor = .black
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        let edge = UIScreenEdgePanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.edge(_:)))
        edge.edges = .left
        wv.addGestureRecognizer(edge)
        load(into: wv)
        return wv
    }

    func updateUIView(_ wv: WKWebView, context: Context) {
        if context.coordinator.loaded != article { load(into: wv); context.coordinator.loaded = article }
    }

    private func load(into wv: WKWebView) {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        }
        let size = Int((model.textSize(for: article.url.host) * 100).rounded())
        let byline = article.byline.map { "<p class=\"byline\">\(esc($0))</p>" } ?? ""
        let html = """
        <!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>:root{--fs-text:\(size)%}\(Self.css)</style>
        <main><h1>\(esc(article.title))</h1>\(byline)\(article.html)</main>
        """
        wv.loadHTMLString(html, baseURL: article.url)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let model: BrowserModel
        var loaded: ReaderArticle?
        init(model: BrowserModel) { self.model = model }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                decisionHandler(.cancel)
                Task { @MainActor in self.model.openFromReader(url) }
                return
            }
            decisionHandler(.allow)
        }

        @objc func edge(_ g: UIScreenEdgePanGestureRecognizer) {
            if g.state == .ended, g.translation(in: g.view).x > 50 {
                Task { @MainActor in self.model.closeReader() }
            }
        }
    }
}
```

- [ ] **Step 5: Show it**

In `BrowserScreen.body` (`FullSurferApp.swift`), directly after the `WebContainer(...)` block, add:

```swift
            if let article = model.reader {
                ReaderView(article: article)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .allowsHitTesting(!model.panelOpen)
            }
```

Add `.animation(.easeOut(duration: 0.2), value: model.reader)` next to the other `.animation` modifiers.

The two-finger tap is on `WebContainer`'s view, which the reader covers. The fallback dot and the double-tap bubble (Task 7) still work because they sit above it in the ZStack. The bubble is how you leave the reader.

- [ ] **Step 6: Build, and try it on a Wikipedia article in the simulator**

Add a DEBUG launch argument to `ScreenshotDemo.swift`'s `switch`: `case "reader": toggleReader()`.

Run the build, then:

```bash
xcrun simctl install booted "$APP" && xcrun simctl launch --terminate-running-process booted "$BID" -seenGestureHint YES -demoURLs "https://en.wikipedia.org/wiki/Surfing" -demo reader
sleep 14 && xcrun simctl io booted screenshot /tmp/fs-reader.png
```

Read `/tmp/fs-reader.png`. Expected: the article title in large serif type on a dark background, with no Wikipedia chrome.

- [ ] **Step 7: Commit**

```bash
git add Sources
git commit -m "Add reader mode with Readability: just the words and pictures"
```

---

### Task 7: Double-tap action bubble

**Files:**
- Create: `Sources/ActionBubble.swift`
- Modify: `Sources/WebContainer.swift` (double tap opens the bubble; zoom moves to `zoom(at:)`; a scroll hides the bubble)
- Modify: `Sources/BrowserModel.swift` (`bubble` state, `zoomRequest`)
- Modify: `Sources/FullSurferApp.swift` (overlay)
- Modify: `Sources/GestureHint.swift`, `Sources/CommandPanel.swift` (caption), `Sources/ScreenshotDemo.swift` (`-demo bubble`)

**Interfaces:**
- Consumes: `BubbleLayout.centre`/`size`, `toggleReader()`, `newPrivateTab()`, `toggleBlockingForCurrentSite()`, `currentSiteUnblocked`, `reader`.
- Produces:
  - `@Published var bubble: CGPoint?` (the tap point in window coordinates)
  - `func showBubble(at: CGPoint)`
  - `func hideBubble()`
  - `@Published var zoomRequest: CGPoint?`, which `WebContainerController` observes

- [ ] **Step 1: Model state**

In `BrowserModel`, add:

```swift
    @Published var bubble: CGPoint?
    /// Set by the bubble's Zoom button; WebContainer performs the zoom at this point and clears it.
    @Published var zoomRequest: CGPoint?
    private var bubbleWork: DispatchWorkItem?

    func showBubble(at point: CGPoint) {
        bubble = point
        scheduleBubbleHide()
    }

    func hideBubble() {
        bubbleWork?.cancel()
        if bubble != nil { bubble = nil }
    }

    private func scheduleBubbleHide() {
        bubbleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.bubble = nil }
        bubbleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    var pageIsZoomed: Bool {
        guard let s = currentTab?.webView.scrollView else { return false }
        return s.zoomScale > s.minimumZoomScale * 1.05
    }
```

Also call `hideBubble()` at the top of `openPanel()`, `openOverview()` and `activate(_:)`.

- [ ] **Step 2: The bubble view**

`Sources/ActionBubble.swift`:

```swift
import SwiftUI

/// Quick actions, shown only after a one-finger double tap. Nothing else ever sits on the page.
struct ActionBubble: View {
    @EnvironmentObject var model: BrowserModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tap: CGPoint
    let bounds: CGRect

    var body: some View {
        let centre = BubbleLayout.centre(tap: tap, in: bounds)
        ZStack {
            // A tap anywhere else dismisses.
            Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { model.hideBubble() }

            HStack(spacing: 4) {
                action(model.reader == nil ? "text.page" : "text.page.slash",
                       model.reader == nil ? "Reader" : "Close") { model.toggleReader() }
                action("eye.slash", model.currentTab?.isPrivate == true ? "New private" : "Private") { model.newPrivateTab() }
                if model.blockAds {
                    action(model.currentSiteUnblocked ? "shield.slash" : "shield.lefthalf.filled",
                           model.currentSiteUnblocked ? "Block here" : "Allow here") { model.toggleBlockingForCurrentSite() }
                }
                action(model.pageIsZoomed ? "minus.magnifyingglass" : "plus.magnifyingglass",
                       model.pageIsZoomed ? "Zoom out" : "Zoom") { model.zoomRequest = tap }
            }
            .padding(.horizontal, 8)
            .frame(height: BubbleLayout.size.height)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
            .position(centre)
            .transition(reduceMotion ? .opacity
                        : .scale(scale: 0.6, anchor: UnitPoint(x: tap.x / max(bounds.width, 1),
                                                                 y: tap.y / max(bounds.height, 1))).combined(with: .opacity))
        }
    }

    private func action(_ symbol: String, _ title: String, run: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            model.hideBubble()
            run()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 19, weight: .medium))
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            .frame(width: 68, height: 62)
            .contentShape(Rectangle())
        }
        .foregroundStyle(.white)
        .accessibilityLabel(title)
    }
}
```

- [ ] **Step 3: Rewire the double tap**

In `WebContainer.swift`, rename `doubleTapped(_:)` to show the bubble, and move the zoom code into `zoom(at:)`:

```swift
    // Double tap shows the quick-action bubble. Zoom is one of its buttons.
    @objc private func doubleTapped(_ g: UITapGestureRecognizer) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        model.showBubble(at: g.location(in: view))
    }

    /// The old double-tap zoom: zoom in on the point, or back out if already zoomed.
    func zoom(at point: CGPoint) {
        guard let scroll = model.currentTab?.webView.scrollView else { return }
        let fit = scroll.minimumZoomScale
        if scroll.zoomScale > fit * 1.05 {
            scroll.setZoomScale(fit, animated: true)
            return
        }
        let target = min(scroll.maximumZoomScale, fit * 2.2)
        guard target > fit * 1.05 else { return }
        let touch = view.convert(point, to: scroll)
        let centre = CGPoint(x: touch.x / scroll.zoomScale, y: touch.y / scroll.zoomScale)
        let size = CGSize(width: scroll.bounds.width / target, height: scroll.bounds.height / target)
        scroll.zoom(to: CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2,
                               width: size.width, height: size.height), animated: true)
    }
```

Observe `zoomRequest`. In `WebContainerController`, add `private var cancellables = Set<AnyCancellable>()` and `import Combine`. At the end of `viewDidLoad`, add:

```swift
        model.$zoomRequest.compactMap { $0 }.receive(on: RunLoop.main).sink { [weak self] point in
            self?.zoom(at: point)
            self?.model.zoomRequest = nil
        }.store(in: &cancellables)
```

Hide the bubble on scroll. In `show(_:)`, after adding the web view, add:

```swift
        webView.scrollView.panGestureRecognizer.addTarget(self, action: #selector(pageScrolled))
```

Then add:

```swift
    @objc private func pageScrolled() { model.hideBubble() }
```

The double tap in reader mode: `ReaderView` covers `WebContainer`, so add a one-finger double tap to the reader web view as well. In `ReaderView.makeUIView`, add:

```swift
        let dbl = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        dbl.numberOfTapsRequired = 2
        wv.addGestureRecognizer(dbl)
```

And in its `Coordinator`:

```swift
        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            let p = g.location(in: g.view?.window)
            Task { @MainActor in self.model.showBubble(at: p) }
        }
```

- [ ] **Step 4: Overlay in `BrowserScreen`**

In `FullSurferApp.swift`, add a `GeometryReader` overlay after the toast block, inside the ZStack:

```swift
            if let tap = model.bubble, !model.panelOpen, !model.overviewOpen {
                GeometryReader { geo in
                    ActionBubble(tap: tap, bounds: CGRect(origin: .zero, size: geo.size))
                }
                .ignoresSafeArea()
            }
```

Add `.animation(.spring(response: 0.22, dampingFraction: 0.82), value: model.bubble)`. `CGPoint` is not `Equatable`-conformant by default in a way `animation(value:)` accepts on all SDKs. If the compiler complains, add `extension CGPoint: @retroactive Hashable {}`, or animate on `model.bubble != nil` instead.

- [ ] **Step 5: Teach it**

`GestureHint.swift` `rows`: insert after the two-finger-tap row:

```swift
        ("hand.tap", "Double tap", "Quick actions: reader, private tab, blocking, zoom"),
```

`CommandPanel.swift` caption text: change to `"2-finger tap: this panel  ·  double tap: quick actions  ·  2-finger swipe ←/→: tabs  ·  ↓: reload  ·  pinch in: all tabs  ·  edge swipe: back/forward"`.

In `BrowserModel`, add a debug-only helper that shows the bubble without the 4-second hide:

```swift
    #if DEBUG
    func pinBubble(at point: CGPoint) { bubbleWork?.cancel(); bubble = point }
    #endif
```

In `ScreenshotDemo.swift` `switch`, add:

```swift
        case "bubble": pinBubble(at: CGPoint(x: UIScreen.main.bounds.midX, y: UIScreen.main.bounds.midY))
```

- [ ] **Step 6: Build, run the tests, and take a simulator screenshot of the bubble**

Run: `xcodebuild test -project FullSurfer.xcodeproj -scheme FullSurfer -destination "$SIM" 2>&1 | grep -E "Executed|error:" | tail -3`
Expected: all pass.

```bash
xcrun simctl install booted "$APP" && xcrun simctl launch --terminate-running-process booted "$BID" -seenGestureHint YES -demoURLs "https://en.wikipedia.org/wiki/Surfing" -demo bubble
sleep 12 && xcrun simctl io booted screenshot /tmp/fs-bubble.png
```

Read `/tmp/fs-bubble.png`. Expected: a frosted capsule with four labelled buttons, fully on screen, and nothing else over the page.

- [ ] **Step 7: Commit**

```bash
git add Sources
git commit -m "Double tap shows a quick-action bubble: reader, private tab, blocking for this site, zoom"
```

---

### Task 8: Credits, docs, privacy page, version 1.1

**Files:**
- Create: `Sources/CreditsSheet.swift`
- Modify: `Sources/CommandPanel.swift` (credits entry)
- Modify: `README.md`, `store/LISTING.md`, `site/public/support.html`, `site/public/privacy.html`
- Modify: `project.yml` (versions)

**Interfaces:**
- Consumes: none.
- Produces: `struct CreditsSheet: View`

- [ ] **Step 1: Credits sheet**

`Sources/CreditsSheet.swift`:

```swift
import SwiftUI

struct CreditsSheet: View {
    private let credits: [(String, String, String)] = [
        ("EasyList and EasyPrivacy", "Ad and tracker lists. CC BY-SA 3.0.", "https://easylist.to"),
        ("DuckDuckGo autoconsent", "Declines cookie banners. MPL 2.0.", "https://github.com/duckduckgo/autoconsent"),
        ("Mozilla Readability", "Reader mode. Apache 2.0.", "https://github.com/mozilla/readability"),
    ]

    var body: some View {
        NavigationStack {
            List(credits, id: \.0) { name, what, link in
                Link(destination: URL(string: link)!) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.headline)
                        Text(what).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Open-source credits")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }
}
```

In `CommandPanel`, add `@State private var showCredits = false`. Below the caption `Text(...)`, add:

```swift
            Button("Open-source credits") { showCredits = true }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.5))
                .sheet(isPresented: $showCredits) { CreditsSheet() }
```

- [ ] **Step 2: Docs**

`README.md`:
- In the gestures table, change the double-tap row to `| Double tap | Quick actions: reader, private tab, blocking for this site, zoom |`.
- In Features, replace the ad-blocking bullet with:

```markdown
- **Ad, tracker and cookie-banner blocking.** EasyList and EasyPrivacy rules, bundled with the app and run by WebKit on the device. Cookie banners are declined for you (DuckDuckGo autoconsent). Nothing is downloaded at runtime. Regenerate the lists with `swiftc -O Tools/blocklists/main.swift Sources/Core/BlocklistConverter.swift -o /tmp/fs-blocklists && /tmp/fs-blocklists`.
- **Blocking off for one site.** Double tap, then Allow here, if a site breaks.
- **Private tabs.** Double tap, then Private, or long-press + in the menu. Cookies and storage are cleared when the last private tab closes. Private tabs are never saved.
- **Reader mode.** Double tap, then Reader. Just the words and pictures.
```

- Add a `## Credits` section listing the three projects with licences and links.

`store/LISTING.md`: add the same four features to the description. Add a "What's New in 1.1" entry:

> Double tap for quick actions: reader mode, private tabs, and blocking on or off for one site. Much stronger ad and tracker blocking, and cookie banners are declined for you.

`site/public/support.html`: add a "Quick actions" paragraph (double tap) and "If a site breaks" (double tap, Allow here), plus the credits list.

`site/public/privacy.html`: replace the sentence "FullSurfer blocks requests to a short list of well-known ad and tracking networks by default; you can turn that off in the menu." with:

> FullSurfer blocks ads and trackers and declines cookie banners by default, using lists built into the app. This all runs on your phone; FullSurfer does not download rule updates or send the sites you visit anywhere. You can turn blocking off for one site or everywhere. Private tabs keep their cookies and website data in memory only and clear them when the last private tab closes; they do not hide you from websites or your network.

Also add "the sites where you turned blocking off" to the list of things kept on the device.

- [ ] **Step 3: Version bump**

In `project.yml`, set `MARKETING_VERSION: "1.1"` and `CURRENT_PROJECT_VERSION: "5"` for FullSurfer, ShareExtension and FullSurferWatch. Then run `xcodegen generate`.

- [ ] **Step 4: Full test and build**

Run: `xcodebuild test -project FullSurfer.xcodeproj -scheme FullSurfer -destination "$SIM" 2>&1 | grep -E "Executed|error:|TEST" | tail -3`
Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add -A Sources README.md store/LISTING.md site/public project.yml
git commit -m "FullSurfer 1.1: credits, docs, privacy page and store listing for blocking, private tabs and reader"
```

---

### Task 9: Screenshots for the website, install on the Duo, push

**Files:**
- Create: `store/screenshots/v1.1/*.png` (bubble, reader, private tab view, blocking before/after)

- [ ] **Step 1: Capture the screenshots on the iPhone 17 Pro Max simulator (6.9") and in Duo-landscape demo mode**

For each of these, launch with the matching args and `-seenGestureHint YES`, wait 14s, then `xcrun simctl io booted screenshot store/screenshots/v1.1/<name>.png`:
- `bubble`: `-demoURLs "https://en.wikipedia.org/wiki/Surfing" -demo bubble`
- `reader`: `-demoURLs "https://en.wikipedia.org/wiki/Surfing" -demo reader`
- `private-tabs`: add the debug arg `-demoPrivate YES`, which makes `runScreenshotDemo` call `newPrivateTab()` after loading the URLs. Then `-demoURLs "https://en.wikipedia.org/wiki/Surfing https://www.bbc.com" -demoPrivate YES -demo tabs`.
- `blocking-on`: `-demoURLs "https://www.theguardian.com/international"`
- `blocking-off`: run the same with the debug arg `-blockAds NO`. UserDefaults reads launch args, so `blockAds` starts false.

Repeat `bubble` and `reader` with `-demoLandscape YES`, and rotate the captures back with `sips -r -90`, matching how `iphone-duo-landscape` was made.

Read every screenshot to check it before keeping it.

- [ ] **Step 2: Install on the Duo (per memory: no need to ask)**

Use the same personal-build path as before:

```bash
xcodebuild -project FullSurfer.xcodeproj -scheme FullSurfer -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath build-personal -allowProvisioningUpdates build 2>&1 | tail -3
DEV=$(xcrun devicectl list devices 2>/dev/null | awk '/available|connected/ && /iPhone/ {print $3; exit}')
xcrun devicectl device install app --device "$DEV" build-personal/Build/Products/Debug-iphoneos/FullSurfer.app
```

Expected: the install succeeds. If the phone isn't connected, say so in the report and continue.

- [ ] **Step 3: Scan for private IDs, commit the screenshots, push**

```bash
git add store/screenshots/v1.1 Sources/ScreenshotDemo.swift
git diff --cached | grep -E "$(grep -E 'DEVELOPMENT_TEAM|APP_BUNDLE_ID' Local.xcconfig | sed 's/.*= *//' | paste -sd'|' -)" && echo "PRIVATE ID FOUND - stop" || git commit -m "1.1 screenshots: quick actions, reader, private tabs, blocking before and after"
git push origin main
```

- [ ] **Step 4: Deploy the updated support and privacy pages (fullsurfer.quantana.app)**

Run: `cd site && npx wrangler deploy`. Then `curl -s https://fullsurfer.quantana.app/privacy | grep -c "lists built into the app"`.
Expected: `1`.
