import CoreFoundation
import Foundation

public enum NagramChineseScript {
    case simplified
    case traditional

    /// Converts the entire string to the requested script, returning nil if the system transform fails.
    public static func convert(_ text: String, to script: NagramChineseScript) -> String? {
        let transform: CFString
        switch script {
        case .simplified:
            transform = "Traditional-Simplified" as CFString
        case .traditional:
            transform = "Simplified-Traditional" as CFString
        }

        let convertedText = NSMutableString(string: text)
        guard CFStringTransform(convertedText as CFMutableString, nil, transform, false) else {
            return nil
        }
        return convertedText as String
    }

    /// Converts chat text while keeping protected content and every UTF-16 entity offset intact.
    /// Text containing kana is left unchanged to avoid converting Japanese kanji.
    public static func convertForDisplay(_ text: String, to script: NagramChineseScript, protectedUtf16Ranges: () -> [Range<Int>]) -> String? {
        guard text.utf8.contains(where: { $0 >= 0x80 }), !self.containsKana(text), let converted = self.convert(text, to: script), !text.utf16.elementsEqual(converted.utf16) else {
            return nil
        }
        guard text.unicodeScalars.count == converted.unicodeScalars.count else {
            return nil
        }

        var protectedOffsets = IndexSet()
        let length = text.utf16.count
        for range in protectedUtf16Ranges() {
            let lowerBound = max(0, range.lowerBound)
            let upperBound = min(length, range.upperBound)
            if lowerBound < upperBound {
                protectedOffsets.insert(integersIn: lowerBound ..< upperBound)
            }
        }

        var display = String.UnicodeScalarView()
        var offset = 0
        var changed = false
        for (original, replacement) in zip(text.unicodeScalars, converted.unicodeScalars) {
            let end = offset + (original.value <= 0xffff ? 1 : 2)
            // Some rare Han mappings cross the BMP boundary. Keep those characters to preserve entity offsets.
            if original != replacement, (original.value <= 0xffff) == (replacement.value <= 0xffff), !protectedOffsets.intersects(integersIn: offset ..< end) {
                display.append(replacement)
                changed = true
            } else {
                display.append(original)
            }
            offset = end
        }
        return changed ? String(display) : nil
    }

    private static func containsKana(_ text: String) -> Bool {
        return text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3040 ... 0x30ff, 0x31f0 ... 0x31ff, 0xff66 ... 0xff9f:
                return true
            default:
                return false
            }
        }
    }
}
