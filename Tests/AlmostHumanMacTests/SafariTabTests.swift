import XCTest
import AlmostHumanCore
@testable import AlmostHumanMac

final class SafariTabTests: XCTestCase {
    func testTheAddressAndTextAreReadBack() {
        let p = SafariTab.parse("https://example.com/gold\n  Gold  \n\n24K at ₹12,626/gram\n")
        XCTAssertEqual(p, SafariTab.Page(url: "https://example.com/gold", text: "Gold\n24K at ₹12,626/gram"))
    }

    func testAnEmptyPageIsNothing() {
        XCTAssertNil(SafariTab.parse("https://example.com/\n \n"))
        XCTAssertNil(SafariTab.parse(""))
    }

    func testALongPageIsCut() {
        XCTAssertEqual(SafariTab.parse("u\n" + String(repeating: "a", count: 9000))?.text.count, 6000)
    }

    func testTheAddressIsPassedAsAnArgumentNeverAsCode() async throws {
        let seen = Box()
        _ = try await SafariTab.read("https://example.com/\"; do shell script \"x", known: "", run: { source, args in
            seen.set(source, args); return "u\ntext"
        })
        XCTAssertFalse(seen.source.contains("example.com"))
        XCTAssertEqual(seen.args.first, "https://example.com/\"; do shell script \"x")
    }

    final class Box: @unchecked Sendable {
        var source = "", args: [String] = []
        func set(_ s: String, _ a: [String]) { source = s; args = a }
    }
}
