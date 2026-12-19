import Foundation
import XCTest
import AccountContext
import TelegramCore
import TextFormat
@testable import ChatPresentationInterfaceState

// MARK: NAGRAM — 清除格式回归测试：移除选区样式、保留选区外属性与自定义表情、保护边界。
final class ChatTextClearFormattingTests: XCTestCase {
    func testClearsFormattingInSelectionAndPreservesOutsideAndCustomEmoji() {
        let text = NSMutableAttributedString(string: "Keep Clear😀 End")
        let fullRange = NSRange(location: 0, length: text.length)
        let selection = 5 ..< 12
        let selectionRange = NSRange(location: selection.lowerBound, length: selection.count)

        text.addAttributes([
            ChatTextInputAttributes.bold: true,
            ChatTextInputAttributes.italic: true,
            ChatTextInputAttributes.underline: true,
            ChatTextInputAttributes.strikethrough: true,
            ChatTextInputAttributes.monospace: true,
            ChatTextInputAttributes.spoiler: true,
            ChatTextInputAttributes.textUrl: ChatTextInputTextUrlAttribute(url: "https://example.com"),
            ChatTextInputAttributes.date: ChatTextInputTextDateAttribute(date: 1_700_000_000),
            ChatTextInputAttributes.textMention: ChatTextInputTextMentionAttribute(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(42))),
            ChatTextInputAttributes.block: ChatTextInputTextQuoteAttribute(kind: .quote, isCollapsed: false)
        ], range: fullRange)

        let emojiAttribute = ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 123456, file: nil)
        let emojiRange = (text.string as NSString).range(of: "😀")
        text.addAttribute(ChatTextInputAttributes.customEmoji, value: emojiAttribute, range: emojiRange)

        let state = ChatTextInputState(inputText: text, selectionRange: selection)
        let cleared = chatTextInputClearFormattingAttributes(state)

        XCTAssertEqual(cleared.selectionRange, selection)
        XCTAssertEqual(cleared.inputText.string, text.string)

        let clearedAttributes = cleared.inputText.attributes(at: selectionRange.location, effectiveRange: nil)
        XCTAssertTrue(clearedAttributes.isEmpty, "Expected no formatting attributes inside selection, got: \(clearedAttributes.keys)")

        let emojiAttributes = cleared.inputText.attributes(at: emojiRange.location, effectiveRange: nil)
        XCTAssertEqual(emojiAttributes.count, 1)
        XCTAssertNotNil(emojiAttributes[ChatTextInputAttributes.customEmoji])

        let beforeAttributes = cleared.inputText.attributes(at: 0, effectiveRange: nil)
        XCTAssertNotNil(beforeAttributes[ChatTextInputAttributes.bold])
        XCTAssertNotNil(beforeAttributes[ChatTextInputAttributes.block])

        let afterAttributes = cleared.inputText.attributes(at: text.length - 1, effectiveRange: nil)
        XCTAssertNotNil(afterAttributes[ChatTextInputAttributes.italic])
        XCTAssertNotNil(afterAttributes[ChatTextInputAttributes.textUrl])
    }

    func testEmptySelectionReturnsStateUnchanged() {
        let text = NSMutableAttributedString(string: "Bold")
        text.addAttribute(ChatTextInputAttributes.bold, value: true, range: NSRange(location: 0, length: text.length))
        let state = ChatTextInputState(inputText: text, selectionRange: 2 ..< 2)

        let cleared = chatTextInputClearFormattingAttributes(state)
        XCTAssertEqual(cleared.selectionRange, state.selectionRange)
        XCTAssertNotNil(cleared.inputText.attribute(ChatTextInputAttributes.bold, at: 0, effectiveRange: nil))
    }

    func testOutOfBoundsSelectionReturnsStateUnchanged() {
        let text = NSMutableAttributedString(string: "Bold")
        text.addAttribute(ChatTextInputAttributes.bold, value: true, range: NSRange(location: 0, length: text.length))
        let state = ChatTextInputState(inputText: text, selectionRange: 0 ..< 10)

        let cleared = chatTextInputClearFormattingAttributes(state)
        XCTAssertEqual(cleared.selectionRange, state.selectionRange)
        XCTAssertNotNil(cleared.inputText.attribute(ChatTextInputAttributes.bold, at: 0, effectiveRange: nil))
    }
}
