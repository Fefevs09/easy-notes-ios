import AppKit
import Foundation
import QuartzCore

/// Protocol implemented by the active drawing canvas so `RadialMenuController` can
/// cancel or commit provisional pointer actions without mutating Core Data on hold.
@MainActor
protocol RadialMenuCanvasDelegate: AnyObject {
    func radialMenuCancelProvisionalAction()
    func radialMenuCommitPendingProvisionalAction()
    func radialMenuDiscardPendingProvisionalAction()
}

/// Accessibility proxy representing one of the 8 radial menu tool slices.
final class RadialMenuSectorAccessibilityElement: NSAccessibilityElement {
    let item: RadialMenuItem
    weak var ownerView: RadialMenuOverlayView?

    init(item: RadialMenuItem, ownerView: RadialMenuOverlayView) {
        self.item = item
        self.ownerView = ownerView
        super.init()
        setAccessibilityParent(ownerView)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(item.title)
    }

    override func accessibilityFrame() -> NSRect {
        guard let ownerView, let center = ownerView.menuCenter else { return .zero }
        let iconPos = RadialMenuGeometry.iconCenter(for: item.index, center: center, config: ownerView.config)
        let localRect = NSRect(x: iconPos.x - 24, y: iconPos.y - 24, width: 48, height: 48)
        let windowRect = ownerView.convert(localRect, to: nil)
        return ownerView.window?.convertToScreen(windowRect) ?? windowRect
    }

    override func isAccessibilitySelected() -> Bool {
        ownerView?.activeTool == item.tool
    }

    override func accessibilityValue() -> Any? {
        ownerView?.activeTool == item.tool ? "selecionado" : nil
    }

    override func accessibilityPerformPress() -> Bool {
        ownerView?.controller?.selectToolFromAccessibility(index: item.index)
        return true
    }
}

/// Viewport-anchored overlay view hosted directly on `NSPDFAnnotationView`.
/// Uses flipped coordinates (`isFlipped = true`) and keeps constant screen dimensions
/// regardless of the PDF zoom factor.
final class RadialMenuOverlayView: NSView {
    let config: RadialMenuConfig
    weak var controller: RadialMenuController?

    private(set) var menuCenter: CGPoint?
    private(set) var focusedIndex: Int?
    private(set) var activeTool: ToolType = .fountainPen

    private(set) var progressOrigin: CGPoint?
    private(set) var progressFraction: CGFloat = 0

    var shouldReduceMotion: Bool {
        controller?.effectiveReduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    var shouldIncreaseContrast: Bool {
        controller?.effectiveIncreaseContrast ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    var resolvedCenterFont: NSFont {
        if let override = controller?.centerFontOverride {
            return override
        }
        let bodySize = NSFont.preferredFont(forTextStyle: .body).pointSize
        let scaledSize = max(13.0, 13.0 * (bodySize / 13.0))
        return NSFont.systemFont(ofSize: scaledSize, weight: .semibold)
    }

    private var animationGeneration: UInt64 = 0
    private var sectorAccessibilityElements: [RadialMenuSectorAccessibilityElement] = []

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { controller?.isOpen == true }

    override func resignFirstResponder() -> Bool {
        if controller?.isOpen == true {
            controller?.cancelGlobal(restoreFocus: false)
        }
        return super.resignFirstResponder()
    }

    init(config: RadialMenuConfig = .default) {
        self.config = config
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        autoresizingMask = [.width, .height]
        isHidden = true
        setAccessibilityRole(.menu)
        setAccessibilityLabel("Ferramentas rápidas")
        rebuildAccessibilityChildren()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Presentation State

    func showProgressIndicator(at origin: CGPoint, progress: CGFloat) {
        progressOrigin = origin
        progressFraction = min(max(progress, 0), 1)
        isHidden = false
        alphaValue = 1.0
        needsDisplay = true
    }

    func updateProgress(_ progress: CGFloat) {
        guard progressOrigin != nil else { return }
        progressFraction = min(max(progress, 0), 1)
        needsDisplay = true
    }

    func hideProgressIndicator() {
        guard progressOrigin != nil else { return }
        progressOrigin = nil
        progressFraction = 0
        if menuCenter == nil {
            isHidden = true
        }
        needsDisplay = true
    }

    func openMenu(at center: CGPoint, activeTool: ToolType, focusedIndex: Int?) {
        animationGeneration &+= 1
        progressOrigin = nil
        progressFraction = 0
        self.menuCenter = center
        self.activeTool = activeTool
        self.focusedIndex = focusedIndex
        isHidden = false
        needsDisplay = true

        if shouldReduceMotion || config.openAnimationDuration <= 0 {
            layer?.removeAllAnimations()
            alphaValue = 1.0
        } else {
            layer?.removeAllAnimations()
            alphaValue = 0.0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = config.openAnimationDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().alphaValue = 1.0
            }
        }
    }

    func updateFocus(index: Int?, activeTool: ToolType) {
        self.focusedIndex = index
        self.activeTool = activeTool
        needsDisplay = true
    }

    func closeMenu(animated: Bool) {
        animationGeneration &+= 1
        let expectedGeneration = animationGeneration
        focusedIndex = nil

        guard animated, !shouldReduceMotion, config.closeAnimationDuration > 0, menuCenter != nil else {
            layer?.removeAllAnimations()
            menuCenter = nil
            alphaValue = 1.0
            if progressOrigin == nil {
                isHidden = true
            }
            needsDisplay = true
            return
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = config.closeAnimationDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            self.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.animationGeneration == expectedGeneration else { return }
                self.menuCenter = nil
                self.alphaValue = 1.0
                if self.progressOrigin == nil {
                    self.isHidden = true
                }
                self.needsDisplay = true
            }
        })
    }

    // MARK: - Event Handling

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard controller?.isOpen == true else { return nil }
        return bounds.contains(point) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        let options: NSTrackingArea.Options = [.activeInActiveApp, .inVisibleRect, .mouseMoved]
        addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil))
    }

    override func mouseDown(with event: NSEvent) {
        if controller?.handleOverlayMouseDown(with: event) == true {
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if controller?.handleOverlayMouseDragged(with: event) == true {
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if controller?.handleOverlayMouseUp(with: event) == true {
            return
        }
        super.mouseUp(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        controller?.handleMouseMoved(with: event)
        if controller?.isOpen == true {
            NSCursor.arrow.set()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if controller?.isActive == true {
            controller?.cancelGlobal(restoreFocus: true)
            return
        }
        super.rightMouseDown(with: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        if controller?.isActive == true {
            controller?.cancelGlobal(restoreFocus: true)
            return
        }
        super.otherMouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if controller?.handleKeyDown(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if controller?.isActive == true {
            controller?.cancelGlobal(restoreFocus: true)
        }
    }

    // MARK: - Accessibility

    private func rebuildAccessibilityChildren() {
        sectorAccessibilityElements = config.items.map {
            RadialMenuSectorAccessibilityElement(item: $0, ownerView: self)
        }
    }

    override func isAccessibilityElement() -> Bool {
        false
    }

    override func accessibilityChildren() -> [Any]? {
        guard controller?.isOpen == true else { return [] }
        return sectorAccessibilityElements
    }

    func accessibilityElement(forSector index: Int) -> RadialMenuSectorAccessibilityElement? {
        guard sectorAccessibilityElements.indices.contains(index) else { return nil }
        return sectorAccessibilityElements[index]
    }

    // MARK: - Center Text Overflow Check

    static let centerTextMaxWidth: CGFloat = 74.0

    static func centerLabelsFitInTwoLines(
        items: [RadialMenuItem],
        font: NSFont,
        maxWidth: CGFloat = centerTextMaxWidth
    ) -> Bool {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: paragraph,
        ]

        let candidates = ["Escolher"] + items.map(\.title)
        for text in candidates {
            if !fitsInTwoLines(text, attributes: attributes, maxWidth: maxWidth) {
                return false
            }
        }
        return true
    }

    private static func fitsInTwoLines(
        _ text: String,
        attributes: [NSAttributedString.Key: Any],
        maxWidth: CGFloat
    ) -> Bool {
        let storage = NSTextStorage(string: text, attributes: attributes)
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: maxWidth, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: container)

        var lineCount = 0
        var glyphIndex = 0
        let totalGlyphs = layoutManager.numberOfGlyphs
        while glyphIndex < totalGlyphs {
            var lineRange = NSRange(location: 0, length: 0)
            let usedRect = layoutManager.lineFragmentUsedRect(forGlyphAt: glyphIndex, effectiveRange: &lineRange)
            if usedRect.width > maxWidth + 0.5 {
                return false
            }
            lineCount += 1
            if lineCount > 2 {
                return false
            }
            glyphIndex = NSMaxRange(lineRange)
        }

        let used = layoutManager.usedRect(for: container)
        // Must also fit vertically inside the 90 pt center disk with comfortable margin.
        return used.height <= 56.0
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let cg = NSGraphicsContext.current?.cgContext else { return }

        effectiveAppearance.performAsCurrentDrawingAppearance {
            if let center = menuCenter {
                drawRadialMenu(at: center, in: cg)
            } else if let origin = progressOrigin {
                drawProgressIndicator(at: origin, in: cg)
            }
        }
    }

    private func drawProgressIndicator(at origin: CGPoint, in cg: CGContext) {
        let radius = config.progressIndicatorDiameter / 2.0
        let focusColor = shouldIncreaseContrast ? PixelTheme.nsInk : PixelTheme.nsAccentDeep
        let trackColor = PixelTheme.nsBorderStrong.withAlphaComponent(0.65)

        cg.saveGState()
        cg.setLineWidth(2.0)
        cg.setLineCap(.round)

        // Subtle base ring.
        cg.setStrokeColor(trackColor.cgColor)
        cg.addArc(center: origin, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
        cg.strokePath()

        // Progress arc (static full/three-quarter ring under Reduce Motion).
        cg.setStrokeColor(focusColor.cgColor)
        let sweep: CGFloat = shouldReduceMotion ? (2 * .pi) : (2 * .pi * max(0.08, progressFraction))
        let startAngle = -CGFloat.pi / 2.0
        cg.addArc(center: origin, radius: radius, startAngle: startAngle, endAngle: startAngle + sweep, clockwise: false)
        cg.strokePath()
        cg.restoreGState()
    }

    private func drawRadialMenu(at center: CGPoint, in cg: CGContext) {
        let outerR = config.outerRadius
        let innerR = config.innerDeadzoneRadius
        let count = config.items.count
        let paperColor = PixelTheme.nsPaper
        let borderColor = PixelTheme.nsBorderStrong
        let inkColor = PixelTheme.nsInk
        let mutedColor = shouldIncreaseContrast ? PixelTheme.nsInk : PixelTheme.nsMuted
        let accentSoft = PixelTheme.nsAccentSoft
        let accentDeep = PixelTheme.nsAccentDeep
        let focusStrokeColor = shouldIncreaseContrast ? inkColor : accentDeep

        let outerRect = CGRect(
            x: center.x - outerR,
            y: center.y - outerR,
            width: outerR * 2,
            height: outerR * 2
        )

        // 1. Opaque paper base with soft downward shadow (black 8%, radius 10 pt, y offset 4 pt down).
        cg.saveGState()
        cg.setShadow(
            offset: CGSize(width: 0, height: -4),
            blur: 10,
            color: NSColor.black.withAlphaComponent(0.08).cgColor
        )
        cg.setFillColor(paperColor.cgColor)
        cg.fillEllipse(in: outerRect)
        cg.restoreGState()

        // 2. Active & focused sector fills.
        for item in config.items {
            let isActive = item.tool == activeTool
            let isFocused = focusedIndex == item.index
            guard isActive || isFocused else { continue }

            let wedge = sectorWedgePath(index: item.index, center: center, count: count)
            cg.saveGState()
            cg.addPath(wedge)
            cg.setFillColor(accentSoft.cgColor)
            cg.fillPath()
            cg.restoreGState()
        }

        // 3. Radial dividers (1 pt borderStrong).
        cg.saveGState()
        cg.setStrokeColor(borderColor.cgColor)
        cg.setLineWidth(1.0)
        for index in 0..<count {
            let boundaryAngle = RadialMenuGeometry.sectorAngles(for: index, count: count).start
            let p1 = CGPoint(x: center.x + cos(boundaryAngle) * innerR, y: center.y + sin(boundaryAngle) * innerR)
            let p2 = CGPoint(x: center.x + cos(boundaryAngle) * outerR, y: center.y + sin(boundaryAngle) * outerR)
            cg.move(to: p1)
            cg.addLine(to: p2)
        }
        cg.strokePath()
        cg.restoreGState()

        // 4. Outer border (1 pt borderStrong).
        cg.saveGState()
        cg.setStrokeColor(borderColor.cgColor)
        cg.setLineWidth(1.0)
        cg.strokeEllipse(in: outerRect.insetBy(dx: 0.5, dy: 0.5))
        cg.restoreGState()

        // 5. Inner neutral disk (90 pt diameter, opaque paper + 1 pt borderStrong).
        let innerRect = CGRect(
            x: center.x - innerR,
            y: center.y - innerR,
            width: innerR * 2,
            height: innerR * 2
        )
        cg.saveGState()
        cg.setFillColor(paperColor.cgColor)
        cg.fillEllipse(in: innerRect)
        cg.setStrokeColor(borderColor.cgColor)
        cg.setLineWidth(1.0)
        cg.strokeEllipse(in: innerRect)
        cg.restoreGState()

        // 6. Focused sector 2 pt inner outline (accentDeep, or ink with Increase Contrast).
        if let focusedIndex, config.items.indices.contains(focusedIndex) {
            let wedge = sectorWedgePath(index: focusedIndex, center: center, count: count)
            cg.saveGState()
            cg.addPath(wedge)
            cg.clip()
            cg.addPath(wedge)
            cg.setStrokeColor(focusStrokeColor.cgColor)
            cg.setLineWidth(4.0) // Clipped to interior = crisp 2 pt inner stroke
            cg.setLineJoin(.miter)
            cg.strokePath()
            cg.restoreGState()
        }

        // 7. Sector icons (20 pt in ink) + active tool checkmark (accentDeep / ink).
        let iconConfig = NSImage.SymbolConfiguration(pointSize: 20, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [inkColor]))
        let checkConfig = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [focusStrokeColor]))
        let checkImage = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(checkConfig)

        for item in config.items {
            let pos = RadialMenuGeometry.iconCenter(for: item.index, center: center, config: config)
            if let symbol = NSImage(systemSymbolName: item.symbolName, accessibilityDescription: item.title)?
                .withSymbolConfiguration(iconConfig) {
                let drawSize = fittedSymbolSize(symbol.size, maxExtent: 22.0)
                let drawRect = NSRect(
                    x: pos.x - drawSize.width / 2.0,
                    y: pos.y - drawSize.height / 2.0,
                    width: drawSize.width,
                    height: drawSize.height
                )
                symbol.draw(in: drawRect)
            }

            if item.tool == activeTool, let checkImage {
                let checkPos = CGPoint(x: pos.x + 13.0, y: pos.y - 11.0)
                let checkSize = fittedSymbolSize(checkImage.size, maxExtent: 10.5)
                let checkRect = NSRect(
                    x: checkPos.x - checkSize.width / 2.0,
                    y: checkPos.y - checkSize.height / 2.0,
                    width: checkSize.width,
                    height: checkSize.height
                )
                checkImage.draw(in: checkRect)
            }
        }

        // 8. Center label ("Escolher" or focused tool name, 13 pt semibold, up to 2 lines).
        let labelText: String
        let labelColor: NSColor
        if let focusedIndex, let item = config.item(at: focusedIndex) {
            labelText = item.title
            labelColor = inkColor
        } else {
            labelText = "Escolher"
            labelColor = PixelTheme.nsInkSecondary
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [
            .font: resolvedCenterFont,
            .foregroundColor: labelColor,
            .paragraphStyle: paragraph,
        ]
        let attributed = NSAttributedString(string: labelText, attributes: attributes)
        let maxBoxWidth = Self.centerTextMaxWidth
        let bounding = attributed.boundingRect(
            with: NSSize(width: maxBoxWidth, height: 52.0),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let textHeight = ceil(bounding.height)
        let textRect = NSRect(
            x: center.x - maxBoxWidth / 2.0,
            y: center.y - textHeight / 2.0,
            width: maxBoxWidth,
            height: textHeight + 2.0
        )
        attributed.draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    private func sectorWedgePath(index: Int, center: CGPoint, count: Int) -> CGPath {
        let (start, end) = RadialMenuGeometry.sectorAngles(for: index, count: count)
        let path = CGMutablePath()
        path.move(to: CGPoint(
            x: center.x + cos(start) * config.outerRadius,
            y: center.y + sin(start) * config.outerRadius
        ))
        path.addArc(
            center: center,
            radius: config.outerRadius,
            startAngle: start,
            endAngle: end,
            clockwise: false
        )
        path.addArc(
            center: center,
            radius: config.innerDeadzoneRadius,
            startAngle: end,
            endAngle: start,
            clockwise: true
        )
        path.closeSubpath()
        return path
    }

    private func fittedSymbolSize(_ natural: NSSize, maxExtent: CGFloat) -> NSSize {
        guard natural.width > 0, natural.height > 0 else {
            return NSSize(width: maxExtent, height: maxExtent)
        }
        let maxDim = max(natural.width, natural.height)
        if maxDim <= maxExtent {
            return natural
        }
        let scale = maxExtent / maxDim
        return NSSize(width: natural.width * scale, height: natural.height * scale)
    }
}

/// Coordinates timers, AppKit events, accessibility announcements, native `NSMenu` fallback,
/// and cursor/focus restoration around `RadialMenuStateMachine` and `RadialMenuOverlayView`.
@MainActor
final class RadialMenuController: NSObject {
    let config: RadialMenuConfig
    let overlayView: RadialMenuOverlayView
    private(set) var stateMachine: RadialMenuStateMachine

    weak var pdfView: NSPDFAnnotationView?
    weak var canvasVM: CanvasViewModel?
    weak var overlayProvider: AnnotatedPDFOverlayProvider?
    private weak var armingCanvas: (any RadialMenuCanvasDelegate)?

    private var progressTimer: Timer?
    private var holdTimer: Timer?
    private var progressAnimationTimer: Timer?
    private var outsideClickMonitor: Any?
    private var armingStartUptime: TimeInterval?

    // Injectable hooks for deterministic unit testing.
    var reduceMotionOverride: Bool?
    var increaseContrastOverride: Bool?
    var centerFontOverride: NSFont?
    var nativeMenuPresenter: ((NSMenu, CGPoint, NSView) -> Void)?

    private(set) var lastPresentedNativeMenu: NSMenu?
    private(set) var lastAccessibilityAnnouncement: String?

    var phase: RadialMenuPhase { stateMachine.phase }
    var isOpen: Bool { stateMachine.phase.isOpen }
    var isArming: Bool { stateMachine.phase.isArming }
    var isActive: Bool { stateMachine.phase != .idle }

    var effectiveReduceMotion: Bool {
        reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    var effectiveIncreaseContrast: Bool {
        increaseContrastOverride ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    init(config: RadialMenuConfig = .default) {
        self.config = config
        self.stateMachine = RadialMenuStateMachine(config: config)
        self.overlayView = RadialMenuOverlayView(config: config)
        super.init()
        self.overlayView.controller = self
    }

    deinit {
        progressTimer?.invalidate()
        holdTimer?.invalidate()
        progressAnimationTimer?.invalidate()
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
    }

    func attach(
        to pdfView: NSPDFAnnotationView,
        canvasVM: CanvasViewModel?,
        overlayProvider: AnnotatedPDFOverlayProvider?
    ) {
        self.pdfView = pdfView
        self.canvasVM = canvasVM
        self.overlayProvider = overlayProvider
        ensureOverlayMounted()
    }

    func ensureOverlayMounted() {
        guard let pdfView else { return }
        if overlayView.superview !== pdfView {
            overlayView.removeFromSuperview()
            overlayView.frame = pdfView.bounds
            pdfView.addSubview(overlayView, positioned: .above, relativeTo: nil)
        } else {
            if overlayView.frame != pdfView.bounds {
                overlayView.frame = pdfView.bounds
            }
            if pdfView.subviews.last !== overlayView {
                pdfView.addSubview(overlayView, positioned: .above, relativeTo: nil)
            }
        }
    }

    // MARK: - Pointer & Tablet Forwarding from PageDrawingCanvas

    /// Called by `PageDrawingCanvas.mouseDown(with:)` before executing tool actions.
    /// Returns `(consumed: Bool, startedArming: Bool)`.
    func handleCanvasMouseDown(
        with event: NSEvent,
        from canvas: any RadialMenuCanvasDelegate,
        hasActiveTextEditor: Bool,
        isOverResizeHandle: Bool
    ) -> (consumed: Bool, startedArming: Bool) {
        ensureOverlayMounted()
        let viewportPoint = viewportPoint(for: event)
        let hasModifiers = !event.modifierFlags
            .intersection([.shift, .command, .option, .control])
            .isEmpty

        let eligibility = RadialMenuArmingEligibility(
            radialMenuEnabled: canvasVM?.radialMenuEnabled ?? true,
            isDrawingMode: canvasVM?.isDrawingMode ?? false,
            clickCount: event.clickCount,
            hasModifiers: hasModifiers,
            hasActiveTextEditor: hasActiveTextEditor,
            isOverResizeHandle: isOverResizeHandle
        )

        let wasIdle = (stateMachine.phase == .idle)
        let effects = stateMachine.handlePointerDown(viewportPoint: viewportPoint, eligibility: eligibility)
        let startedArming = wasIdle && stateMachine.phase.isArming
        if startedArming {
            armingCanvas = canvas
        }
        apply(effects)
        return (consumed: effects.contains(.consumeEvent), startedArming: startedArming)
    }

    /// Called by `PageDrawingCanvas.mouseDragged(with:)`. Returns `true` if the radial menu consumed the event.
    func handleCanvasMouseDragged(with event: NSEvent) -> Bool {
        guard isActive else { return false }
        let effects = stateMachine.handlePointerDragged(viewportPoint: viewportPoint(for: event))
        apply(effects)
        return effects.contains(.consumeEvent)
    }

    /// Called by `PageDrawingCanvas.tabletPoint(with:)`. Returns `true` if the radial menu consumed the event.
    func handleCanvasTabletPoint(with event: NSEvent) -> Bool {
        guard isActive else { return false }
        let effects = stateMachine.handleTabletPoint(viewportPoint: viewportPoint(for: event))
        apply(effects)
        return effects.contains(.consumeEvent)
    }

    /// Called by `PageDrawingCanvas.mouseUp(with:)`. Returns `true` if the radial menu consumed the event.
    func handleCanvasMouseUp(with event: NSEvent) -> Bool {
        guard isActive else { return false }
        let effects = stateMachine.handlePointerUp(viewportPoint: viewportPoint(for: event))
        apply(effects)
        return effects.contains(.consumeEvent)
    }

    // MARK: - Direct Overlay Mouse & Hover Events

    func handleOverlayMouseDown(with event: NSEvent) -> Bool {
        guard isOpen else { return false }
        let eligibility = RadialMenuArmingEligibility(
            radialMenuEnabled: false,
            isDrawingMode: false,
            clickCount: event.clickCount,
            hasModifiers: false,
            hasActiveTextEditor: false,
            isOverResizeHandle: false
        )
        let effects = stateMachine.handlePointerDown(viewportPoint: viewportPoint(for: event), eligibility: eligibility)
        apply(effects)
        return effects.contains(.consumeEvent)
    }

    func handleOverlayMouseDragged(with event: NSEvent) -> Bool {
        guard isOpen else { return false }
        let effects = stateMachine.handlePointerDragged(viewportPoint: viewportPoint(for: event))
        apply(effects)
        return effects.contains(.consumeEvent)
    }

    func handleOverlayMouseUp(with event: NSEvent) -> Bool {
        guard isOpen else { return false }
        let effects = stateMachine.handlePointerUp(viewportPoint: viewportPoint(for: event))
        apply(effects)
        return effects.contains(.consumeEvent)
    }

    func handleMouseMoved(with event: NSEvent) {
        guard isOpen else { return }
        let effects = stateMachine.handlePointerMoved(viewportPoint: viewportPoint(for: event))
        apply(effects)
    }

    // MARK: - Menu / Keyboard Entry & Navigation

    /// Opens the quick-tools menu from the "Ferramentas rápidas" editor menu command
    /// in latched mode, focusing the currently active tool.
    func openFromMenuCommand() {
        ensureOverlayMounted()
        canvasVM?.commitActiveTextEdits()

        let viewport = effectiveViewportBounds()
        let anchor = CGPoint(x: viewport.midX, y: viewport.midY)
        let activeIndex = config.index(for: canvasVM?.activeTool ?? .fountainPen)
        let effects = stateMachine.handleOpenFromMenu(
            anchor: anchor,
            viewportBounds: viewport,
            activeToolIndex: activeIndex,
            textOverflowsCenter: centerTextOverflows()
        )
        apply(effects)
    }

    func handleKeyDown(_ event: NSEvent) -> Bool {
        guard isActive else { return false }
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else {
            return false
        }
        guard let key = mapKey(event.keyCode) else { return false }
        let activeIndex = config.index(for: canvasVM?.activeTool ?? .fountainPen)
        let effects = stateMachine.handleKey(key, activeToolIndex: activeIndex)
        apply(effects)
        return effects.contains(.consumeEvent)
    }

    func cancelGlobal(restoreFocus: Bool = false) {
        guard isActive else { return }
        let effects = stateMachine.handleGlobalCancel(restoreFocus: restoreFocus)
        apply(effects)
    }

    func selectToolFromAccessibility(index: Int) {
        guard isOpen, let item = config.item(at: index) else { return }
        let effects = stateMachine.handleGlobalCancel(restoreFocus: false)
        apply(effects)
        canvasVM?.selectTool(item.tool)
        restoreEditorFocus()
    }

    func teardown() {
        cancelTimers()
        removeOutsideClickMonitor()
        if stateMachine.phase != .idle {
            let effects = stateMachine.handleGlobalCancel(restoreFocus: false)
            apply(effects)
        }
        overlayView.removeFromSuperview()
        armingCanvas = nil
    }

    // MARK: - Test Helpers

    func fireProgressTimerForTesting() {
        handleProgressTimerFired()
    }

    func fireHoldTimerForTesting() {
        handleHoldTimerFired()
    }

    // MARK: - Native NSMenu Fallback

    func makeNativeFallbackMenu(activeTool: ToolType) -> NSMenu {
        let menu = NSMenu(title: "Ferramentas rápidas")
        menu.autoenablesItems = false
        for item in config.items {
            let menuItem = NSMenuItem(
                title: item.title,
                action: #selector(handleNativeMenuSelection(_:)),
                keyEquivalent: ""
            )
            menuItem.target = self
            menuItem.representedObject = item.tool
            menuItem.image = NSImage(systemSymbolName: item.symbolName, accessibilityDescription: item.title)
            menuItem.state = (item.tool == activeTool) ? .on : .off
            menu.addItem(menuItem)
        }
        return menu
    }

    @objc private func handleNativeMenuSelection(_ sender: NSMenuItem) {
        guard let tool = sender.representedObject as? ToolType else { return }
        canvasVM?.selectTool(tool)
        restoreEditorFocus()
    }

    // MARK: - Effect Execution

    private func apply(_ effects: [RadialMenuEffect]) {
        let currentTool = canvasVM?.activeTool ?? .fountainPen

        for effect in effects {
            switch effect {
            case .scheduleTimers(let progressDelay, let holdDuration):
                scheduleTimers(progressDelay: progressDelay, holdDuration: holdDuration)

            case .cancelTimers:
                cancelTimers()

            case .showProgressIndicator(let origin):
                overlayView.showProgressIndicator(at: origin, progress: effectiveReduceMotion ? 1.0 : 0.0)
                if !effectiveReduceMotion {
                    startProgressAnimationTimer()
                }

            case .hideProgressIndicator:
                stopProgressAnimationTimer()
                overlayView.hideProgressIndicator()

            case .cancelProvisionalCanvasAction:
                let canvas = armingCanvas
                armingCanvas = nil
                canvas?.radialMenuCancelProvisionalAction()

            case .commitPendingProvisionalAction:
                let canvas = armingCanvas
                armingCanvas = nil
                canvas?.radialMenuCommitPendingProvisionalAction()

            case .discardPendingProvisionalAction:
                let canvas = armingCanvas
                armingCanvas = nil
                canvas?.radialMenuDiscardPendingProvisionalAction()

            case .openMenu(let center, let focusedIndex):
                ensureOverlayMounted()
                installOutsideClickMonitor()
                overlayView.openMenu(at: center, activeTool: currentTool, focusedIndex: focusedIndex)
                if case .openLatched = stateMachine.phase {
                    overlayView.window?.makeFirstResponder(overlayView)
                }
                NSCursor.arrow.set()
                announceOpen(focusedIndex: focusedIndex, activeTool: currentTool)

            case .presentNativeMenu(let anchor):
                presentNativeMenu(at: anchor, activeTool: currentTool)

            case .updateFocus(let index):
                overlayView.updateFocus(index: index, activeTool: currentTool)
                if case .openLatched = stateMachine.phase,
                   overlayView.window?.firstResponder !== overlayView {
                    overlayView.window?.makeFirstResponder(overlayView)
                }
                if let index {
                    announceFocus(index: index, activeTool: currentTool)
                }

            case .selectTool(let index):
                if let item = config.item(at: index) {
                    canvasVM?.selectTool(item.tool)
                }

            case .closeMenu(let animated):
                removeOutsideClickMonitor()
                overlayView.closeMenu(animated: animated)

            case .restoreEditorFocus:
                restoreEditorFocus()

            case .consumeEvent:
                break
            }
        }
    }

    private func presentNativeMenu(at anchor: CGPoint, activeTool: ToolType) {
        let menu = makeNativeFallbackMenu(activeTool: activeTool)
        lastPresentedNativeMenu = menu
        let activeMenuItem = menu.items.first { ($0.representedObject as? ToolType) == activeTool }

        postAccessibilityAnnouncement(openingAnnouncement(focusedIndex: nil, activeTool: activeTool))

        if let presenter = nativeMenuPresenter {
            presenter(menu, anchor, overlayView)
        } else {
            menu.popUp(positioning: activeMenuItem, at: anchor, in: overlayView)
        }
        restoreEditorFocus()
    }

    private func restoreEditorFocus() {
        guard let pdfView else { return }
        pdfView.window?.makeFirstResponder(pdfView)
        pdfView.refreshCursor()
        pdfView.reassertCursorIfInside()
        overlayProvider?.reassertCursors()
    }

    // MARK: - Timers

    private func scheduleTimers(progressDelay: TimeInterval, holdDuration: TimeInterval) {
        cancelTimers()
        armingStartUptime = ProcessInfo.processInfo.systemUptime

        let progress = Timer(timeInterval: progressDelay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.handleProgressTimerFired()
            }
        }
        RunLoop.main.add(progress, forMode: .common)
        progressTimer = progress

        let hold = Timer(timeInterval: holdDuration, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.handleHoldTimerFired()
            }
        }
        RunLoop.main.add(hold, forMode: .common)
        holdTimer = hold
    }

    private func startProgressAnimationTimer() {
        stopProgressAnimationTimer()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                guard let start = self.armingStartUptime else { timer.invalidate(); return }
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                let span = max(0.01, self.config.holdDuration - self.config.progressIndicatorDelay)
                let fraction = CGFloat((elapsed - self.config.progressIndicatorDelay) / span)
                self.overlayView.updateProgress(fraction)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        progressAnimationTimer = timer
    }

    private func stopProgressAnimationTimer() {
        progressAnimationTimer?.invalidate()
        progressAnimationTimer = nil
    }

    private func installOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, self.isOpen, let window = self.overlayView.window,
                  event.window === window else { return event }
            let point = self.overlayView.convert(event.locationInWindow, from: nil)
            guard !self.overlayView.bounds.contains(point) else { return event }
            self.cancelGlobal(restoreFocus: false)
            return event
        }
    }

    private func removeOutsideClickMonitor() {
        guard let outsideClickMonitor else { return }
        NSEvent.removeMonitor(outsideClickMonitor)
        self.outsideClickMonitor = nil
    }

    private func cancelTimers() {
        progressTimer?.invalidate()
        progressTimer = nil
        holdTimer?.invalidate()
        holdTimer = nil
        stopProgressAnimationTimer()
        armingStartUptime = nil
    }

    private func handleProgressTimerFired() {
        let effects = stateMachine.handleProgressTimerFired()
        apply(effects)
    }

    private func handleHoldTimerFired() {
        let effects = stateMachine.handleHoldTimerFired(
            viewportBounds: effectiveViewportBounds(),
            textOverflowsCenter: centerTextOverflows()
        )
        apply(effects)
    }

    // MARK: - Accessibility Announcements

    private func openingAnnouncement(focusedIndex: Int?, activeTool: ToolType) -> String {
        guard let focusedIndex, let item = config.item(at: focusedIndex) else {
            return "Ferramentas rápidas"
        }
        let selectedSuffix = item.tool == activeTool ? ", selecionado" : ""
        return "Ferramentas rápidas, \(item.title)\(selectedSuffix)"
    }

    private func announceOpen(focusedIndex: Int?, activeTool: ToolType) {
        let message = openingAnnouncement(focusedIndex: focusedIndex, activeTool: activeTool)
        postAccessibilityAnnouncement(message)
        if let focusedIndex, let element = overlayView.accessibilityElement(forSector: focusedIndex) {
            NSAccessibility.post(element: element, notification: .focusedUIElementChanged)
        }
    }

    private func announceFocus(index: Int, activeTool: ToolType) {
        guard let item = config.item(at: index) else { return }
        let selectedSuffix = item.tool == activeTool ? ", selecionado" : ""
        postAccessibilityAnnouncement("\(item.title)\(selectedSuffix)")
        if let element = overlayView.accessibilityElement(forSector: index) {
            NSAccessibility.post(element: element, notification: .focusedUIElementChanged)
        }
    }

    private func postAccessibilityAnnouncement(_ message: String) {
        lastAccessibilityAnnouncement = message
        let target: Any = overlayView.window ?? overlayView
        NSAccessibility.post(
            element: target,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )
    }

    // MARK: - Coordinate & Layout Helpers

    private func effectiveViewportBounds() -> CGRect {
        if !overlayView.bounds.isEmpty {
            return overlayView.bounds
        }
        if let pdfView, !pdfView.bounds.isEmpty {
            return pdfView.bounds
        }
        return .zero
    }

    private func centerTextOverflows() -> Bool {
        !RadialMenuOverlayView.centerLabelsFitInTwoLines(
            items: config.items,
            font: overlayView.resolvedCenterFont
        )
    }

    func viewportPoint(for event: NSEvent) -> CGPoint {
        if overlayView.window != nil {
            return overlayView.convert(event.locationInWindow, from: nil)
        }
        if let pdfView, pdfView.window != nil {
            let pdfPoint = pdfView.convert(event.locationInWindow, from: nil)
            return overlayView.convert(pdfPoint, from: pdfView)
        }
        return event.locationInWindow
    }

    private func mapKey(_ keyCode: UInt16) -> RadialMenuKey? {
        switch keyCode {
        case 53: return .escape
        case 123: return .left
        case 124: return .right
        case 125: return .down
        case 126: return .up
        case 36, 76, 49: return .confirm
        default: return nil
        }
    }
}
