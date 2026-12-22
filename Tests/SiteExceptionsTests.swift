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
