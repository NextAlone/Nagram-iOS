import Foundation
@testable import NagramSettings
import XCTest

final class PeerRemarkTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let suite = "NagramPeerRemarkTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        self.addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testPersistenceNormalizationAndAccountIsolation() {
        let defaults = self.defaults()
        let store = NagramPeerRemarkStore(defaults: defaults)
        XCTAssertTrue(store.set("  阅读\n小组 ", account: 1, peer: 10))
        XCTAssertTrue(store.set("工作群", account: 2, peer: 10))
        XCTAssertFalse(store.set("阅读 小组", account: 1, peer: 10))
        let reopened = NagramPeerRemarkStore(defaults: defaults)
        XCTAssertEqual(reopened.remarks(account: 1), [10: "阅读 小组"])
        XCTAssertEqual(reopened.remark(account: 2, peer: 10), "工作群")
        XCTAssertTrue(reopened.set("  ", account: 1, peer: 10))
        XCTAssertNil(reopened.remark(account: 1, peer: 10))
        XCTAssertEqual(reopened.remarks(account: 2), [10: "工作群"])
    }

    func testOfflineEditsMergeWithoutResurrectingRemovedNames() {
        let a = NagramPeerRemarkStore(defaults: self.defaults())
        let b = NagramPeerRemarkStore(defaults: self.defaults())
        var cloud: Any?
        func sync(_ device: NagramPeerRemarkStore) {
            _ = device.reconcile(account: 1, read: { cloud }, write: { cloud = $0 })
        }

        XCTAssertTrue(a.set("开源", account: 1, peer: 10))
        sync(a)
        sync(b)
        XCTAssertEqual(b.remark(account: 1, peer: 10), "开源")
        XCTAssertTrue(b.set("开发", account: 1, peer: 10))
        sync(b)
        sync(a)
        XCTAssertEqual(a.remark(account: 1, peer: 10), "开发")

        // B still has the old name when it adds an unrelated remark offline.
        XCTAssertTrue(a.set(nil, account: 1, peer: 10))
        XCTAssertTrue(b.set("周末", account: 1, peer: 20))
        sync(a)
        sync(b)
        sync(a)
        for device in [a, b] {
            XCTAssertEqual(device.remarks(account: 1), [20: "周末"])
            XCTAssertNil(device.remark(account: 1, peer: 10))
            XCTAssertTrue(device.remarks(account: 2).isEmpty)
        }

        XCTAssertTrue(a.set("新备注", account: 1, peer: 10))
        sync(a)
        sync(b)
        XCTAssertEqual(b.remark(account: 1, peer: 10), "新备注")
        XCTAssertFalse(b.reconcile(account: 1, read: { cloud }, write: { _ in XCTFail("Unchanged data written") }))
    }
}
