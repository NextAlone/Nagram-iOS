import CoreGraphics
import CoreText
import Foundation

enum NagramSensitiveMediaBadge {
    static let size = CGSize(width: 49, height: 20)

    // Draw in Core Graphics coordinates so the visible glyphs share the capsule's center.
    static let image: CGImage? = {
        let scale = 3
        let bounds = CGRect(origin: .zero, size: size)
        guard let context = CGContext(data: nil, width: Int(size.width) * scale, height: Int(size.height) * scale, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, 11, nil) else {
            return nil
        }

        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.setFillColor(gray: 0.29, alpha: 1)
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: bounds.midY, cornerHeight: bounds.midY, transform: nil))
        context.fillPath()

        let text = NSAttributedString(string: "NSFW", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)
        ])
        let line = CTLineCreateWithAttributedString(text)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.textPosition = CGPoint(x: bounds.midX - ink.midX, y: bounds.midY - ink.midY)
        CTLineDraw(line, context)
        return context.makeImage()
    }()
}
