import CoreGraphics
import CoreText
import Foundation

enum NagramSensitiveMediaBadge {
    static let scale = 3
    private static let images = NSCache<NSString, CGImage>()

    // Draw in Core Graphics coordinates so the visible glyphs share the capsule's center.
    static func image(for title: String) -> CGImage? {
        if let image = images.object(forKey: title as NSString) { return image }
        guard let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, 11, nil) else { return nil }
        let text = NSAttributedString(string: title, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)
        ])
        let line = CTLineCreateWithAttributedString(text)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let size = CGSize(width: max(49, ceil(ink.width) + 12), height: 20)
        let bounds = CGRect(origin: .zero, size: size)
        guard let context = CGContext(data: nil, width: Int(size.width) * scale, height: Int(size.height) * scale, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }

        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.setFillColor(gray: 0.29, alpha: 1)
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: bounds.midY, cornerHeight: bounds.midY, transform: nil))
        context.fillPath()

        context.textPosition = CGPoint(x: bounds.midX - ink.midX, y: bounds.midY - ink.midY)
        CTLineDraw(line, context)
        guard let image = context.makeImage() else { return nil }
        images.setObject(image, forKey: title as NSString)
        return image
    }
}
