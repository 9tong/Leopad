import AppKit

/// The app icon's fan, simplified to one colour for the menu bar.
enum MenuGlyph {
    static func image() -> NSImage {
        let image = NSImage(size: NSSize(width: 21, height: 18), flipped: false) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            let pivot = CGPoint(x: 10.5, y: 3.4), width: CGFloat = 4.3, length: CGFloat = 13.6
            for i in 0..<5 {
                let petal = CGPath(roundedRect: CGRect(x: -width / 2, y: -width / 2 + 0.6, width: width, height: length),
                                   cornerWidth: width / 2, cornerHeight: width / 2, transform: nil)
                c.saveGState()
                c.translateBy(x: pivot.x, y: pivot.y)
                c.rotate(by: CGFloat(2 - i) * 25 * .pi / 180)
                // Cut a thin gap out of the petal behind, so the blades read separately at this size.
                c.setBlendMode(.clear)
                c.addPath(petal); c.setLineWidth(1.9); c.strokePath()
                c.addPath(petal); c.fillPath()
                c.setBlendMode(.normal)
                c.setFillColor(NSColor.black.cgColor)
                c.addPath(petal); c.fillPath()
                c.restoreGState()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Leopad"
        return image
    }
}
