import CoreGraphics

// How far a bar flush with its screen's top moves for a menu bar sliding in:
// the part of the menu bar across that screen's top that's showing. In screen
// (top-left) coordinates.
public enum MenuBarFollow {
    public static func drop(menuBars: [CGRect], screenTop: CGFloat, minX: CGFloat, maxX: CGFloat) -> CGFloat {
        guard let bar = menuBars.first(where: { $0.minX < maxX && $0.maxX > minX && abs($0.minY - screenTop) <= $0.height + 1 })
        else { return 0 }
        return min(max(bar.maxY - screenTop, 0), bar.height)
    }
}
