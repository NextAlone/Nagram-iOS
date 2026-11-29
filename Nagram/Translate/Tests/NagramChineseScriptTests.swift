import Foundation
import XCTest

final class NagramChineseScriptTests: XCTestCase {
    func testConvertsChineseInSentenceContext() {
        let simplified = "她理发后发现头发变长了。"
        let traditional = "她理髮後發現頭髮變長了。"

        XCTAssertEqual(NagramChineseScript.convertForDisplay(simplified, to: .traditional) { [] }, traditional)
        XCTAssertEqual(NagramChineseScript.convertForDisplay(traditional, to: .simplified) { [] }, simplified)
    }

    func testLeavesJapaneseMessagesWithKanaUnchanged() {
        let messages = [
            "日本語を勉強しています",
            "国会で議論する",
            "学校の先生に会った",
            "日本語カタカナ",
            "日本語\u{31F0}",
            "日本語\u{FF66}",
        ]

        for text in messages {
            XCTAssertNil(NagramChineseScript.convertForDisplay(text, to: .simplified) { [] }, text)
            XCTAssertNil(NagramChineseScript.convertForDisplay(text, to: .traditional) { [] }, text)
        }
    }

    func testConvertsLabelsAndPreservesProtectedContentAndOffsets() {
        let source = "👩🏽‍💻 查看记录，联系电报用户。 https://例子.测试/头发 #头发 `剪头发`"
        let original = source as NSString
        let protectedText = ["https://例子.测试/头发", "#头发", "`剪头发`"]
        let ranges = protectedText.map { original.range(of: $0) }

        let converted = NagramChineseScript.convertForDisplay(source, to: .traditional) {
            return ranges.map { $0.lowerBound ..< $0.upperBound }
        }

        XCTAssertEqual(converted, "👩🏽‍💻 查看記錄，聯繫電報用戶。 https://例子.测试/头发 #头发 `剪头发`")
        XCTAssertEqual(converted?.utf16.count, source.utf16.count)
        if let converted {
            for (range, text) in zip(ranges, protectedText) {
                XCTAssertEqual((converted as NSString).substring(with: range), text)
            }
        }
    }

    func testPreservesHanMappingsThatWouldChangeUTF16Width() {
        let source = "㠣 頭髮"
        let converted = NagramChineseScript.convertForDisplay(source, to: .simplified) { [] }

        XCTAssertEqual(converted, "㠣 头发")
        XCTAssertEqual(converted?.utf16.count, source.utf16.count)
    }

    func testReturnsNilWhenThereIsNoDisplayChange() {
        XCTAssertNil(NagramChineseScript.convertForDisplay("", to: .traditional) { [] })
        XCTAssertNil(NagramChineseScript.convertForDisplay("Hello", to: .simplified) { [] })
        XCTAssertNil(NagramChineseScript.convertForDisplay("頭髮", to: .traditional) { [] })
        XCTAssertNil(NagramChineseScript.convertForDisplay("頭髮", to: .simplified) { [0 ..< 2] })
    }
}
