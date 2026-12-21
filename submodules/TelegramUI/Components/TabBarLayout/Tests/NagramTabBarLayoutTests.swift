import XCTest
import UIKit
import Display
import TabBarLayout

// MARK: NAGRAM — the bottom-bar width and alignment settings.
final class NagramTabBarLayoutTests: XCTestCase {
    private let twoItems: [CGFloat] = [40.0, 44.0]

    func test_width_zero_isUIKitsBarWithoutAccessory() {
        // Two items hug their content: 24 * 2 + 32 + 54 * 2 = 188.
        let result = nagramTabBarSystemItemsLayout(fittedItemWidths: self.twoItems, availableLength: 300.0, fillRatio: 0.0, scale: 3.0)
        let official = tabBarSystemItemsLayout(fittedItemWidths: self.twoItems, availableLength: 300.0, hasAccessory: false, scale: 3.0)
        XCTAssertEqual(result, official)
        XCTAssertEqual(result.size.width, 188.0)
    }

    func test_width_full_fillsTheAvailableLength() {
        let result = nagramTabBarSystemItemsLayout(fittedItemWidths: self.twoItems, availableLength: 300.0, fillRatio: 1.0, scale: 3.0)
        XCTAssertEqual(result.size.width, 300.0)
    }

    func test_width_half_isHalfwayBetweenCompactAndFull() {
        let result = nagramTabBarSystemItemsLayout(fittedItemWidths: self.twoItems, availableLength: 300.0, fillRatio: 0.5, scale: 3.0)
        XCTAssertEqual(result.size.width, 244.0)
    }

    func test_width_growsWithTheRatio() {
        // The search button used to make UIKit's flexible layout fill the row at every ratio; the available
        // length already leaves the button out, so every step must lengthen the bar.
        var previous: CGFloat = 0.0
        for step in 0 ... 10 {
            let width = nagramTabBarSystemItemsLayout(fittedItemWidths: self.twoItems, availableLength: 300.0, fillRatio: CGFloat(step) / 10.0, scale: 3.0).size.width
            XCTAssertGreaterThan(width, previous, "ratio \(step * 10)%")
            previous = width
        }
    }

    func test_width_fourItems_zeroHugsInsteadOfFilling() {
        // 24 * 2 + 54 * 4 + 14 * 3 = 306.
        let items: [CGFloat] = [40.0, 40.0, 40.0, 40.0]
        let result = nagramTabBarSystemItemsLayout(fittedItemWidths: items, availableLength: 400.0, fillRatio: 0.0, scale: 3.0)
        XCTAssertEqual(result.size.width, 306.0)
        XCTAssertLessThanOrEqual(result.itemFrames.last?.maxX ?? 0.0, result.size.width)
        XCTAssertEqual(nagramTabBarSystemItemsLayout(fittedItemWidths: items, availableLength: 400.0, fillRatio: 1.0, scale: 3.0).size.width, 400.0)
    }

    func test_width_compactNeverExceedsTheAvailableLength() {
        let items: [CGFloat] = [80.0, 80.0, 80.0, 80.0, 80.0]
        XCTAssertEqual(nagramTabBarSystemCompactLength(fittedItemWidths: items, availableLength: 300.0, scale: 3.0), 300.0)
    }

    func test_rowOrigins_withoutSlot_startAtZero() {
        for alignment in [NagramTabBarRowAlignment.leading, .centeredBesideSlot, .centeredWithSlot] {
            let origins = nagramTabBarRowOrigins(tabsLength: 200.0, slotLength: nil, availableLength: 360.0, alignment: alignment)
            XCTAssertEqual(origins.tabs, 0.0)
            XCTAssertNil(origins.slot)
        }
    }

    func test_rowOrigins_withSlot() {
        // 360 - 62 - 8 = 290 for the items.
        let leading = nagramTabBarRowOrigins(tabsLength: 200.0, slotLength: 62.0, availableLength: 360.0, alignment: .leading)
        XCTAssertEqual(leading.tabs, 0.0)
        XCTAssertEqual(leading.slot, 298.0)

        let besideSlot = nagramTabBarRowOrigins(tabsLength: 200.0, slotLength: 62.0, availableLength: 360.0, alignment: .centeredBesideSlot)
        XCTAssertEqual(besideSlot.tabs, 45.0)
        XCTAssertEqual(besideSlot.slot, 298.0)

        // 200 + 8 + 62 = 270, centred in 360.
        let withSlot = nagramTabBarRowOrigins(tabsLength: 200.0, slotLength: 62.0, availableLength: 360.0, alignment: .centeredWithSlot)
        XCTAssertEqual(withSlot.tabs, 45.0)
        XCTAssertEqual(withSlot.slot, 253.0)
    }

    func test_rowOrigins_neverOverlapTheSlot() {
        for alignment in [NagramTabBarRowAlignment.leading, .centeredBesideSlot, .centeredWithSlot] {
            for tabsLength in stride(from: CGFloat(100.0), through: 290.0, by: 10.0) {
                let origins = nagramTabBarRowOrigins(tabsLength: tabsLength, slotLength: 62.0, availableLength: 360.0, alignment: alignment)
                let slot = origins.slot ?? 0.0
                XCTAssertGreaterThanOrEqual(origins.tabs, 0.0)
                XCTAssertGreaterThanOrEqual(slot - (origins.tabs + tabsLength), 8.0, "\(alignment) \(tabsLength)")
                XCTAssertLessThanOrEqual(slot + 62.0, 360.0)
            }
        }
    }

    func test_rowOrigins_fullItems_sameForEveryAlignment() {
        for alignment in [NagramTabBarRowAlignment.leading, .centeredBesideSlot, .centeredWithSlot] {
            let origins = nagramTabBarRowOrigins(tabsLength: 290.0, slotLength: 62.0, availableLength: 360.0, alignment: alignment)
            XCTAssertEqual(origins.tabs, 0.0)
            XCTAssertEqual(origins.slot, 298.0)
        }
    }

    // MARK: NAGRAM — iPad bottom labels and the independent search slot.
    func test_iPadHorizontalTitlesFollowSettingWithoutChangingPhoneOrSideBar() {
        for enabled in [true, false] {
            XCTAssertEqual(nagramTabBarShowsTitles(axis: .horizontal, isCompact: true, isPad: true, showLabels: enabled), enabled)
            XCTAssertFalse(nagramTabBarShowsTitles(axis: .vertical, isCompact: true, isPad: true, showLabels: enabled))
            XCTAssertFalse(nagramTabBarShowsTitles(axis: .horizontal, isCompact: true, isPad: false, showLabels: enabled))
            for isPad in [true, false] {
                XCTAssertEqual(nagramTabBarShowsTitles(axis: .horizontal, isCompact: false, isPad: isPad, showLabels: enabled), enabled)
            }
        }
    }

    func test_iPadTitlesReserveHeightAndKeepTheSearchSlotClear() {
        // The 1194 × 834 iPad has a 398pt master pane in landscape and a 320pt one in portrait.
        for paneWidth: CGFloat in [320.0, 398.0] {
            for count in [4, 5] {
                for showsTitles in [false, true] {
                    let height = nagramTabBarCompactHeight(showsTitles: showsTitles)
                    let inset = showsTitles ? nagramTabBarLabeledSideInset(paneWidth: paneWidth, itemCount: count, hasStandaloneSlot: true, preferredInset: 20.0) : 20.0
                    let rowWidth = paneWidth - 2.0 * inset
                    let available = rowWidth - height - nagramTabBarSlotSpacing
                    for ratio: CGFloat in [0.0, 0.5, 1.0] {
                        let layout = nagramTabBarCompactItemsLayout(itemCount: count, availableLength: available, fillRatio: ratio, showsTitles: showsTitles, scale: 2.0)
                        XCTAssertEqual(layout.size.height, showsTitles ? 64.0 : 48.0)
                        XCTAssertEqual(layout.size.height, height)
                        XCTAssertLessThanOrEqual(layout.size.width, available)
                        for frame in layout.itemFrames {
                            XCTAssertEqual(frame.height, showsTitles ? 56.0 : 40.0)
                            XCTAssertEqual(frame.maxY + tabBarInnerInset, height)
                            XCTAssertLessThanOrEqual(frame.maxX + tabBarInnerInset, layout.size.width)
                        }
                    }
                }
            }
        }
    }

    // MARK: NAGRAM — 40pt truncated Contacts and Settings on the 320pt master.
    func test_portraitFiveLabelsFitBesideSearchWithoutShrinkingOtherMargins() {
        let inset = nagramTabBarLabeledSideInset(paneWidth: 320.0, itemCount: 5, hasStandaloneSlot: true, preferredInset: 20.0)
        let rowWidth = 320.0 - inset * 2.0
        let layout = nagramTabBarCompactItemsLayout(itemCount: 5, availableLength: rowWidth - 64.0 - 8.0, fillRatio: 0.0, showsTitles: true, scale: 2.0)
        XCTAssertEqual(layout.itemFrames.map { $0.width }, Array(repeating: CGFloat(46.0), count: 5))
        let origins = nagramTabBarRowOrigins(tabsLength: layout.size.width, slotLength: 64.0, availableLength: rowWidth, alignment: .leading)
        XCTAssertEqual(origins.slot, layout.size.width + 8.0)
        XCTAssertEqual(nagramTabBarLabeledSideInset(paneWidth: 320.0, itemCount: 4, hasStandaloneSlot: true, preferredInset: 20.0), 20.0)
        XCTAssertEqual(nagramTabBarLabeledSideInset(paneWidth: 320.0, itemCount: 5, hasStandaloneSlot: false, preferredInset: 20.0), 20.0)
        XCTAssertEqual(nagramTabBarLabeledSideInset(paneWidth: 398.0, itemCount: 5, hasStandaloneSlot: true, preferredInset: 20.0), 20.0)
    }

    func test_narrowLabeledItemsKeepSelectionInsideTheirSlot() {
        let layout = nagramTabBarCompactItemsLayout(itemCount: 5, availableLength: 208.0, fillRatio: 1.0, showsTitles: true, scale: 2.0)
        for item in layout.itemFrames {
            let lens = tabBarLensSelectionFrame(axis: .horizontal, barSize: layout.size, selectedItemFrame: item, drag: nil, widenNarrowItems: false)
            XCTAssertEqual(lens, item.insetBy(dx: -tabBarInnerInset, dy: -tabBarInnerInset))
        }
    }

    // MARK: NAGRAM — measured unselected titles in a five-tab iPad master pane.
    func test_compactTitlesShareSpaceWithoutMovingTheSearchSlot() {
        let titles: [CGFloat] = [45, 24.5, 29, 27.5, 41.5]
        for scale: CGFloat in [2, 3] {
            for ratio: CGFloat in [0, 0.5, 1] {
                let layout = nagramTabBarCompactItemsLayout(itemCount: 5, availableLength: 238, fillRatio: ratio, showsTitles: true, titleWidths: titles, scale: scale)
                XCTAssertEqual(layout.size.width, 238)
                XCTAssertEqual(layout.itemFrames.map { $0.width }, [50, 44, 44, 44, 48])
                XCTAssertEqual(layout.itemFrames.last?.maxX, layout.size.width - tabBarInnerInset)
                let tight = nagramTabBarCompactItemsLayout(itemCount: 5, availableLength: 208, fillRatio: ratio, showsTitles: true, titleWidths: titles, scale: scale)
                XCTAssertEqual(tight.itemFrames.map { $0.width }, [40, 40, 40, 40, 40])
            }
        }
    }

    func test_chatInputFollowsTheRenderedRowWhenAvailableTabsChange() {
        let empty = nagramTabBarCompactItemsLayout(itemCount: 0, availableLength: 208.0, fillRatio: 1.0, showsTitles: true, scale: 2.0)
        let news = nagramTabBarCompactItemsLayout(itemCount: 2, availableLength: 208.0, fillRatio: 1.0, showsTitles: true, scale: 2.0)
        let icons = nagramTabBarCompactItemsLayout(itemCount: 2, availableLength: 208.0, fillRatio: 1.0, showsTitles: false, scale: 2.0)
        let offsets = [empty, news, icons, empty].map { layout in
            tabBarAlignedRowBottomInsetOffset(bottomInset: 20.0, rowSpacing: 8.0, rowHeight: 40.0, barHeight: layout.size.height)
        }
        XCTAssertEqual(offsets, [-4.0, 4.0, -4.0, -4.0])
    }

    func test_compactWidth_zeroUsesCompactItemLength() {
        let result = nagramTabBarCompactItemsLayout(itemCount: 4, availableLength: 400.0, fillRatio: 0.0, scale: 2.0)
        XCTAssertEqual(result.size, CGSize(width: 4.0 * tabBarItemLength + tabBarInnerInset * 2.0, height: tabBarCompactItemThickness + tabBarInnerInset * 2.0))
        XCTAssertEqual(result.itemFrames.count, 4)
        XCTAssertEqual(result.itemFrames[0], CGRect(x: tabBarInnerInset, y: tabBarInnerInset, width: tabBarItemLength, height: tabBarCompactItemThickness))
        XCTAssertEqual(result.itemFrames[3].maxX + tabBarInnerInset, result.size.width)
    }

    func test_compactWidth_fullFillsAvailableLength() {
        let result = nagramTabBarCompactItemsLayout(itemCount: 4, availableLength: 400.0, fillRatio: 1.0, scale: 2.0)
        XCTAssertEqual(result.size, CGSize(width: 400.0, height: tabBarCompactItemThickness + tabBarInnerInset * 2.0))
        XCTAssertEqual(result.itemFrames.count, 4)
        for frame in result.itemFrames {
            XCTAssertEqual(frame.width, 98.0)
            XCTAssertEqual(frame.height, tabBarCompactItemThickness)
        }
    }

    func test_compactWidth_interpolatesAndGrowsMonotonically() {
        let half = nagramTabBarCompactItemsLayout(itemCount: 4, availableLength: 400.0, fillRatio: 0.5, scale: 2.0)
        XCTAssertEqual(half.itemFrames.first?.width, 77.0)
        XCTAssertEqual(half.size.width, 316.0)

        var previous: CGFloat = 0.0
        for step in 0 ... 10 {
            let width = nagramTabBarCompactItemsLayout(itemCount: 4, availableLength: 400.0, fillRatio: CGFloat(step) / 10.0, scale: 2.0).size.width
            XCTAssertGreaterThan(width, previous, "ratio \(step * 10)%")
            previous = width
        }
    }

    func test_compactWidth_tightAvailableLengthNeverOverflows() {
        let result = nagramTabBarCompactItemsLayout(itemCount: 4, availableLength: 200.0, fillRatio: 0.0, scale: 2.0)
        XCTAssertLessThanOrEqual(result.size.width, 200.0)
        XCTAssertEqual(result.itemFrames.first?.width, 48.0)
        let full = nagramTabBarCompactItemsLayout(itemCount: 4, availableLength: 200.0, fillRatio: 1.0, scale: 2.0)
        XCTAssertEqual(full, result)
    }

    func test_compactWidth_zeroItemsReturnsEmptyLayout() {
        let result = nagramTabBarCompactItemsLayout(itemCount: 0, availableLength: 400.0, fillRatio: 1.0, scale: 2.0)
        XCTAssertTrue(result.itemFrames.isEmpty)
        XCTAssertEqual(result.size, CGSize(width: tabBarInnerInset * 2.0, height: tabBarCompactItemThickness + tabBarInnerInset * 2.0))
    }
}
