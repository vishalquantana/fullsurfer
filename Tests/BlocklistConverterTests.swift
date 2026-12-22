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

    func testCacheVersionUsesWholeLine() {
        XCTAssertEqual(BlocklistConverter.cacheVersion("2026-12-22 99525\n"), "2026-12-22-99525")
        XCTAssertNotEqual(BlocklistConverter.cacheVersion("2026-12-22 99525"),
                          BlocklistConverter.cacheVersion("2026-12-22 99600"))
        XCTAssertEqual(BlocklistConverter.cacheVersion(nil), "0")
        XCTAssertEqual(BlocklistConverter.cacheVersion(""), "0")
    }
}
