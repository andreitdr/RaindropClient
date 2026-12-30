#if os(iOS)
import CryptoKit
import UserNotifications
import XCTest

final class PushTests: XCTestCase {
    /// As a server does it, for the one phone that has the key.
    private func seal(_ push: String, with key: SymmetricKey) throws -> String {
        try XCTUnwrap(AES.GCM.seal(Data(push.utf8), using: key).combined).base64EncodedString()
    }

    func testAPushIsOpenedWithItsServersKeyAndNoOther() throws {
        let (home, club) = (SymmetricKey(size: .bits256), SymmetricKey(size: .bits256))
        defer { ["home", "club"].forEach(PushKeys.forget) }
        for (server, key) in [("home", home), ("club", club)] {
            let status = PushKeys.keep(key.withUnsafeBytes { Data($0) }, of: server, name: "The \(server)")
            XCTAssertEqual(status, errSecSuccess)
        }
        let said = #"{"tag":"club","message":{"channelId":"c","messageId":"m","authorName":"bob","direct":true}}"#
        let (push, name) = try XCTUnwrap(PushKeys.open(seal(said, with: club)))
        XCTAssertEqual([name, push.tag, push.message?.authorName], ["The club", "club", "bob"])
        XCTAssertEqual(push.message?.direct, true)
        XCTAssertNil(push.clear)

        let read = try XCTUnwrap(PushKeys.open(seal(#"{"tag":"home","clear":{"channelId":"c"}}"#, with: home)))
        XCTAssertEqual(read.push.clear?.channelId, "c")

        PushKeys.forget("club")
        XCTAssertNil(try PushKeys.open(seal(said, with: club)))
        XCTAssertNil(PushKeys.open("not sealed"))
    }

    func testTheExtensionSaysWhoWroteAndWhere() throws {
        let key = SymmetricKey(size: .bits256)
        defer { PushKeys.forget("home") }
        XCTAssertEqual(PushKeys.keep(key.withUnsafeBytes { Data($0) }, of: "home", name: "Home"), errSecSuccess)
        func shown(_ sealed: String) throws -> UNNotificationContent {
            let content = UNMutableNotificationContent()
            content.body = "New message"
            content.userInfo = ["rd": sealed]
            var shown: UNNotificationContent?
            let request = UNNotificationRequest(identifier: "push", content: content, trigger: nil)
            NotificationService().didReceive(request) { shown = $0 }
            return try XCTUnwrap(shown)
        }
        let said = #""channelId":"c","channelName":"general","messageId":"m","authorName":"bob""#
        let general = try shown(seal(#"{"tag":"home","message":{\#(said)}}"#, with: key))
        XCTAssertEqual([general.title, general.body, general.threadIdentifier], ["bob", "#general · Home", "home/c"])
        XCTAssertEqual(general.place?.message, "m")
        let direct = try shown(seal(#"{"tag":"home","message":{\#(said),"direct":true}}"#, with: key))
        XCTAssertEqual(direct.body, "Direct message · Home")
        XCTAssertEqual(try shown("bm90aGluZw==").body, "New message", "one that nothing opens")
    }

    /// Leaves a key behind, and what it seals in the file that `RAINDROP_PUSH` names, to push to a simulator by hand:
    /// `xcrun simctl push booted com.raindrop.raindropClient <file>`.
    func testAPushToTryByHand() throws {
        guard let file = ProcessInfo.processInfo.environment["RAINDROP_PUSH"] else { throw XCTSkip("RAINDROP_PUSH names no file") }
        let key = SymmetricKey(size: .bits256)
        XCTAssertEqual(PushKeys.keep(key.withUnsafeBytes { Data($0) }, of: "try", name: "Tried by hand"), errSecSuccess)
        let said = #"{"tag":"try","message":{"channelId":"c","channelName":"general","messageId":"m","authorName":"bob"}}"#
        let alert: [String: Any] = ["alert": ["body": "New message"], "mutable-content": 1, "sound": "default"]
        let push: [String: Any] = try ["aps": alert, "rd": seal(said, with: key)]
        try JSONSerialization.data(withJSONObject: push).write(to: URL(filePath: file))
    }
}
#endif
