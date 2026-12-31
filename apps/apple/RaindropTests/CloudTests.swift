#if os(iOS)
@testable import Raindrop
import XCTest

/// The copy of the identity in the real keychain. Whether iCloud carries it takes a person's own account.
@MainActor
final class CloudTests: XCTestCase {
    func testOneCopyIsKeptUntilItIsDeleted() async throws {
        let system = ApplePlatform()
        try await system.deleteCloud()
        let nothing = try await system.readCloud()
        XCTAssertNil(nothing)
        for copy in ["one", "another"] {
            try await system.writeCloud(bytes: Data(copy.utf8))
            let kept = try await system.readCloud()
            XCTAssertEqual(kept, Data(copy.utf8))
        }
        // Not among what stays on the device.
        XCTAssertNil(try system.readSecret(key: "raindrop.identity_backup"))
        try await system.deleteCloud()
        try await system.deleteCloud()
        let deleted = try await system.readCloud()
        XCTAssertNil(deleted)
    }
}
#endif
