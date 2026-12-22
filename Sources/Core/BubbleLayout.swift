import CoreGraphics

/// Where the double-tap bubble sits: above the finger (below it near the top edge),
/// always fully on screen.
enum BubbleLayout {
    static let size = CGSize(width: 292, height: 78)
    static let margin: CGFloat = 12
    static let lift: CGFloat = 40

    static func centre(tap: CGPoint, in bounds: CGRect) -> CGPoint {
        let half = CGSize(width: size.width / 2, height: size.height / 2)
        var y = tap.y < 120 ? tap.y + lift + half.height : tap.y - lift - half.height
        let x = min(max(tap.x, bounds.minX + margin + half.width), bounds.maxX - margin - half.width)
        y = min(max(y, bounds.minY + margin + half.height), bounds.maxY - margin - half.height)
        return CGPoint(x: x, y: y)
    }
}
