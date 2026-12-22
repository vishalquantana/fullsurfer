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
