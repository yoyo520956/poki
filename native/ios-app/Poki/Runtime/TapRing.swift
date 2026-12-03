import UIKit

/// The ring the owner's screenshot (GET /screenshot/owner) marks at the agent's last tap, so the
/// owner sees where it landed. The agent's own /screenshot stays clean: the ring is drawn on a
/// copy, only for the owner's read.
enum TapRing {
    /// The ring's diameter in screen points, as the owner sees it on the picture.
    static let ringDiameter: CGFloat = 28

    /// Draws the ring at `last`'s point onto the PNG in `png`, moving the point from the screen it
    /// was read on (its viewport, in pixels) onto the picture, and replaces `png` with the marked
    /// picture. Nil: no tap to mark yet, or the point does not land on this picture.
    static func mark(png: inout Data, last: (point: CGPoint, viewport: CGRect, bounds: CGSize, at: TimeInterval)?) -> Data? {
        guard let last, last.viewport.size.width > 0, last.viewport.size.height > 0,
              let image = UIImage(data: png), let cg = image.cgImage else { return nil }
        // The picture shows the viewport: its pixels per screen point, the point's pixels in it.
        let scale = CGFloat(cg.width) / CGFloat(last.viewport.size.width)
        let cx = (last.point.x - last.viewport.minX) * scale
        let cy = (last.point.y - last.viewport.minY) * scale
        let radius = ringDiameter * scale / 2
        // A tap on another screen or an older read is not on this picture: no ring.
        guard cx >= 0, cy >= 0, cx <= CGFloat(cg.width), cy <= CGFloat(cg.height) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let marked = UIGraphicsImageRenderer(size: CGSize(width: cg.width, height: cg.height), format: format).pngData() { context in
            let core = context.cgContext
            core.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            let ring = CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)
            core.addEllipse(in: ring)
            core.setFillColor(UIColor.white.withAlphaComponent(0.35).cgColor)
            core.fillPath()
            core.addEllipse(in: ring)
            core.setStrokeColor(UIColor.white.cgColor)
            core.setLineWidth(max(2, radius / 4))
            core.strokePath()
        }
        png = marked
        return marked
    }
}
