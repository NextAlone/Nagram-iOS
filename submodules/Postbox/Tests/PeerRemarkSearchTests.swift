import XCTest
@testable import Postbox

// MARK: NAGRAM
final class PeerRemarkSearchTests: XCTestCase {
    func testInboxMatchesChannelRemarkWhenOnlyInboxIsInChatList() {
        let fixture = PostboxFixture(name: "PeerRemarkInboxSearchTests")
        defer { fixture.close() }

        let channel = MessageHistoryTableFixture.peerId(110)
        let inbox = MessageHistoryTableFixture.peerId(111)
        fixture.transaction { transaction in
            transaction.updatePeersInternal([
                FixturePeer(id: channel, title: "Channel"),
                FixturePeer(id: inbox, title: "Inbox", associatedPeerId: channel)
            ], update: { _, updated in updated })
            transaction.updatePeerChatListInclusion(inbox, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            let messageId = MessageId(peerId: inbox, namespace: PostboxFixture.messageNamespace, id: 1)
            let _ = transaction.addMessages([MessageHistoryTableFixture.storeMessage(id: messageId, timestamp: 100)], location: .Random)
        }
        fixture.transaction { transaction in
            XCTAssertTrue(transaction.searchPeers(query: "Alias", predicate: nil).isEmpty)
            XCTAssertEqual(transaction.searchPeers(query: "Channel", predicate: nil).map(\.peerId), [inbox])
            let matches = transaction.searchPeers(query: "Alias", predicate: nil, additionalMatchingPeerIds: [channel.toInt64()])
            XCTAssertEqual(matches.map(\.peerId), [inbox])
        }
        fixture.transaction { transaction in
            transaction.updatePeerChatListInclusion(channel, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            let messageId = MessageId(peerId: channel, namespace: PostboxFixture.messageNamespace, id: 1)
            let _ = transaction.addMessages([MessageHistoryTableFixture.storeMessage(id: messageId, timestamp: 200)], location: .Random)
        }
        fixture.transaction { transaction in
            let matches = transaction.searchPeers(query: "Alias", predicate: nil, additionalMatchingPeerIds: [channel.toInt64()])
            XCTAssertEqual(matches.map(\.peerId), [channel, inbox])
        }
    }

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

    func testInboxInsertedBeforeChannelAndRepairOnReopeningAnOldIndex() {
        let fixture = PostboxFixture(name: "PeerRemarkReopenedInboxSearchTests")
        defer { fixture.close() }

        let channel = MessageHistoryTableFixture.peerId(120)
        let inbox = MessageHistoryTableFixture.peerId(121)
        fixture.transaction { transaction in
            transaction.updatePeersInternal([
                FixturePeer(id: inbox, title: "Inbox", associatedPeerId: channel),
                FixturePeer(id: channel, title: "Channel")
            ], update: { _, updated in updated })
            transaction.updatePeerChatListInclusion(inbox, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            let messageId = MessageId(peerId: inbox, namespace: PostboxFixture.messageNamespace, id: 1)
            let _ = transaction.addMessages([MessageHistoryTableFixture.storeMessage(id: messageId, timestamp: 100)], location: .Random)
        }
        fixture.transaction { transaction in
            XCTAssertEqual(transaction.searchPeers(query: "Channel", predicate: nil).map(\.peerId), [inbox])
            transaction.updatePeersInternal([FixturePeer(id: channel, title: "Inbox")], update: { _, updated in updated })
        }

        // Older databases can store the correct channel but still index the inbox's own name.
        fixture.reopen(updatingStoredData: { database in
            let key = ValueBoxKey(length: 8)
            key.setInt64(0, value: channel.toInt64())
            let encoder = PostboxEncoder()
            encoder.encodeRootObject(FixturePeer(id: channel, title: "Channel"))
            database.set(PeerTable.tableSpec(2), key: key, value: encoder.readBufferNoCopy())
            key.setInt64(0, value: 0x4e470001)
            database.remove(MetadataTable.tableSpec(0), key: key, secure: false)
        })
        func checkIndex() {
            fixture.transaction { transaction in
                XCTAssertEqual(transaction.searchPeers(query: "Channel", predicate: nil).map(\.peerId), [inbox])
                XCTAssertTrue(transaction.searchPeers(query: "Inbox", predicate: nil).isEmpty)
            }
        }
        checkIndex()
        fixture.reopen(updatingStoredData: { _ in })
        checkIndex()
    }
}
