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
