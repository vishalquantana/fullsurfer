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

    // Blocking is decided per page: a page gets the block lists only when its host is not excepted.
    func testEmptyListExceptsNothing() {
        XCTAssertFalse(SiteExceptions.contains([], host: "example.com"))
    }

    func testPrivateOverlayAddsAndRemoves() {
        let saved = ["a.com", "b.org"]
        XCTAssertEqual(SiteExceptions.overlaid(saved, with: [:]), saved)
        XCTAssertEqual(SiteExceptions.overlaid(saved, with: ["c.net": true]), ["a.com", "b.org", "c.net"])
        XCTAssertEqual(SiteExceptions.overlaid(saved, with: ["a.com": false]), ["b.org"])
        XCTAssertEqual(SiteExceptions.overlaid(saved, with: ["a.com": true]), saved)
        XCTAssertEqual(SiteExceptions.overlaid([], with: ["x.com": false]), [])
    }
}
