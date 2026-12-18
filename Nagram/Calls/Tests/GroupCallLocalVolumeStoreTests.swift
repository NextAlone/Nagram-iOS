import XCTest

final class GroupCallLocalVolumeStoreTests: XCTestCase {
    func testFollowsServerUntilEditedAndAgainAfterReset() {
        let session = GroupCallLocalVolumeStore<Int64>(localOnly: true)
        XCTAssertEqual(session.volume(for: 5, serverVolume: 6000), 6000)
        session.set(peerId: 5, volume: 7500)
        XCTAssertEqual(session.volume(for: 5, serverVolume: 14000), 7500)
        XCTAssertEqual(session.volume(for: -5, serverVolume: 14000), 14000)
        session.reset(5)
        XCTAssertEqual(session.volume(for: 5, serverVolume: 14000), 14000)
    }

    func testUnmuteRestoresPersonalGainOrLatestDefault() {
        let session = GroupCallLocalVolumeStore<Int64>(localOnly: true)
        session.set(peerId: 5, volume: 7500)
        session.set(peerId: 5, volume: 0)
        XCTAssertTrue(session.isMuted(5))
        XCTAssertEqual(session.volume(for: 5, serverVolume: 14000), 0)
        session.unmute(5)
        XCTAssertFalse(session.isMuted(5))
        XCTAssertEqual(session.volume(for: 5, serverVolume: 14000), 7500)

        session.set(peerId: -5, volume: 0)
        XCTAssertTrue(session.isMuted(-5))
        session.unmute(-5)
        XCTAssertFalse(session.isMuted(-5))
        XCTAssertEqual(session.volume(for: -5, serverVolume: 14000), 14000)
    }

    func testPositiveGainUnmutesAndRejoinDropsOverrides() {
        let session = GroupCallLocalVolumeStore<Int64>(localOnly: true)
        session.set(peerId: 5, volume: 0)
        session.set(peerId: 5, volume: 20000)
        XCTAssertFalse(session.isMuted(5))
        XCTAssertEqual(session.volume(for: 5, serverVolume: 10000), 20000)
        XCTAssertEqual(GroupCallLocalVolumeStore<Int64>(localOnly: true).volume(for: 5, serverVolume: 10000), 10000)
    }

    func testExplicitHundredPercentOverrideIsPreservedUntilReset() {
        let session = GroupCallLocalVolumeStore<Int64>(localOnly: true)
        session.set(peerId: 5, volume: 10000)
        XCTAssertTrue(session.hasOverride(for: 5))
        XCTAssertEqual(session.volume(for: 5, serverVolume: 6000), 10000)
        session.reset(5)
        XCTAssertFalse(session.hasOverride(for: 5))
        XCTAssertEqual(session.volume(for: 5, serverVolume: 6000), 6000)
    }

    func testMuteUnmuteAndVolumeEditsAreBlockedForOthers() {
        let session = GroupCallLocalVolumeStore<Int64>(localOnly: true)
        XCTAssertTrue(session.blocksEdit(isSelf: false, mute: true, volume: nil))
        XCTAssertTrue(session.blocksEdit(isSelf: false, mute: false, volume: nil))
        XCTAssertTrue(session.blocksEdit(isSelf: false, mute: false, volume: 10000))
        XCTAssertTrue(session.blocksEdit(isSelf: false, mute: nil, volume: 0))
        XCTAssertTrue(session.blocksEdit(isSelf: false, mute: nil, volume: 17000))
        XCTAssertFalse(session.blocksEdit(isSelf: true, mute: true, volume: nil))
        XCTAssertFalse(session.blocksEdit(isSelf: true, mute: false, volume: nil))
        XCTAssertFalse(session.blocksEdit(isSelf: false, mute: nil, volume: nil))
        XCTAssertFalse(GroupCallLocalVolumeStore<Int64>(localOnly: false).blocksEdit(isSelf: false, mute: false, volume: 10000))
    }
}
