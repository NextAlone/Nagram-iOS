import XCTest
@testable import Postbox

// MARK: NAGRAM
final class PeerRemarkSearchTests: XCTestCase {
    func testRemarkMatchesUseNormalSearchOrderingMembershipAndFolder() {
        let fixture = PostboxFixture(name: "PeerRemarkSearchTests")
        defer { fixture.close() }

        let older = MessageHistoryTableFixture.peerId(101)
        let newer = MessageHistoryTableFixture.peerId(102)
        let left = MessageHistoryTableFixture.peerId(103)
        fixture.transaction { transaction in
            transaction.updatePeersInternal([
                FixturePeer(id: older, title: "Original"),
                FixturePeer(id: newer, title: "Newer"),
                FixturePeer(id: left, title: "Left")
            ], update: { _, updated in updated })
            for (offset, id) in [older, newer].enumerated() {
                let messageId = MessageId(peerId: id, namespace: PostboxFixture.messageNamespace, id: 1)
                transaction.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
                let _ = transaction.addMessages([MessageHistoryTableFixture.storeMessage(id: messageId, timestamp: 100 + Int32(offset))], location: .Random)
            }
        }

        let matching: Set<Int64> = [older.toInt64(), newer.toInt64(), left.toInt64()]
        fixture.transaction { transaction in
            func search(_ query: String, _ remarkIds: Set<Int64> = [], folder: ChatListFilterPredicate? = nil) -> [PeerId] {
                return transaction.searchPeers(query: query, predicate: folder, additionalMatchingPeerIds: remarkIds).map(\.peerId)
            }
            XCTAssertEqual(search("Original"), [older])
            XCTAssertEqual(search("Original", matching), [newer, older])
            XCTAssertEqual(search("Alias", matching), [newer, older])
            XCTAssertEqual(search("Alias"), [])

            let folder = ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [newer], pinnedPeerIds: [], messageTagSummary: nil, includeAdditionalPeerGroupIds: [], include: { _, _, _, _, _ in true })
            XCTAssertEqual(search("Alias", matching, folder: folder), [older])
        }
    }
}
