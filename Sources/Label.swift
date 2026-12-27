import AppKit
import SwiftUI

/// App names drawn once, shadow included. Live shadows on every name had to be recomputed by the system for
/// each frame of a page swipe, which held the screen at about a third of its refresh rate.
enum LabelImage {
    private static let cache: NSCache<NSString, CGImage> = { let c = NSCache<NSString, CGImage>(); c.countLimit = 1500; return c }()
    static let height: CGFloat = 30, margin: CGFloat = 12

    static func image(_ text: String, maxWidth: CGFloat, scale: CGFloat) -> CGImage? {
        let key = "\(Int(maxWidth))|\(scale)|\(text)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail; style.alignment = .center
        func attributes(_ shadow: NSShadow?) -> [NSAttributedString.Key: Any] {
            var a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white, .paragraphStyle: style]
            a[.shadow] = shadow
            return a
        }
        func shadow(_ alpha: CGFloat, _ blur: CGFloat, _ y: CGFloat) -> NSShadow {
            let s = NSShadow(); s.shadowColor = .black.withAlphaComponent(alpha); s.shadowBlurRadius = blur; s.shadowOffset = NSSize(width: 0, height: y); return s
        }
        let size = (text as NSString).size(withAttributes: attributes(nil))
        let w = min(ceil(size.width) + 2, maxWidth) + margin * 2
        guard let c = CGContext(data: nil, width: Int(w * scale), height: Int(height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        let r = NSRect(x: margin, y: (height - ceil(size.height)) / 2, width: w - margin * 2, height: ceil(size.height))
        for s in [shadow(0.5, 10, 0), shadow(0.75, 3, -0.5)] { (text as NSString).draw(with: r, options: .usesLineFragmentOrigin, attributes: attributes(s)) }
        NSGraphicsContext.restoreGraphicsState()
        guard let image = c.makeImage() else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

struct NameLabel: View {
    let text: String
    let maxWidth: CGFloat
    @Environment(\.displayScale) private var scale
    var body: some View {
        if !text.isEmpty, let i = LabelImage.image(text, maxWidth: maxWidth, scale: max(scale, 1)) {
            // The margin only holds the shadow, so it takes no room in the layout.
            Image(decorative: i, scale: max(scale, 1)).padding(.horizontal, -LabelImage.margin).padding(.vertical, -6)
        }
    }
}
