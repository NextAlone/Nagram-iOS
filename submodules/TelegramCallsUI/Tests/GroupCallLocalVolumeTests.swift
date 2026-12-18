import Foundation
import XCTest
import NagramCalls
import TelegramCore

final class GroupCallLocalVolumeTests: XCTestCase {
    private let userPeer = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(5))
    private let channelPeer = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(5))

    func testFollowsServerUntilEditedAndAgainAfterReset() {
        let session = GroupCallLocalVolumeSession(localOnly: true)
        XCTAssertEqual(session.volume(for: userPeer, serverVolume: 6000), 6000)
        session.set(peerId: userPeer, volume: 7500)
        XCTAssertEqual(session.volume(for: userPeer, serverVolume: 14000), 7500)
        XCTAssertEqual(session.volume(for: channelPeer, serverVolume: 14000), 14000)
        session.reset(userPeer)
        XCTAssertEqual(session.volume(for: userPeer, serverVolume: 14000), 14000)
    }

    func testUnmuteRestoresPersonalGainOrLatestDefault() {
        let session = GroupCallLocalVolumeSession(localOnly: true)
        session.set(peerId: userPeer, volume: 7500)
        session.set(peerId: userPeer, volume: 0)
        XCTAssertTrue(session.isMuted(userPeer))
        XCTAssertEqual(session.volume(for: userPeer, serverVolume: 14000), 0)
        session.unmute(userPeer)
        XCTAssertFalse(session.isMuted(userPeer))
        XCTAssertEqual(session.volume(for: userPeer, serverVolume: 14000), 7500)

        session.set(peerId: channelPeer, volume: 0)
        XCTAssertTrue(session.isMuted(channelPeer))
        session.unmute(channelPeer)
        XCTAssertFalse(session.isMuted(channelPeer))
        XCTAssertEqual(session.volume(for: channelPeer, serverVolume: 14000), 14000)
    }

    func testPositiveGainUnmutesAndRejoinDropsOverrides() {
        let session = GroupCallLocalVolumeSession(localOnly: true)
        session.set(peerId: userPeer, volume: 0)
        session.set(peerId: userPeer, volume: 20000)
        XCTAssertFalse(session.isMuted(userPeer))
        XCTAssertEqual(session.volume(for: userPeer, serverVolume: 10000), 20000)
        XCTAssertEqual(GroupCallLocalVolumeSession(localOnly: true).volume(for: userPeer, serverVolume: 10000), 10000)
    }

    func testExplicitHundredPercentOverrideIsPreservedUntilReset() {
        let session = GroupCallLocalVolumeSession(localOnly: true)
        session.set(peerId: userPeer, volume: 10000)
        XCTAssertTrue(session.hasOverride(for: userPeer))
        XCTAssertEqual(session.volume(for: userPeer, serverVolume: 6000), 10000)
        session.reset(userPeer)
        XCTAssertFalse(session.hasOverride(for: userPeer))
        XCTAssertEqual(session.volume(for: userPeer, serverVolume: 6000), 6000)
    }

    func testMuteUnmuteAndVolumeEditsAreBlockedForOthers() {
        let session = GroupCallLocalVolumeSession(localOnly: true)
        XCTAssertTrue(session.blocksEdit(isSelf: false, mute: true, volume: nil))
        XCTAssertTrue(session.blocksEdit(isSelf: false, mute: false, volume: nil))
        XCTAssertTrue(session.blocksEdit(isSelf: false, mute: false, volume: 10000))
        XCTAssertTrue(session.blocksEdit(isSelf: false, mute: nil, volume: 0))
        XCTAssertTrue(session.blocksEdit(isSelf: false, mute: nil, volume: 17000))
        XCTAssertFalse(session.blocksEdit(isSelf: true, mute: true, volume: nil))
        XCTAssertFalse(session.blocksEdit(isSelf: true, mute: false, volume: nil))
        XCTAssertFalse(session.blocksEdit(isSelf: false, mute: nil, volume: nil))
        XCTAssertFalse(GroupCallLocalVolumeSession(localOnly: false).blocksEdit(isSelf: false, mute: false, volume: 10000))
    }
}
