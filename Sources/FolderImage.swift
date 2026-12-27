import CoreGraphics
import SwiftUI

/// A folder's tile and small icons drawn once into a single picture, for jiggling. Live glass does not turn: it
/// swells to cover the turned shape, twice in each swing, so a folder seemed to shake twice as fast as the apps beside it.
enum FolderImage {
    private static let cache: NSCache<NSString, CGImage> = { let c = NSCache<NSString, CGImage>(); c.countLimit = 200; return c }()

    static func image(_ apps: [AppInfo?], size: CGFloat, scale: CGFloat) -> CGImage? {
        let key = "\(size)|\(scale)|\(apps.map { "\($0?.id ?? "")\($0?.icon == nil ? 0 : 1)" }.joined(separator: "|"))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let side = Int((size * scale).rounded())
        guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.scaleBy(x: CGFloat(side) / size, y: CGFloat(side) / size)
        c.interpolationQuality = .high
        let m = FolderTile(size: size), box = CGRect(x: (size - m.tile) / 2, y: (size - m.tile) / 2, width: m.tile, height: m.tile)
        func outline(_ inset: CGFloat) -> CGPath {
            RoundedRectangle(cornerRadius: m.radius - inset).path(in: box.insetBy(dx: inset, dy: inset)).cgPath
        }
        c.addPath(outline(0)); c.setFillColor(CGColor(srgbRed: 0.54, green: 0.56, blue: 0.6, alpha: 0.42)); c.fillPath()
        c.addPath(outline(0.5)); c.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.38)); c.setLineWidth(1); c.strokePath()
        for (i, app) in apps.prefix(9).enumerated() {
            guard let icon = app?.icon else { continue }
            let step = m.mini + m.gap
            c.draw(icon, in: CGRect(x: box.minX + m.pad + CGFloat(i % 3) * step, y: box.maxY - m.pad - m.mini - CGFloat(i / 3) * step, width: m.mini, height: m.mini))
        }
        guard let image = c.makeImage() else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

/// Measures of a closed folder, shared by its glass and its drawn form.
struct FolderTile {
    let size: CGFloat
    var tile: CGFloat { size * 0.82 }
    var pad: CGFloat { tile * 0.11 }
    var gap: CGFloat { tile * 0.05 }
    var mini: CGFloat { (tile - pad * 2 - gap * 2) / 3 }
    var radius: CGFloat { tile * 0.25 }
}
