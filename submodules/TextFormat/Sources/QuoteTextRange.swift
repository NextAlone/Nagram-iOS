import Foundation
import NagramSettings // MARK: NAGRAM

/// The range of a reply quote in a message's text: the occurrence of `quoteText` nearest to `offset` (a UTF-16
/// offset into `string`), or the first occurrence when there is no offset.
public func findQuoteRange(string: String, quoteText: String, offset: Int?) -> NSRange? {
    let nsString = string as NSString
    // MARK: NAGRAM — Use the known occurrence even when it overlaps an earlier match.
    let quoteLength = quoteText.utf16.count
    if let offset, offset >= 0, offset <= nsString.length, quoteLength <= nsString.length - offset {
        let range = NSRange(location: offset, length: quoteLength)
        if nsString.substring(with: range) == quoteText {
            return range
        }
    }
    var currentRange: NSRange?
    while true {
        let startOffset = currentRange?.upperBound ?? 0
        let range = nsString.range(of: quoteText, range: NSRange(location: startOffset, length: nsString.length - startOffset))
        if range.location != NSNotFound {
            if let offset {
                if let currentRangeValue = currentRange {
                    if abs(range.location - offset) > abs(currentRangeValue.location - offset) {
                        break
                    } else {
                        currentRange = range
                    }
                } else {
                    currentRange = range
                }
            } else {
                currentRange = range
                break
            }
        } else {
            break
        }
    }
    return currentRange
}

// MARK: NAGRAM — Restore the quote in display text before custom emoji become layout placeholders.
public func replyQuoteSelectionRange(messageText: String, quoteText: String, offset: Int?, insertedUtf16Offsets: [Int] = []) -> NSRange? {
    guard !quoteText.isEmpty, let sourceRange = findQuoteRange(string: messageText, quoteText: quoteText, offset: offset) else {
        return nil
    }
    let range = NagramPangu.transformRange(sourceRange.lowerBound ..< sourceRange.upperBound, insertedUtf16Offsets: insertedUtf16Offsets)
    return NSRange(range)
}

/// The range of a reply quote in a message's text as a text node lays it out, for that layout's rects.
///
/// A text node lays each custom emoji out as a placeholder character carrying the emoji's own text in
/// `originalTextAttributeKey`, while a quote's text and offset are those of the message text, custom emoji included as
/// their emoji characters. The quote is therefore looked for in the original text and its range mapped back onto
/// `layoutString`; a quote boundary falling inside an emoji's text takes in the whole placeholder.
public func findQuoteRange(layoutString: NSAttributedString, quoteText: String, offset: Int?) -> NSRange? {
    let source = textLayoutSource(layoutString)
    guard let originalRange = findQuoteRange(string: source.text, quoteText: quoteText, offset: offset) else {
        return nil
    }
    return layoutRange(for: originalRange, replacements: source.replacements)
}

// MARK: NAGRAM — Map already matched ranges by offset, including overlapping text and custom emoji.
public func textLayoutRanges(layoutString: NSAttributedString, originalText: String, originalRanges: [NSRange]) -> [NSRange] {
    guard !originalRanges.isEmpty else {
        return []
    }
    let source = textLayoutSource(layoutString)
    guard source.text.utf16.elementsEqual(originalText.utf16) else {
        return []
    }
    let length = source.text.utf16.count
    return originalRanges.compactMap { range in
        guard range.location >= 0, range.location <= length, range.length > 0, range.length <= length - range.location else {
            return nil
        }
        return layoutRange(for: range, replacements: source.replacements)
    }
}

// MARK: NAGRAM — Expand custom emoji placeholders once for both quote and search range mapping.
private func textLayoutSource(_ layoutString: NSAttributedString) -> (text: String, replacements: [(layoutRange: NSRange, originalRange: NSRange)]) {
    var replacements: [(layoutRange: NSRange, originalRange: NSRange)] = []
    let originalString = NSMutableString()
    let layoutNSString = layoutString.string as NSString
    layoutString.enumerateAttribute(originalTextAttributeKey, in: NSRange(location: 0, length: layoutString.length), options: [], using: { value, range, _ in
        if let value = value as? OriginalTextAttribute {
            let originalText = value.string as NSString
            replacements.append((layoutRange: range, originalRange: NSRange(location: originalString.length, length: originalText.length)))
            originalString.append(value.string)
        } else {
            originalString.append(layoutNSString.substring(with: range))
        }
    })
    return (originalString as String, replacements)
}

// MARK: NAGRAM
private func layoutRange(for originalRange: NSRange, replacements: [(layoutRange: NSRange, originalRange: NSRange)]) -> NSRange {
    func layoutPosition(originalPosition: Int, isUpperBound: Bool) -> Int {
        var delta = 0
        for replacement in replacements {
            if originalPosition >= replacement.originalRange.upperBound {
                delta += replacement.layoutRange.length - replacement.originalRange.length
            } else if originalPosition > replacement.originalRange.location {
                return isUpperBound ? replacement.layoutRange.upperBound : replacement.layoutRange.location
            } else {
                break
            }
        }
        return originalPosition + delta
    }

    let lowerBound = layoutPosition(originalPosition: originalRange.location, isUpperBound: false)
    let upperBound = layoutPosition(originalPosition: originalRange.upperBound, isUpperBound: true)
    return NSRange(location: lowerBound, length: max(0, upperBound - lowerBound))
}
