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

    func testOrdinaryDeletesKeepOneClockAndPreserveIndependentOfflineAdditions() {
        let a = NagramPeerRemarkStore(defaults: self.defaults(), author: "a")
        let b = NagramPeerRemarkStore(defaults: self.defaults(), author: "b")
        var cloud: Any?
        func sync(_ device: NagramPeerRemarkStore) {
            _ = device.reconcile(account: 3, read: { cloud }, write: { cloud = $0 })
        }
        for id: Int64 in 1 ... 32 { XCTAssertTrue(a.set("旧", account: 3, peer: id)) }
        sync(a)
        sync(b)
        XCTAssertTrue(b.set("从未发布的备注", account: 3, peer: 100))
        for id: Int64 in 1 ... 32 { XCTAssertTrue(a.set(nil, account: 3, peer: id)) }
        sync(a)
        let replicas = (cloud as? [String: Any])?["replicas"] as? [String: [String: Any]]
        XCTAssertEqual(replicas?.count, 1)
        XCTAssertEqual((replicas?["a"]?["entries"] as? [String: Any])?.count, 0)
        sync(b)
        sync(a)
        XCTAssertEqual(a.remarks(account: 3), [100: "从未发布的备注"])
        XCTAssertEqual(a.remarks(account: 3), b.remarks(account: 3))
    }

    func testLateOldIdSnapshotAndDestinationDeletionSurviveRestart() {
        let defaults = self.defaults()
        let a = NagramPeerRemarkStore(defaults: defaults)
        var cloud: Any?
        let old = NagramPeerRemarkStore(defaults: self.defaults())
        XCTAssertTrue(old.set("旧群", account: 5, peer: 10))
        _ = old.reconcile(account: 5, read: { cloud }, write: { cloud = $0 })
        XCTAssertFalse(a.migrate(account: 5, from: 10, to: 20))
        let b = NagramPeerRemarkStore(defaults: defaults)
        _ = b.reconcile(account: 5, read: { cloud }, write: { cloud = $0 })
        XCTAssertEqual(b.remarks(account: 5), [20: "旧群"])
        XCTAssertTrue(b.set(nil, account: 5, peer: 20))
        _ = b.reconcile(account: 5, read: { cloud }, write: { cloud = $0 })
        let c = NagramPeerRemarkStore(defaults: self.defaults())
        _ = c.reconcile(account: 5, read: { cloud }, write: { cloud = $0 })
        XCTAssertEqual(c.remarks(account: 5), [:])
        XCTAssertEqual(c.remarks(account: 1), [:])
    }

    func testConfirmedRedirectsAreWrittenTogether() {
        let defaults = self.defaults()
        let store = NagramPeerRemarkStore(defaults: defaults, redirectWriteDelay: 0.2)
        var writes = 0
        let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: nil) { _ in writes += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        for id: Int64 in 1 ... 50 { XCTAssertFalse(store.migrate(account: 7, from: id, to: id + 1000)) }
        XCTAssertEqual(writes, 0)
        let written = self.expectation(description: "redirects written")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { written.fulfill() }
        self.wait(for: [written], timeout: 5.0)
        XCTAssertEqual(writes, 1)
        let reopened = NagramPeerRemarkStore(defaults: defaults)
        XCTAssertTrue(reopened.set("旧群", account: 7, peer: 1))
        XCTAssertEqual(reopened.remarks(account: 7), [1001: "旧群"])
    }

    func testNewGroupValueOrDeletionWinsOverLaterOldId() {
        for removed in [false, true] {
            let device = NagramPeerRemarkStore(defaults: self.defaults())
            XCTAssertTrue(device.set("自选新名", account: 5, peer: 20))
            if removed { XCTAssertTrue(device.set(nil, account: 5, peer: 20, checkChannelMigration: true)) }
            XCTAssertTrue(device.set("后到的旧群名", account: 5, peer: 10))
            XCTAssertTrue(device.migrate(account: 5, from: 10, to: 20))
            XCTAssertEqual(device.remarks(account: 5), removed ? [:] : [20: "自选新名"])
            XCTAssertFalse(device.migrate(account: 5, from: 10, to: 20))
        }
    }

    func testTwoOfflineMigrationsDoNotRecreateDeletedDestination() {
        let a = NagramPeerRemarkStore(defaults: self.defaults(), author: "a")
        let b = NagramPeerRemarkStore(defaults: self.defaults(), author: "b")
        var cloud: Any?
        func sync(_ device: NagramPeerRemarkStore) {
            _ = device.reconcile(account: 1, read: { cloud }, write: { cloud = $0 })
        }
        XCTAssertTrue(a.set("旧群", account: 1, peer: 10))
        sync(a)
        sync(b)
        XCTAssertTrue(a.migrate(account: 1, from: 10, to: 20))
        XCTAssertTrue(b.migrate(account: 1, from: 10, to: 20))
        XCTAssertTrue(a.set(nil, account: 1, peer: 20))
        sync(a)
        sync(b)
        sync(a)
        XCTAssertEqual(a.remarks(account: 1), [:])
        XCTAssertEqual(b.remarks(account: 1), [:])
    }

    func testTwoRedirectSourcesResolveIdenticallyInListAndHeader() {
        let device = NagramPeerRemarkStore(defaults: self.defaults())
        XCTAssertTrue(device.set("旧名称甲", account: 2, peer: 10))
        XCTAssertTrue(device.set("旧名称乙", account: 2, peer: 11))
        XCTAssertTrue(device.migrate(account: 2, from: 10, to: 20))
        XCTAssertTrue(device.migrate(account: 2, from: 11, to: 20))
        XCTAssertEqual(device.remark(account: 2, peer: 20), "旧名称乙")
        XCTAssertEqual(device.remarks(account: 2), [20: "旧名称乙"])
    }

    func testAnotherDeviceCompletesUnknownDestinationAfterDeletingDeviceDisappears() {
        let a = NagramPeerRemarkStore(defaults: self.defaults(), author: "a")
        var cloud: Any?
        XCTAssertTrue(a.set("旧群名", account: 1, peer: 10))
        XCTAssertTrue(a.set("曾经设在新群上的备注", account: 1, peer: 20))
        XCTAssertTrue(a.set(nil, account: 1, peer: 20, checkChannelMigration: true))
        _ = a.reconcile(account: 1, read: { cloud }, write: { cloud = $0 })
        let b = NagramPeerRemarkStore(defaults: self.defaults(), author: "b")
        _ = b.reconcile(account: 1, read: { cloud }, write: { cloud = $0 })
        XCTAssertEqual(b.pendingDeletions(account: 1), [20])
        XCTAssertNil(b.remark(account: 1, peer: 20))
        XCTAssertTrue(b.migrate(account: 1, from: 10, to: 20))
        XCTAssertEqual(b.pendingDeletions(account: 1), [])
        XCTAssertEqual(b.remarks(account: 1), [:])
        _ = b.reconcile(account: 1, read: { cloud }, write: { cloud = $0 })
        let c = NagramPeerRemarkStore(defaults: self.defaults())
        _ = c.reconcile(account: 1, read: { cloud }, write: { cloud = $0 })
        XCTAssertEqual(c.remarks(account: 1), [:])
        XCTAssertEqual(c.pendingDeletions(account: 1), [])
    }

    func testFullChannelDataRetiresTemporaryDeletionAndItsStaleCopy() {
        let a = NagramPeerRemarkStore(defaults: self.defaults(), author: "a")
        let b = NagramPeerRemarkStore(defaults: self.defaults(), author: "b")
        var cloud: Any?
        XCTAssertTrue(a.set("频道", account: 1, peer: 20))
        XCTAssertTrue(a.set(nil, account: 1, peer: 20, checkChannelMigration: true))
        _ = a.reconcile(account: 1, read: { cloud }, write: { cloud = $0 })
        _ = b.reconcile(account: 1, read: { cloud }, write: { cloud = $0 })
        XCTAssertTrue(b.confirmDestination(account: 1, peer: 20))
        XCTAssertFalse(b.confirmDestination(account: 1, peer: 20))
        _ = b.reconcile(account: 1, read: { cloud }, write: { cloud = $0 })
        _ = a.reconcile(account: 1, read: { cloud }, write: { cloud = $0 })
        XCTAssertEqual(a.pendingDeletions(account: 1), [])
        XCTAssertTrue(b.set("新备注", account: 1, peer: 20))
        XCTAssertTrue(b.set(nil, account: 1, peer: 20, checkChannelMigration: true))
        XCTAssertEqual(b.pendingDeletions(account: 1), [])
    }
}
