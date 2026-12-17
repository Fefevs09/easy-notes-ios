import CoreGraphics
import Foundation

/// Lifecycle states of the radial quick-tools menu.
public enum RadialMenuPhase: Equatable {
    case idle
    case arming(origin: CGPoint, showingProgress: Bool)
    case openTracking(center: CGPoint, hoveredIndex: Int?)
    case openLatched(center: CGPoint, focusedIndex: Int?, ignoringNextMouseUp: Bool)

    public var isOpen: Bool {
        switch self {
        case .openTracking, .openLatched:
            return true
        case .idle, .arming:
            return false
        }
    }

    public var isArming: Bool {
        if case .arming = self { return true }
        return false
    }

    public var menuCenter: CGPoint? {
        switch self {
        case .openTracking(let center, _), .openLatched(let center, _, _):
            return center
        case .idle, .arming:
            return nil
        }
    }

    public var focusedIndex: Int? {
        switch self {
        case .openTracking(_, let hovered):
            return hovered
        case .openLatched(_, let focused, _):
            return focused
        case .idle, .arming:
            return nil
        }
    }
}

/// Preconditions evaluated on `leftMouseDown` before entering `arming`.
public struct RadialMenuArmingEligibility: Equatable {
    public let radialMenuEnabled: Bool
    public let isDrawingMode: Bool
    public let clickCount: Int
    public let hasModifiers: Bool
    public let hasActiveTextEditor: Bool
    public let isOverResizeHandle: Bool

    public init(
        radialMenuEnabled: Bool,
        isDrawingMode: Bool,
        clickCount: Int,
        hasModifiers: Bool,
        hasActiveTextEditor: Bool,
        isOverResizeHandle: Bool
    ) {
        self.radialMenuEnabled = radialMenuEnabled
        self.isDrawingMode = isDrawingMode
        self.clickCount = clickCount
        self.hasModifiers = hasModifiers
        self.hasActiveTextEditor = hasActiveTextEditor
        self.isOverResizeHandle = isOverResizeHandle
    }

    public var canArm: Bool {
        radialMenuEnabled
            && isDrawingMode
            && clickCount == 1
            && !hasModifiers
            && !hasActiveTextEditor
            && !isOverResizeHandle
    }
}

/// Keyboard inputs recognized by the radial menu.
public enum RadialMenuKey: Equatable {
    case right
    case down
    case left
    case up
    case confirm
    case escape
}

/// Side effects emitted deterministically by `RadialMenuStateMachine`.
public enum RadialMenuEffect: Equatable {
    case scheduleTimers(progressDelay: TimeInterval, holdDuration: TimeInterval)
    case cancelTimers
    case showProgressIndicator(origin: CGPoint)
    case hideProgressIndicator
    case cancelProvisionalCanvasAction
    case commitPendingProvisionalAction
    case discardPendingProvisionalAction
    case openMenu(center: CGPoint, focusedIndex: Int?)
    case presentNativeMenu(anchor: CGPoint)
    case updateFocus(index: Int?)
    case selectTool(index: Int)
    case closeMenu(animated: Bool)
    case restoreEditorFocus
    case consumeEvent
}

/// Pure, deterministic state machine for the radial quick-tools menu.
/// Contains no timers, AppKit views, or NSEvents so all transitions can be unit-tested synchronously.
public struct RadialMenuStateMachine {
    public let config: RadialMenuConfig
    public private(set) var phase: RadialMenuPhase = .idle

    public init(config: RadialMenuConfig = .default) {
        self.config = config
    }

    public mutating func handlePointerDown(
        viewportPoint: CGPoint,
        eligibility: RadialMenuArmingEligibility
    ) -> [RadialMenuEffect] {
        switch phase {
        case .idle:
            guard eligibility.canArm else { return [] }
            phase = .arming(origin: viewportPoint, showingProgress: false)
            return [.scheduleTimers(
                progressDelay: config.progressIndicatorDelay,
                holdDuration: config.holdDuration
            )]

        case .openLatched(let center, _, _):
            let hit = RadialMenuGeometry.hitTest(point: viewportPoint, center: center, config: config)
            phase = .idle
            switch hit {
            case .sector(let index):
                return [.consumeEvent, .selectTool(index: index), .closeMenu(animated: true), .restoreEditorFocus]
            case .center, .outside:
                return [.consumeEvent, .closeMenu(animated: false), .restoreEditorFocus]
            }

        case .arming:
            phase = .idle
            return [.cancelTimers, .hideProgressIndicator, .discardPendingProvisionalAction]

        case .openTracking:
            phase = .idle
            return [.cancelTimers, .closeMenu(animated: false), .restoreEditorFocus]
        }
    }

    public mutating func handlePointerDragged(viewportPoint: CGPoint) -> [RadialMenuEffect] {
        switch phase {
        case .idle:
            return []

        case .arming(let origin, _):
            if RadialMenuGeometry.isWithinTolerance(
                from: origin,
                to: viewportPoint,
                tolerance: config.movementTolerance
            ) {
                return []
            }
            phase = .idle
            return [.cancelTimers, .hideProgressIndicator, .commitPendingProvisionalAction]

        case .openTracking(let center, let previousHovered):
            let newHovered = sectorIndex(at: viewportPoint, center: center)
            phase = .openTracking(center: center, hoveredIndex: newHovered)
            if newHovered != previousHovered {
                return [.consumeEvent, .updateFocus(index: newHovered)]
            }
            return [.consumeEvent]

        case .openLatched(let center, let previousFocused, let ignoringNextMouseUp):
            let newFocused = sectorIndex(at: viewportPoint, center: center)
            phase = .openLatched(
                center: center,
                focusedIndex: newFocused,
                ignoringNextMouseUp: ignoringNextMouseUp
            )
            if newFocused != previousFocused {
                return [.consumeEvent, .updateFocus(index: newFocused)]
            }
            return [.consumeEvent]
        }
    }

    public mutating func handleTabletPoint(viewportPoint: CGPoint) -> [RadialMenuEffect] {
        switch phase {
        case .idle:
            return []

        case .arming(let origin, _):
            if RadialMenuGeometry.isWithinTolerance(
                from: origin,
                to: viewportPoint,
                tolerance: config.movementTolerance
            ) {
                return []
            }
            phase = .idle
            return [.cancelTimers, .hideProgressIndicator, .commitPendingProvisionalAction]

        case .openTracking, .openLatched:
            return [.consumeEvent]
        }
    }

    public mutating func handlePointerMoved(viewportPoint: CGPoint) -> [RadialMenuEffect] {
        guard case .openLatched(let center, let previousFocused, let ignoringNextMouseUp) = phase else {
            return []
        }
        let newFocused = sectorIndex(at: viewportPoint, center: center)
        phase = .openLatched(
            center: center,
            focusedIndex: newFocused,
            ignoringNextMouseUp: ignoringNextMouseUp
        )
        if newFocused != previousFocused {
            return [.updateFocus(index: newFocused)]
        }
        return []
    }

    public mutating func handlePointerUp(viewportPoint: CGPoint) -> [RadialMenuEffect] {
        switch phase {
        case .idle:
            return []

        case .arming:
            phase = .idle
            return [.cancelTimers, .hideProgressIndicator, .commitPendingProvisionalAction]

        case .openTracking(let center, _):
            let hit = RadialMenuGeometry.hitTest(point: viewportPoint, center: center, config: config)
            switch hit {
            case .sector(let index):
                phase = .idle
                return [.consumeEvent, .selectTool(index: index), .closeMenu(animated: true), .restoreEditorFocus]
            case .center:
                phase = .openLatched(center: center, focusedIndex: nil, ignoringNextMouseUp: false)
                return [.consumeEvent, .updateFocus(index: nil)]
            case .outside:
                phase = .idle
                return [.consumeEvent, .closeMenu(animated: false), .restoreEditorFocus]
            }

        case .openLatched(let center, let focusedIndex, let ignoringNextMouseUp):
            if ignoringNextMouseUp {
                phase = .openLatched(center: center, focusedIndex: focusedIndex, ignoringNextMouseUp: false)
            }
            return [.consumeEvent]
        }
    }

    public mutating func handleProgressTimerFired() -> [RadialMenuEffect] {
        guard case .arming(let origin, false) = phase else {
            return []
        }
        phase = .arming(origin: origin, showingProgress: true)
        return [.showProgressIndicator(origin: origin)]
    }

    public mutating func handleHoldTimerFired(
        viewportBounds: CGRect,
        textOverflowsCenter: Bool = false
    ) -> [RadialMenuEffect] {
        guard case .arming(let origin, _) = phase else {
            return []
        }

        let placement = RadialMenuGeometry.placement(
            for: origin,
            in: viewportBounds,
            config: config,
            textOverflowsCenter: textOverflowsCenter
        )

        switch placement {
        case .radial(let center, let wasClamped):
            if wasClamped {
                phase = .openLatched(center: center, focusedIndex: nil, ignoringNextMouseUp: true)
            } else {
                phase = .openTracking(center: center, hoveredIndex: nil)
            }
            return [
                .cancelTimers,
                .hideProgressIndicator,
                .cancelProvisionalCanvasAction,
                .openMenu(center: center, focusedIndex: nil),
            ]

        case .nativeMenuFallback(let anchor):
            phase = .idle
            return [
                .cancelTimers,
                .hideProgressIndicator,
                .cancelProvisionalCanvasAction,
                .presentNativeMenu(anchor: anchor),
            ]
        }
    }

    public mutating func handleOpenFromMenu(
        anchor: CGPoint,
        viewportBounds: CGRect,
        activeToolIndex: Int,
        textOverflowsCenter: Bool = false
    ) -> [RadialMenuEffect] {
        var effects: [RadialMenuEffect] = [.cancelTimers, .hideProgressIndicator]
        if phase.isArming {
            effects.append(.cancelProvisionalCanvasAction)
        }

        let placement = RadialMenuGeometry.placement(
            for: anchor,
            in: viewportBounds,
            config: config,
            textOverflowsCenter: textOverflowsCenter
        )

        switch placement {
        case .radial(let center, _):
            let count = max(1, config.items.count)
            let clampedIndex = ((activeToolIndex % count) + count) % count
            phase = .openLatched(center: center, focusedIndex: clampedIndex, ignoringNextMouseUp: false)
            effects.append(.openMenu(center: center, focusedIndex: clampedIndex))
            return effects

        case .nativeMenuFallback(let fallbackAnchor):
            phase = .idle
            effects.append(.presentNativeMenu(anchor: fallbackAnchor))
            return effects
        }
    }

    public mutating func handleKey(
        _ key: RadialMenuKey,
        activeToolIndex: Int
    ) -> [RadialMenuEffect] {
        switch phase {
        case .idle:
            return []

        case .arming:
            guard key == .escape else { return [] }
            phase = .idle
            return [.cancelTimers, .hideProgressIndicator, .consumeEvent, .cancelProvisionalCanvasAction]

        case .openTracking:
            switch key {
            case .escape:
                phase = .idle
                return [.cancelTimers, .hideProgressIndicator, .consumeEvent, .closeMenu(animated: false), .restoreEditorFocus]
            case .right, .down, .left, .up, .confirm:
                return [.consumeEvent]
            }

        case .openLatched(let center, let focusedIndex, let ignoringNextMouseUp):
            switch key {
            case .escape:
                phase = .idle
                return [.cancelTimers, .hideProgressIndicator, .consumeEvent, .closeMenu(animated: false), .restoreEditorFocus]

            case .right, .down:
                let next = RadialMenuGeometry.nextSectorIndex(
                    from: focusedIndex,
                    clockwise: true,
                    count: config.items.count,
                    fallbackIndex: activeToolIndex
                )
                phase = .openLatched(
                    center: center,
                    focusedIndex: next,
                    ignoringNextMouseUp: ignoringNextMouseUp
                )
                return [.consumeEvent, .updateFocus(index: next)]

            case .left, .up:
                let next = RadialMenuGeometry.nextSectorIndex(
                    from: focusedIndex,
                    clockwise: false,
                    count: config.items.count,
                    fallbackIndex: activeToolIndex
                )
                phase = .openLatched(
                    center: center,
                    focusedIndex: next,
                    ignoringNextMouseUp: ignoringNextMouseUp
                )
                return [.consumeEvent, .updateFocus(index: next)]

            case .confirm:
                phase = .idle
                if let focusedIndex {
                    return [.consumeEvent, .selectTool(index: focusedIndex), .closeMenu(animated: true), .restoreEditorFocus]
                }
                return [.consumeEvent, .closeMenu(animated: false), .restoreEditorFocus]
            }
        }
    }

    public mutating func handleGlobalCancel(restoreFocus: Bool = false) -> [RadialMenuEffect] {
        switch phase {
        case .idle:
            return []

        case .arming:
            phase = .idle
            return [.cancelTimers, .hideProgressIndicator, .cancelProvisionalCanvasAction]

        case .openTracking, .openLatched:
            phase = .idle
            var effects: [RadialMenuEffect] = [.cancelTimers, .hideProgressIndicator, .closeMenu(animated: false)]
            if restoreFocus {
                effects.append(.restoreEditorFocus)
            }
            return effects
        }
    }

    private func sectorIndex(at point: CGPoint, center: CGPoint) -> Int? {
        if case .sector(let index) = RadialMenuGeometry.hitTest(point: point, center: center, config: config) {
            return index
        }
        return nil
    }
}
