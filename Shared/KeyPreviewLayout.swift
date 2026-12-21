import CoreGraphics
import Foundation

enum KeyPreviewLayout {
    static func frame(key: CGRect, bounds: CGRect, width: CGFloat) -> CGRect {
        let height: CGFloat = 58
        return CGRect(x: min(max(bounds.minX + 1, key.midX - width / 2), bounds.maxX - width - 1),
                      y: max(bounds.minY + 1, key.minY - height - 4), width: width, height: height)
    }
}
