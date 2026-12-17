import CoreGraphics
import Foundation

/// A single fixed slot in the radial quick-tools menu.
public struct RadialMenuItem: Equatable, Identifiable {
    public let index: Int
    public let tool: ToolType
    public let title: String
    public let symbolName: String

    public var id: Int { index }

    public init(index: Int, tool: ToolType, title: String, symbolName: String) {
        self.index = index
        self.tool = tool
        self.title = title
        self.symbolName = symbolName
    }
}

/// Configuration for the radial quick-tools menu geometry, timing, and fixed catalog.
public struct RadialMenuConfig: Equatable {
    public var progressIndicatorDelay: TimeInterval
    public var holdDuration: TimeInterval
    public var movementTolerance: CGFloat
    public var innerDeadzoneRadius: CGFloat
    public var outerRadius: CGFloat
    public var iconRadius: CGFloat
    public var viewportEdgeInset: CGFloat
    public var progressIndicatorDiameter: CGFloat
    public var openAnimationDuration: TimeInterval
    public var closeAnimationDuration: TimeInterval
    public var items: [RadialMenuItem]

    /// Fixed 8-tool catalog ordered clockwise from North (0) to North-West (7).
    public static let defaultItems: [RadialMenuItem] = [
        RadialMenuItem(index: 0, tool: .fountainPen, title: ToolType.fountainPen.rawValue, symbolName: "pencil.tip"),
        RadialMenuItem(index: 1, tool: .calligraphy, title: ToolType.calligraphy.rawValue, symbolName: "paintbrush.pointed"),
        RadialMenuItem(index: 2, tool: .pencil, title: ToolType.pencil.rawValue, symbolName: "pencil"),
        RadialMenuItem(index: 3, tool: .highlighter, title: ToolType.highlighter.rawValue, symbolName: "highlighter"),
        RadialMenuItem(index: 4, tool: .eraser, title: ToolType.eraser.rawValue, symbolName: "eraser"),
        RadialMenuItem(index: 5, tool: .shape, title: ToolType.shape.rawValue, symbolName: "square.on.circle"),
        RadialMenuItem(index: 6, tool: .textBox, title: ToolType.textBox.rawValue, symbolName: "textformat"),
        RadialMenuItem(index: 7, tool: .select, title: ToolType.select.rawValue, symbolName: "cursorarrow"),
    ]

    public static let `default` = RadialMenuConfig()

    public init(
        progressIndicatorDelay: TimeInterval = 0.18,
        holdDuration: TimeInterval = 0.42,
        movementTolerance: CGFloat = 5.0,
        innerDeadzoneRadius: CGFloat = 45.0,
        outerRadius: CGFloat = 108.0,
        iconRadius: CGFloat = 77.0,
        viewportEdgeInset: CGFloat = 8.0,
        progressIndicatorDiameter: CGFloat = 16.0,
        openAnimationDuration: TimeInterval = 0.10,
        closeAnimationDuration: TimeInterval = 0.08,
        items: [RadialMenuItem] = RadialMenuConfig.defaultItems
    ) {
        self.progressIndicatorDelay = progressIndicatorDelay
        self.holdDuration = holdDuration
        self.movementTolerance = movementTolerance
        self.innerDeadzoneRadius = innerDeadzoneRadius
        self.outerRadius = outerRadius
        self.iconRadius = iconRadius
        self.viewportEdgeInset = viewportEdgeInset
        self.progressIndicatorDiameter = progressIndicatorDiameter
        self.openAnimationDuration = openAnimationDuration
        self.closeAnimationDuration = closeAnimationDuration
        self.items = items
    }

    /// Minimum width and height needed to show the radial ring with its edge inset (232 pt).
    public var minimumViewportSide: CGFloat {
        2 * (outerRadius + viewportEdgeInset)
    }

    public func index(for tool: ToolType) -> Int {
        items.first(where: { $0.tool == tool })?.index ?? 0
    }

    public func item(at index: Int) -> RadialMenuItem? {
        guard items.indices.contains(index) else { return nil }
        return items[index]
    }
}

/// Result of hit-testing a viewport point against an open radial menu.
public enum RadialMenuHitZone: Equatable {
    case center
    case sector(Int)
    case outside
}

/// Placement decision for opening the quick-tools menu in a given viewport.
public enum RadialMenuPlacement: Equatable {
    case radial(center: CGPoint, wasClamped: Bool)
    case nativeMenuFallback(anchor: CGPoint)
}

/// Pure geometric calculations for the radial menu in flipped viewport coordinates
/// (origin top-left, +X East/Right, +Y South/Down, -Y North/Up).
public enum RadialMenuGeometry {
    /// Decides whether the radial ring fits inside `viewportBounds` (and its center text
    /// fits within two lines) or must fall back to a native `NSMenu`.
    public static func placement(
        for origin: CGPoint,
        in viewportBounds: CGRect,
        config: RadialMenuConfig = .default,
        textOverflowsCenter: Bool = false
    ) -> RadialMenuPlacement {
        let minSide = config.minimumViewportSide
        let finiteBounds = viewportBounds.origin.x.isFinite
            && viewportBounds.origin.y.isFinite
            && viewportBounds.size.width.isFinite
            && viewportBounds.size.height.isFinite

        guard finiteBounds,
              !textOverflowsCenter,
              viewportBounds.width >= minSide,
              viewportBounds.height >= minSide else {
            let clampedAnchor = CGPoint(
                x: min(max(origin.x, viewportBounds.minX), viewportBounds.maxX),
                y: min(max(origin.y, viewportBounds.minY), viewportBounds.maxY)
            )
            return .nativeMenuFallback(anchor: clampedAnchor)
        }

        let requiredMargin = config.outerRadius + config.viewportEdgeInset
        let minX = viewportBounds.minX + requiredMargin
        let maxX = viewportBounds.maxX - requiredMargin
        let minY = viewportBounds.minY + requiredMargin
        let maxY = viewportBounds.maxY - requiredMargin

        let clamped = CGPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
        let wasClamped = hypot(clamped.x - origin.x, clamped.y - origin.y) > 0.001
        return .radial(center: clamped, wasClamped: wasClamped)
    }

    /// Classifies `point` relative to `center` in flipped viewport coordinates.
    /// Sector 0 is centered on North (up, -Y) and indices increase clockwise (N -> NO).
    public static func hitTest(
        point: CGPoint,
        center: CGPoint,
        config: RadialMenuConfig = .default
    ) -> RadialMenuHitZone {
        let dx = point.x - center.x
        let dy = point.y - center.y
        let distance = hypot(dx, dy)

        if distance <= config.innerDeadzoneRadius {
            return .center
        }
        if distance > config.outerRadius {
            return .outside
        }

        let sectorCount = max(1, config.items.count)
        let sectorWidth = (2.0 * CGFloat.pi) / CGFloat(sectorCount)
        // Clockwise angle from North (0, -1) in flipped (+Y down) coordinates.
        var clockwiseFromNorth = atan2(dx, -dy)
        if clockwiseFromNorth < 0 {
            clockwiseFromNorth += 2.0 * .pi
        }
        let shifted = (clockwiseFromNorth + sectorWidth / 2.0)
            .truncatingRemainder(dividingBy: 2.0 * .pi)
        let index = Int(floor(shifted / sectorWidth)) % sectorCount
        return .sector(index)
    }

    /// Returns whether `point` stayed within the press-and-hold movement tolerance of `origin`.
    public static func isWithinTolerance(
        from origin: CGPoint,
        to point: CGPoint,
        tolerance: CGFloat = RadialMenuConfig.default.movementTolerance
    ) -> Bool {
        hypot(point.x - origin.x, point.y - origin.y) <= tolerance
    }

    /// Standard CoreGraphics angle (radians in flipped coordinates where 0 is East, -pi/2 is North)
    /// for the center of sector `index`.
    public static func sectorCenterAngle(for index: Int, count: Int = 8) -> CGFloat {
        let sectorWidth = (2.0 * CGFloat.pi) / CGFloat(max(1, count))
        return -.pi / 2.0 + CGFloat(index) * sectorWidth
    }

    /// Start and end CoreGraphics angles (in flipped coordinates, sweeping clockwise on screen)
    /// for sector `index`.
    public static func sectorAngles(for index: Int, count: Int = 8) -> (start: CGFloat, end: CGFloat) {
        let sectorWidth = (2.0 * CGFloat.pi) / CGFloat(max(1, count))
        let mid = sectorCenterAngle(for: index, count: count)
        return (start: mid - sectorWidth / 2.0, end: mid + sectorWidth / 2.0)
    }

    /// Center position of the icon for sector `index` at `config.iconRadius` (77 pt).
    public static func iconCenter(
        for index: Int,
        center: CGPoint,
        config: RadialMenuConfig = .default
    ) -> CGPoint {
        let angle = sectorCenterAngle(for: index, count: config.items.count)
        return CGPoint(
            x: center.x + cos(angle) * config.iconRadius,
            y: center.y + sin(angle) * config.iconRadius
        )
    }

    /// Circularly advances a sector index clockwise or counter-clockwise.
    public static func nextSectorIndex(
        from current: Int?,
        clockwise: Bool,
        count: Int = 8,
        fallbackIndex: Int = 0
    ) -> Int {
        let safeCount = max(1, count)
        guard let current else {
            return ((fallbackIndex % safeCount) + safeCount) % safeCount
        }
        let delta = clockwise ? 1 : -1
        return ((current + delta) % safeCount + safeCount) % safeCount
    }
}
