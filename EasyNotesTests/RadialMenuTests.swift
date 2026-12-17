import AppKit
import CoreData
import PDFKit
import SwiftUI
import XCTest

final class RadialMenuTests: XCTestCase {

    // MARK: - 1. Pure Geometry & Catalog Tests

    func testFixedToolCatalogOrderAndSymbols() {
        let items = RadialMenuConfig.default.items
        XCTAssertEqual(items.count, 8)

        let expected: [(Int, ToolType, String, String)] = [
            (0, .fountainPen, "Caneta Tinteiro", "pencil.tip"),
            (1, .calligraphy, "Caligráfica", "paintbrush.pointed"),
            (2, .pencil, "Lápis", "pencil"),
            (3, .highlighter, "Marca-texto", "highlighter"),
            (4, .eraser, "Borracha", "eraser"),
            (5, .shape, "Forma", "square.on.circle"),
            (6, .textBox, "Texto", "textformat"),
            (7, .select, "Selecionar", "cursorarrow"),
        ]

        for (index, tool, title, symbol) in expected {
            let item = items[index]
            XCTAssertEqual(item.index, index)
            XCTAssertEqual(item.tool, tool)
            XCTAssertEqual(item.title, title)
            XCTAssertEqual(item.symbolName, symbol)
        }
    }

    func testGeometryHitTestAllEightSectorsClockwiseFromNorth() {
        let config = RadialMenuConfig.default
        let center = CGPoint(x: 300, y: 300)
        let r: CGFloat = 77.0 // icon radius, mid-ring

        // Flipped viewport coordinates: -Y is North (up), +X is East (right), +Y is South (down), -X is West (left).
        let probes: [(CGPoint, Int)] = [
            (CGPoint(x: center.x, y: center.y - r), 0),                     // N
            (CGPoint(x: center.x + r * 0.707, y: center.y - r * 0.707), 1), // NE
            (CGPoint(x: center.x + r, y: center.y), 2),                     // L (East)
            (CGPoint(x: center.x + r * 0.707, y: center.y + r * 0.707), 3), // SE
            (CGPoint(x: center.x, y: center.y + r), 4),                     // S
            (CGPoint(x: center.x - r * 0.707, y: center.y + r * 0.707), 5), // SO (SW)
            (CGPoint(x: center.x - r, y: center.y), 6),                     // O (West)
            (CGPoint(x: center.x - r * 0.707, y: center.y - r * 0.707), 7), // NO (NW)
        ]

        for (point, expectedSector) in probes {
            XCTAssertEqual(
                RadialMenuGeometry.hitTest(point: point, center: center, config: config),
                .sector(expectedSector),
                "Point \(point) should hit sector \(expectedSector)"
            )
        }

        // Verify iconCenter matches each sector and sits at radius 77 pt.
        for index in 0..<8 {
            let iconPoint = RadialMenuGeometry.iconCenter(for: index, center: center, config: config)
            XCTAssertEqual(hypot(iconPoint.x - center.x, iconPoint.y - center.y), 77.0, accuracy: 0.01)
            XCTAssertEqual(
                RadialMenuGeometry.hitTest(point: iconPoint, center: center, config: config),
                .sector(index)
            )
        }
    }

    func testGeometryDeadzoneAndOuterBoundary() {
        let config = RadialMenuConfig.default
        let center = CGPoint(x: 200, y: 200)

        XCTAssertEqual(RadialMenuGeometry.hitTest(point: center, center: center, config: config), .center)
        XCTAssertEqual(RadialMenuGeometry.hitTest(point: CGPoint(x: 200, y: 200 - 44.9), center: center, config: config), .center)
        XCTAssertEqual(RadialMenuGeometry.hitTest(point: CGPoint(x: 200, y: 200 - 45.0), center: center, config: config), .center)

        XCTAssertEqual(RadialMenuGeometry.hitTest(point: CGPoint(x: 200, y: 200 - 45.1), center: center, config: config), .sector(0))
        XCTAssertEqual(RadialMenuGeometry.hitTest(point: CGPoint(x: 200, y: 200 - 108.0), center: center, config: config), .sector(0))

        XCTAssertEqual(RadialMenuGeometry.hitTest(point: CGPoint(x: 200, y: 200 - 108.1), center: center, config: config), .outside)
        XCTAssertEqual(RadialMenuGeometry.hitTest(point: CGPoint(x: 400, y: 400), center: center, config: config), .outside)
    }

    func testGeometryClampingOnAllFourEdgesAndFallbackUnder232() {
        let config = RadialMenuConfig.default
        XCTAssertEqual(config.minimumViewportSide, 232.0, accuracy: 0.001)

        let viewport = CGRect(x: 0, y: 0, width: 600, height: 500)
        // Margin = outerRadius (108) + viewportEdgeInset (8) = 116 pt.

        // Interior point: no clamping.
        XCTAssertEqual(
            RadialMenuGeometry.placement(for: CGPoint(x: 300, y: 250), in: viewport, config: config),
            .radial(center: CGPoint(x: 300, y: 250), wasClamped: false)
        )

        // Left edge.
        XCTAssertEqual(
            RadialMenuGeometry.placement(for: CGPoint(x: 20, y: 250), in: viewport, config: config),
            .radial(center: CGPoint(x: 116, y: 250), wasClamped: true)
        )
        // Right edge.
        XCTAssertEqual(
            RadialMenuGeometry.placement(for: CGPoint(x: 590, y: 250), in: viewport, config: config),
            .radial(center: CGPoint(x: 484, y: 250), wasClamped: true)
        )
        // Top edge.
        XCTAssertEqual(
            RadialMenuGeometry.placement(for: CGPoint(x: 300, y: 10), in: viewport, config: config),
            .radial(center: CGPoint(x: 300, y: 116), wasClamped: true)
        )
        // Bottom edge.
        XCTAssertEqual(
            RadialMenuGeometry.placement(for: CGPoint(x: 300, y: 495), in: viewport, config: config),
            .radial(center: CGPoint(x: 300, y: 384), wasClamped: true)
        )

        // Exact 232x232 still fits at (116, 116).
        let exactMinViewport = CGRect(x: 0, y: 0, width: 232, height: 232)
        XCTAssertEqual(
            RadialMenuGeometry.placement(for: CGPoint(x: 116, y: 116), in: exactMinViewport, config: config),
            .radial(center: CGPoint(x: 116, y: 116), wasClamped: false)
        )

        // Narrower or shorter than 232 pt triggers NSMenu fallback.
        XCTAssertEqual(
            RadialMenuGeometry.placement(for: CGPoint(x: 100, y: 100), in: CGRect(x: 0, y: 0, width: 231, height: 400), config: config),
            .nativeMenuFallback(anchor: CGPoint(x: 100, y: 100))
        )
        XCTAssertEqual(
            RadialMenuGeometry.placement(for: CGPoint(x: 100, y: 100), in: CGRect(x: 0, y: 0, width: 400, height: 231), config: config),
            .nativeMenuFallback(anchor: CGPoint(x: 100, y: 100))
        )

        // Center text overflow also triggers NSMenu fallback even in a large viewport.
        XCTAssertEqual(
            RadialMenuGeometry.placement(for: CGPoint(x: 300, y: 250), in: viewport, config: config, textOverflowsCenter: true),
            .nativeMenuFallback(anchor: CGPoint(x: 300, y: 250))
        )
    }

    // MARK: - 2. Deterministic State Machine Tests

    private func defaultEligibility(
        enabled: Bool = true,
        drawing: Bool = true,
        clickCount: Int = 1,
        modifiers: Bool = false,
        activeTextEditor: Bool = false,
        resizeHandle: Bool = false
    ) -> RadialMenuArmingEligibility {
        RadialMenuArmingEligibility(
            radialMenuEnabled: enabled,
            isDrawingMode: drawing,
            clickCount: clickCount,
            hasModifiers: modifiers,
            hasActiveTextEditor: activeTextEditor,
            isOverResizeHandle: resizeHandle
        )
    }

    func testStateMachineArmingEligibilityGuards() {
        let origin = CGPoint(x: 300, y: 300)
        let blockedCases: [RadialMenuArmingEligibility] = [
            defaultEligibility(enabled: false),
            defaultEligibility(drawing: false),
            defaultEligibility(clickCount: 2),
            defaultEligibility(modifiers: true),
            defaultEligibility(activeTextEditor: true),
            defaultEligibility(resizeHandle: true),
        ]

        for eligibility in blockedCases {
            var sm = RadialMenuStateMachine()
            let effects = sm.handlePointerDown(viewportPoint: origin, eligibility: eligibility)
            XCTAssertTrue(effects.isEmpty)
            XCTAssertEqual(sm.phase, .idle)
        }
    }

    func testStateMachineArmingProgressHoldOpenTrackingAndReleaseScenarios() {
        let viewport = CGRect(x: 0, y: 0, width: 800, height: 600)
        let origin = CGPoint(x: 300, y: 300)

        // Scenario A: Drag to sector 2 (East) and release -> selects tool 2.
        var sm = RadialMenuStateMachine()
        let downEffects = sm.handlePointerDown(viewportPoint: origin, eligibility: defaultEligibility())
        XCTAssertEqual(downEffects, [.scheduleTimers(progressDelay: 0.18, holdDuration: 0.42)])
        XCTAssertEqual(sm.phase, .arming(origin: origin, showingProgress: false))

        // Movement within 5 pt tolerance keeps arming (both drag and tabletPoint).
        XCTAssertTrue(sm.handlePointerDragged(viewportPoint: CGPoint(x: 303, y: 304)).isEmpty) // hypot = 5.0
        XCTAssertTrue(sm.handleTabletPoint(viewportPoint: CGPoint(x: 302, y: 301)).isEmpty)
        XCTAssertEqual(sm.phase, .arming(origin: origin, showingProgress: false))

        // 180 ms progress timer fires.
        XCTAssertEqual(sm.handleProgressTimerFired(), [.showProgressIndicator(origin: origin)])
        XCTAssertEqual(sm.phase, .arming(origin: origin, showingProgress: true))

        // 420 ms hold timer fires (unclamped) -> openTracking.
        let holdEffects = sm.handleHoldTimerFired(viewportBounds: viewport)
        XCTAssertEqual(holdEffects, [
            .cancelTimers,
            .hideProgressIndicator,
            .cancelProvisionalCanvasAction,
            .openMenu(center: origin, focusedIndex: nil),
        ])
        XCTAssertEqual(sm.phase, .openTracking(center: origin, hoveredIndex: nil))

        // Drag into sector 2 (East: +77, 0).
        let eastPoint = CGPoint(x: origin.x + 77, y: origin.y)
        XCTAssertEqual(sm.handlePointerDragged(viewportPoint: eastPoint), [.consumeEvent, .updateFocus(index: 2)])
        XCTAssertEqual(sm.phase, .openTracking(center: origin, hoveredIndex: 2))

        // Release on sector 2 -> selects tool 2 and closes animated.
        let upEffects = sm.handlePointerUp(viewportPoint: eastPoint)
        XCTAssertEqual(upEffects, [.consumeEvent, .selectTool(index: 2), .closeMenu(animated: true), .restoreEditorFocus])
        XCTAssertEqual(sm.phase, .idle)

        // Scenario B: Release inside center deadzone -> latches in openLatched.
        var smCenter = RadialMenuStateMachine()
        _ = smCenter.handlePointerDown(viewportPoint: origin, eligibility: defaultEligibility())
        _ = smCenter.handleHoldTimerFired(viewportBounds: viewport)
        let latchEffects = smCenter.handlePointerUp(viewportPoint: CGPoint(x: origin.x + 10, y: origin.y))
        XCTAssertEqual(latchEffects, [.consumeEvent, .updateFocus(index: nil)])
        XCTAssertEqual(smCenter.phase, .openLatched(center: origin, focusedIndex: nil, ignoringNextMouseUp: false))

        // Scenario C: Release outside outerRadius -> closes without selecting.
        var smOutside = RadialMenuStateMachine()
        _ = smOutside.handlePointerDown(viewportPoint: origin, eligibility: defaultEligibility())
        _ = smOutside.handleHoldTimerFired(viewportBounds: viewport)
        let outsideUp = smOutside.handlePointerUp(viewportPoint: CGPoint(x: origin.x + 150, y: origin.y))
        XCTAssertEqual(outsideUp, [.consumeEvent, .closeMenu(animated: false), .restoreEditorFocus])
        XCTAssertEqual(smOutside.phase, .idle)
    }

    func testStateMachineMovementExceedingToleranceAndShortTapCancelArming() {
        let origin = CGPoint(x: 300, y: 300)

        // Drag > 5 pt cancels arming and commits pending provisional action.
        var smDrag = RadialMenuStateMachine()
        _ = smDrag.handlePointerDown(viewportPoint: origin, eligibility: defaultEligibility())
        let dragEffects = smDrag.handlePointerDragged(viewportPoint: CGPoint(x: 305.1, y: 300))
        XCTAssertEqual(dragEffects, [.cancelTimers, .hideProgressIndicator, .commitPendingProvisionalAction])
        XCTAssertEqual(smDrag.phase, .idle)

        // TabletPoint > 5 pt also cancels arming and commits pending provisional action.
        var smTablet = RadialMenuStateMachine()
        _ = smTablet.handlePointerDown(viewportPoint: origin, eligibility: defaultEligibility())
        let tabletEffects = smTablet.handleTabletPoint(viewportPoint: CGPoint(x: 300, y: 305.5))
        XCTAssertEqual(tabletEffects, [.cancelTimers, .hideProgressIndicator, .commitPendingProvisionalAction])
        XCTAssertEqual(smTablet.phase, .idle)

        // PointerUp < 420 ms cancels arming and commits pending provisional action without consuming event.
        var smTap = RadialMenuStateMachine()
        _ = smTap.handlePointerDown(viewportPoint: origin, eligibility: defaultEligibility())
        let upEffects = smTap.handlePointerUp(viewportPoint: origin)
        XCTAssertEqual(upEffects, [.cancelTimers, .hideProgressIndicator, .commitPendingProvisionalAction])
        XCTAssertFalse(upEffects.contains(.consumeEvent))
        XCTAssertEqual(smTap.phase, .idle)
    }

    func testStateMachineClampedOpenLatchedIgnoresFirstMouseUpAndHandlesHoverClickAndCircularKeyboard() {
        let viewport = CGRect(x: 0, y: 0, width: 600, height: 500)
        let edgeOrigin = CGPoint(x: 15, y: 250) // Clamped to (116, 250)

        var sm = RadialMenuStateMachine()
        _ = sm.handlePointerDown(viewportPoint: edgeOrigin, eligibility: defaultEligibility())
        let holdEffects = sm.handleHoldTimerFired(viewportBounds: viewport)
        let clampedCenter = CGPoint(x: 116, y: 250)
        XCTAssertEqual(holdEffects, [
            .cancelTimers,
            .hideProgressIndicator,
            .cancelProvisionalCanvasAction,
            .openMenu(center: clampedCenter, focusedIndex: nil),
        ])
        XCTAssertEqual(sm.phase, .openLatched(center: clampedCenter, focusedIndex: nil, ignoringNextMouseUp: true))

        // First mouseUp (even over a slice) only clears ignoringNextMouseUp — no accidental selection.
        let northSlice = CGPoint(x: clampedCenter.x, y: clampedCenter.y - 77)
        let firstUp = sm.handlePointerUp(viewportPoint: northSlice)
        XCTAssertEqual(firstUp, [.consumeEvent])
        XCTAssertEqual(sm.phase, .openLatched(center: clampedCenter, focusedIndex: nil, ignoringNextMouseUp: false))

        // mouseMoved highlights sector 0, then clears on center and outside.
        XCTAssertEqual(sm.handlePointerMoved(viewportPoint: northSlice), [.updateFocus(index: 0)])
        XCTAssertEqual(sm.phase, .openLatched(center: clampedCenter, focusedIndex: 0, ignoringNextMouseUp: false))
        XCTAssertEqual(sm.handlePointerMoved(viewportPoint: clampedCenter), [.updateFocus(index: nil)])
        XCTAssertEqual(sm.handlePointerMoved(viewportPoint: CGPoint(x: clampedCenter.x, y: clampedCenter.y + 77)), [.updateFocus(index: 4)])
        XCTAssertEqual(sm.handlePointerMoved(viewportPoint: CGPoint(x: 500, y: 250)), [.updateFocus(index: nil)])

        // Circular keyboard navigation: Right/Down clockwise, Left/Up counter-clockwise.
        XCTAssertEqual(sm.handleKey(.right, activeToolIndex: 7), [.consumeEvent, .updateFocus(index: 7)])
        XCTAssertEqual(sm.handleKey(.right, activeToolIndex: 7), [.consumeEvent, .updateFocus(index: 0)])
        XCTAssertEqual(sm.handleKey(.down, activeToolIndex: 7), [.consumeEvent, .updateFocus(index: 1)])
        XCTAssertEqual(sm.handleKey(.left, activeToolIndex: 7), [.consumeEvent, .updateFocus(index: 0)])
        XCTAssertEqual(sm.handleKey(.up, activeToolIndex: 7), [.consumeEvent, .updateFocus(index: 7)])

        // Confirm selects focused sector 7.
        let confirmEffects = sm.handleKey(.confirm, activeToolIndex: 0)
        XCTAssertEqual(confirmEffects, [.consumeEvent, .selectTool(index: 7), .closeMenu(animated: true), .restoreEditorFocus])
        XCTAssertEqual(sm.phase, .idle)

        // mouseDown in openLatched: click on slice selects; click on center/outside closes.
        _ = sm.handleOpenFromMenu(anchor: CGPoint(x: 300, y: 250), viewportBounds: viewport, activeToolIndex: 3)
        XCTAssertEqual(sm.phase, .openLatched(center: CGPoint(x: 300, y: 250), focusedIndex: 3, ignoringNextMouseUp: false))
        let clickSlice = sm.handlePointerDown(
            viewportPoint: CGPoint(x: 300, y: 250 + 77), // Sector 4 (Eraser)
            eligibility: defaultEligibility()
        )
        XCTAssertEqual(clickSlice, [.consumeEvent, .selectTool(index: 4), .closeMenu(animated: true), .restoreEditorFocus])
        XCTAssertEqual(sm.phase, .idle)

        _ = sm.handleOpenFromMenu(anchor: CGPoint(x: 300, y: 250), viewportBounds: viewport, activeToolIndex: 3)
        let clickCenter = sm.handlePointerDown(viewportPoint: CGPoint(x: 300, y: 250), eligibility: defaultEligibility())
        XCTAssertEqual(clickCenter, [.consumeEvent, .closeMenu(animated: false), .restoreEditorFocus])
        XCTAssertEqual(sm.phase, .idle)

        // Esc in openLatched closes and restores focus.
        _ = sm.handleOpenFromMenu(anchor: CGPoint(x: 300, y: 250), viewportBounds: viewport, activeToolIndex: 3)
        let escEffects = sm.handleKey(.escape, activeToolIndex: 3)
        XCTAssertEqual(escEffects, [.cancelTimers, .hideProgressIndicator, .consumeEvent, .closeMenu(animated: false), .restoreEditorFocus])
        XCTAssertEqual(sm.phase, .idle)
    }

    func testStateMachineGlobalCancelResetsAllActivePhases() {
        let viewport = CGRect(x: 0, y: 0, width: 800, height: 600)
        let origin = CGPoint(x: 300, y: 300)

        var sm = RadialMenuStateMachine()
        _ = sm.handlePointerDown(viewportPoint: origin, eligibility: defaultEligibility())
        XCTAssertEqual(sm.handleGlobalCancel(), [.cancelTimers, .hideProgressIndicator, .cancelProvisionalCanvasAction])
        XCTAssertEqual(sm.phase, .idle)

        _ = sm.handlePointerDown(viewportPoint: origin, eligibility: defaultEligibility())
        _ = sm.handleHoldTimerFired(viewportBounds: viewport)
        XCTAssertEqual(sm.handleGlobalCancel(restoreFocus: true), [.cancelTimers, .hideProgressIndicator, .closeMenu(animated: false), .restoreEditorFocus])
        XCTAssertEqual(sm.phase, .idle)

        _ = sm.handleOpenFromMenu(anchor: origin, viewportBounds: viewport, activeToolIndex: 0)
        XCTAssertEqual(sm.handleGlobalCancel(restoreFocus: false), [.cancelTimers, .hideProgressIndicator, .closeMenu(animated: false)])
        XCTAssertEqual(sm.phase, .idle)
    }

    // MARK: - 3. AppSettingsStore.radialMenuEnabled Tests

    func testRadialMenuPreferenceDefaultsTruePersistsAndResets() throws {
        let suite = "RadialMenuTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettingsStore(defaults: defaults)
        XCTAssertTrue(settings.radialMenuEnabled)
        let canvasVM = CanvasViewModel(settings: settings)
        XCTAssertTrue(canvasVM.radialMenuEnabled)

        settings.radialMenuEnabled = false
        XCTAssertFalse(canvasVM.radialMenuEnabled)

        let reloaded = AppSettingsStore(defaults: defaults)
        XCTAssertFalse(reloaded.radialMenuEnabled)

        reloaded.resetAll()
        XCTAssertTrue(reloaded.radialMenuEnabled)
        XCTAssertTrue(AppSettingsStore(defaults: defaults).radialMenuEnabled)
    }

    func testEscolherLabelUsesAccessibleSecondaryInk() {
        XCTAssertNotEqual(PixelTheme.nsInkSecondary, PixelTheme.nsMuted)
        func luminance(_ color: NSColor) -> Double {
            let c = color.usingColorSpace(.deviceRGB) ?? color
            func linear(_ value: CGFloat) -> Double {
                let v = Double(value)
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
        }
        for appearance in [NSAppearance(named: .aqua)!, NSAppearance(named: .darkAqua)!] {
            appearance.performAsCurrentDrawingAppearance {
                let paper = PixelTheme.nsPaper.usingColorSpace(.deviceRGB)!
                let text = PixelTheme.nsInkSecondary.usingColorSpace(.deviceRGB)!
                let values = [luminance(paper), luminance(text)].sorted(by: >)
                XCTAssertGreaterThanOrEqual((values[0] + 0.05) / (values[1] + 0.05), 4.5)
            }
        }
    }

    @MainActor
    func testOpenMenuClosesOnResignFirstResponderOutsideClickAndExternalToolChange() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        let coordinator = PDFAnnotationCanvasView.Coordinator(noteVM: harness.noteVM, canvasVM: harness.canvasVM)
        coordinator.pdfView = harness.pdfView
        defer { coordinator.teardown() }

        harness.controller.openFromMenuCommand()
        XCTAssertTrue(harness.controller.isOpen)
        XCTAssertTrue(harness.controller.overlayView.resignFirstResponder())
        XCTAssertFalse(harness.controller.isOpen)

        harness.controller.openFromMenuCommand()
        harness.canvasVM.selectTool(.pencil)
        XCTAssertFalse(harness.controller.isOpen)

        // A local click outside the PDF viewport closes the menu and passes through unchanged.
        harness.controller.openFromMenuCommand()
        let outside = try harness.mouseEvent(.leftMouseDown, windowPoint: CGPoint(x: -20, y: -20))
        NSApp.sendEvent(outside)
        XCTAssertFalse(harness.controller.isOpen)
    }

    @MainActor
    func testEscapeAndGlobalCancelDuringArmingClearProvisionalStrokeBeforeMouseUp() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        harness.canvasVM.selectTool(.fountainPen)
        let point = CGPoint(x: 300, y: 250)

        harness.canvas.mouseDown(with: try harness.mouseEvent(.leftMouseDown, windowPoint: point))
        XCTAssertNotNil(harness.canvasVM.activeStroke)
        XCTAssertTrue(harness.pdfView.radialMenuController.handleKeyDown(try harness.keyEvent(keyCode: 53)))
        XCTAssertNil(harness.canvasVM.activeStroke)
        harness.canvas.mouseUp(with: try harness.mouseEvent(.leftMouseUp, windowPoint: point))
        XCTAssertEqual((harness.note.strokes as? Set<Stroke>)?.count ?? 0, 0)

        harness.canvas.mouseDown(with: try harness.mouseEvent(.leftMouseDown, windowPoint: point))
        XCTAssertNotNil(harness.canvasVM.activeStroke)
        harness.controller.cancelGlobal(restoreFocus: false)
        XCTAssertNil(harness.canvasVM.activeStroke)
        harness.canvas.mouseUp(with: try harness.mouseEvent(.leftMouseUp, windowPoint: point))
        XCTAssertEqual((harness.note.strokes as? Set<Stroke>)?.count ?? 0, 0)
    }

    // MARK: - 4. Canvas & Core Data Integration Tests

    @MainActor
    private struct CanvasHarness {
        let suiteName: String
        let defaults: UserDefaults
        let settings: AppSettingsStore
        let noteVM: NoteViewModel
        let context: NSManagedObjectContext
        let note: Note
        let canvasVM: CanvasViewModel
        let window: NSWindow
        let pdfView: NSPDFAnnotationView
        let provider: AnnotatedPDFOverlayProvider
        let canvas: PageDrawingCanvas

        var controller: RadialMenuController { pdfView.radialMenuController }

        func cleanup() {
            controller.teardown()
            defaults.removePersistentDomain(forName: suiteName)
        }

        func mouseEvent(
            _ type: NSEvent.EventType,
            windowPoint: CGPoint,
            clickCount: Int = 1,
            modifiers: NSEvent.ModifierFlags = []
        ) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: type,
                location: windowPoint,
                modifierFlags: modifiers,
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: clickCount,
                pressure: 1
            ))
        }

        func keyEvent(keyCode: UInt16, characters: String = "", modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                characters: characters,
                charactersIgnoringModifiers: characters,
                isARepeat: false,
                keyCode: keyCode
            ))
        }

        func tabletEvent(_ type: CGEventType, windowPoint: CGPoint, pressure: Double) throws -> NSEvent {
            let cgEvent = try XCTUnwrap(CGEvent(
                mouseEventSource: nil,
                mouseType: .leftMouseDown,
                mouseCursorPosition: windowPoint,
                mouseButton: .left
            ))
            cgEvent.type = type
            cgEvent.setIntegerValueField(.mouseEventSubtype, value: 1) // kCGEventMouseSubtypeTabletPoint
            cgEvent.setIntegerValueField(.tabletEventDeviceID, value: 42)
            cgEvent.setDoubleValueField(.tabletEventPointPressure, value: pressure)
            return try XCTUnwrap(NSEvent(cgEvent: cgEvent))
        }
    }

    @MainActor
    private func makeHarness(viewportSize: CGSize = CGSize(width: 600, height: 500)) throws -> CanvasHarness {
        _ = NSApplication.shared
        let suiteName = "RadialMenuHarness.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)

        let settings = AppSettingsStore(defaults: defaults)
        let (noteVM, context) = TestSupport.makeInMemoryViewModel()
        noteVM.addNote(title: "Radial Test")
        let note = try XCTUnwrap(noteVM.selectedNote)
        let canvasVM = CanvasViewModel(settings: settings)

        let frame = NSRect(origin: .zero, size: viewportSize)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        let pdfView = NSPDFAnnotationView(frame: frame)
        pdfView.canvasVM = canvasVM
        let provider = AnnotatedPDFOverlayProvider(noteVM: noteVM, canvasVM: canvasVM)
        pdfView.overlayProvider = provider
        pdfView.radialMenuController.attach(to: pdfView, canvasVM: canvasVM, overlayProvider: provider)
        pdfView.radialMenuController.reduceMotionOverride = true

        let canvas = PageDrawingCanvas(pageIndex: 0, noteVM: noteVM, canvasVM: canvasVM)
        canvas.frame = frame
        canvas.pdfView = pdfView
        canvas.radialMenuController = pdfView.radialMenuController
        pdfView.addSubview(canvas)
        pdfView.radialMenuController.ensureOverlayMounted()

        window.contentView?.addSubview(pdfView)
        window.displayIfNeeded()

        return CanvasHarness(
            suiteName: suiteName,
            defaults: defaults,
            settings: settings,
            noteVM: noteVM,
            context: context,
            note: note,
            canvasVM: canvasVM,
            window: window,
            pdfView: pdfView,
            provider: provider,
            canvas: canvas
        )
    }

    @MainActor
    func testPenHoldDoesNotSaveStrokeAndSelectsNewToolOnRelease() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        harness.canvasVM.selectTool(.fountainPen)
        let origin = CGPoint(x: 300, y: 250)

        harness.canvas.mouseDown(with: try harness.mouseEvent(.leftMouseDown, windowPoint: origin))
        XCTAssertTrue(harness.controller.isArming)
        XCTAssertNotNil(harness.canvasVM.activeStroke)

        // 180 ms progress indicator appears.
        harness.controller.fireProgressTimerForTesting()
        XCTAssertNotNil(harness.controller.overlayView.progressOrigin)

        // 420 ms hold opens radial menu and clears provisional stroke without saving to Core Data.
        harness.controller.fireHoldTimerForTesting()
        XCTAssertTrue(harness.controller.isOpen)
        XCTAssertNil(harness.canvasVM.activeStroke)
        XCTAssertEqual((harness.note.strokes as? Set<Stroke>)?.count ?? 0, 0)

        // Drag South (in unflipped window coords, South is -Y) -> Sector 4 (Eraser), then release.
        let southWindowPoint = CGPoint(x: origin.x, y: origin.y - 77)
        harness.canvas.mouseDragged(with: try harness.mouseEvent(.leftMouseDragged, windowPoint: southWindowPoint))
        XCTAssertEqual(harness.controller.overlayView.focusedIndex, 4)

        harness.canvas.mouseUp(with: try harness.mouseEvent(.leftMouseUp, windowPoint: southWindowPoint))
        XCTAssertEqual(harness.canvasVM.activeTool, .eraser)
        XCTAssertFalse(harness.controller.isOpen)
        XCTAssertEqual((harness.note.strokes as? Set<Stroke>)?.count ?? 0, 0)
    }

    @MainActor
    func testTabletPointPressureVariationDuringArmingKeepsHoldAndNeverSavesStroke() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        harness.settings.pressureSensitivityEnabled = true
        harness.canvasVM.selectTool(.fountainPen)

        // Use headless coordinates consistently for CGEvent tablet events (windowNumber == 0).
        let standaloneCanvas = PageDrawingCanvas(pageIndex: 0, noteVM: harness.noteVM, canvasVM: harness.canvasVM)
        standaloneCanvas.frame = NSRect(x: 0, y: 0, width: 600, height: 500)
        let controller = RadialMenuController()
        controller.canvasVM = harness.canvasVM
        controller.overlayView.frame = NSRect(x: 0, y: 0, width: 600, height: 500)
        controller.reduceMotionOverride = true
        standaloneCanvas.radialMenuController = controller

        let p0 = CGPoint(x: 300, y: 250)
        standaloneCanvas.mouseDown(with: try harness.tabletEvent(.leftMouseDown, windowPoint: p0, pressure: 0.2))
        XCTAssertTrue(controller.isArming)

        // Vary pressure within <= 5 pt tolerance: must remain arming.
        standaloneCanvas.tabletPoint(with: try harness.tabletEvent(.tabletPointer, windowPoint: CGPoint(x: 302, y: 251), pressure: 0.85))
        XCTAssertTrue(controller.isArming)

        // Hold fires -> opens menu and cancels provisional stroke/pressure without persisting anything.
        controller.fireHoldTimerForTesting()
        XCTAssertTrue(controller.isOpen)
        XCTAssertNil(harness.canvasVM.activeStroke)
        XCTAssertEqual((harness.note.strokes as? Set<Stroke>)?.count ?? 0, 0)
        controller.cancelGlobal()

        // Now verify moving > 5 pt via tabletPoint cancels arming and preserves pressure stroke on mouseUp.
        standaloneCanvas.mouseDown(with: try harness.tabletEvent(.leftMouseDown, windowPoint: p0, pressure: 0.25))
        XCTAssertTrue(controller.isArming)
        standaloneCanvas.tabletPoint(with: try harness.tabletEvent(.tabletPointer, windowPoint: CGPoint(x: 340, y: 250), pressure: 0.9))
        XCTAssertFalse(controller.isArming)
        standaloneCanvas.mouseUp(with: try harness.tabletEvent(.leftMouseUp, windowPoint: CGPoint(x: 340, y: 250), pressure: 0))

        let savedStrokes = try XCTUnwrap(harness.note.strokes as? Set<Stroke>)
        XCTAssertEqual(savedStrokes.count, 1)
        let stroke = try XCTUnwrap(savedStrokes.first)
        let samples = try XCTUnwrap(StrokePressure.samples(in: stroke.points, pointCount: 2))
        XCTAssertEqual(samples[0], 0.25, accuracy: 0.01)
        XCTAssertEqual(samples[1], 0.9, accuracy: 0.01)
    }

    @MainActor
    func testEraserHoldDoesNotEraseWhileTapAndDragDoErase() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        func addStroke(at point: CGPoint) throws -> Stroke {
            let stroke = Stroke(context: harness.context)
            stroke.id = UUID()
            stroke.points = "\(point.x),\(point.y);\(point.x + 10),\(point.y)"
            stroke.width = 4
            stroke.color = "#000000"
            stroke.pageIndex = 0
            stroke.createdAt = Date()
            stroke.note = harness.note
            try harness.context.save()
            return stroke
        }

        let target = CGPoint(x: 300, y: 250)
        _ = try addStroke(at: target)
        harness.canvasVM.selectTool(.eraser)

        // 1. Hold 420 ms on top of stroke -> must NOT erase.
        harness.canvas.mouseDown(with: try harness.mouseEvent(.leftMouseDown, windowPoint: target))
        XCTAssertTrue(harness.controller.isArming)
        XCTAssertEqual((harness.note.strokes as? Set<Stroke>)?.count, 1)
        // Small jitter within 5 pt still does NOT erase.
        harness.canvas.mouseDragged(with: try harness.mouseEvent(.leftMouseDragged, windowPoint: CGPoint(x: target.x + 2, y: target.y)))
        XCTAssertEqual((harness.note.strokes as? Set<Stroke>)?.count, 1)

        harness.controller.fireHoldTimerForTesting()
        XCTAssertTrue(harness.controller.isOpen)
        XCTAssertEqual((harness.note.strokes as? Set<Stroke>)?.count, 1)
        // Dismiss outside.
        harness.canvas.mouseUp(with: try harness.mouseEvent(.leftMouseUp, windowPoint: CGPoint(x: 50, y: 50)))
        XCTAssertEqual((harness.note.strokes as? Set<Stroke>)?.count, 1)

        // 2. Short tap (< 420 ms) -> executes deferred eraseAt(origin) and erases stroke.
        harness.canvas.mouseDown(with: try harness.mouseEvent(.leftMouseDown, windowPoint: target))
        XCTAssertEqual((harness.note.strokes as? Set<Stroke>)?.count, 1) // Deferred during arming
        harness.canvas.mouseUp(with: try harness.mouseEvent(.leftMouseUp, windowPoint: target))
        XCTAssertEqual((harness.note.strokes as? Set<Stroke>)?.count ?? 0, 0)

        // 3. Drag > 5 pt -> commits deferred eraseAt(origin) even if drag moves away from stroke.
        _ = try addStroke(at: target)
        harness.canvas.mouseDown(with: try harness.mouseEvent(.leftMouseDown, windowPoint: target))
        XCTAssertEqual((harness.note.strokes as? Set<Stroke>)?.count, 1)
        harness.canvas.mouseDragged(with: try harness.mouseEvent(.leftMouseDragged, windowPoint: CGPoint(x: target.x + 40, y: target.y)))
        XCTAssertEqual((harness.note.strokes as? Set<Stroke>)?.count ?? 0, 0)
        harness.canvas.mouseUp(with: try harness.mouseEvent(.leftMouseUp, windowPoint: CGPoint(x: target.x + 40, y: target.y)))
    }

    @MainActor
    func testShapeHoldDoesNotPersistShapeObject() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        harness.canvasVM.selectTool(.shape)
        let origin = CGPoint(x: 280, y: 240)
        harness.canvas.mouseDown(with: try harness.mouseEvent(.leftMouseDown, windowPoint: origin))
        XCTAssertTrue(harness.controller.isArming)

        harness.controller.fireHoldTimerForTesting()
        XCTAssertTrue(harness.controller.isOpen)
        harness.canvas.mouseUp(with: try harness.mouseEvent(.leftMouseUp, windowPoint: CGPoint(x: 40, y: 40)))
        XCTAssertEqual((harness.note.shapes as? Set<ShapeObject>)?.count ?? 0, 0)
    }

    @MainActor
    func testTextToolHoldDoesNotCreateTextBoxWhileTapDoesAndActiveEditorBlocksArming() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        harness.canvasVM.selectTool(.textBox)
        let origin = CGPoint(x: 300, y: 250)

        // 1. Hold 420 ms -> does NOT open TextBlockEditorOverlay or create TextBlock.
        harness.canvas.mouseDown(with: try harness.mouseEvent(.leftMouseDown, windowPoint: origin))
        XCTAssertTrue(harness.controller.isArming)
        XCTAssertNil(harness.canvas.activeTextEditor)

        harness.controller.fireHoldTimerForTesting()
        XCTAssertTrue(harness.controller.isOpen)
        XCTAssertNil(harness.canvas.activeTextEditor)
        XCTAssertEqual((harness.note.textBlocks as? Set<TextBlock>)?.count ?? 0, 0)
        harness.canvas.mouseUp(with: try harness.mouseEvent(.leftMouseUp, windowPoint: CGPoint(x: 40, y: 40)))
        XCTAssertNil(harness.canvas.activeTextEditor)

        // 2. Short tap (< 420 ms) -> commits deferred handleTextBoxMouseDown and opens editor.
        harness.canvas.mouseDown(with: try harness.mouseEvent(.leftMouseDown, windowPoint: origin))
        XCTAssertNil(harness.canvas.activeTextEditor)
        harness.canvas.mouseUp(with: try harness.mouseEvent(.leftMouseUp, windowPoint: origin))
        XCTAssertNotNil(harness.canvas.activeTextEditor)

        // 3. While activeTextEditor != nil, clicking does NOT enter arming.
        harness.canvas.mouseDown(with: try harness.mouseEvent(.leftMouseDown, windowPoint: CGPoint(x: 100, y: 100)))
        XCTAssertFalse(harness.controller.isArming)
    }

    @MainActor
    func testSelectionToolRestoresSelectionOnHoldAndSkipsArmingOnResizeHandle() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        let shape = ShapeObject(context: harness.context)
        shape.id = UUID()
        shape.kind = ShapeKind.line.rawValue
        shape.points = "100.0,100.0;200.0,100.0"
        shape.strokeWidth = 3
        shape.strokeColor = "#000000"
        shape.pageIndex = 0
        shape.createdAt = Date()
        shape.note = harness.note
        try harness.context.save()

        harness.canvasVM.selectTool(.select)
        harness.canvasVM.setSelection([.shape(shape.id)], pageIndex: 0)

        // 1. Hold in empty area -> clears temporarily during marquee start, then hold restores original selection.
        let emptyOrigin = CGPoint(x: 350, y: 300)
        harness.canvas.mouseDown(with: try harness.mouseEvent(.leftMouseDown, windowPoint: emptyOrigin))
        XCTAssertTrue(harness.controller.isArming)

        harness.controller.fireHoldTimerForTesting()
        XCTAssertTrue(harness.controller.isOpen)
        XCTAssertEqual(harness.canvasVM.selectedObjects, [.shape(shape.id)])
        XCTAssertEqual(harness.canvasVM.selectedPageIndexForSelection, 0)
        XCTAssertEqual(shape.points, "100.0,100.0;200.0,100.0")
        harness.controller.cancelGlobal(restoreFocus: true)

        // 2. Press directly on shape resize handle (100, 100) -> must NOT enter arming.
        harness.canvas.mouseDown(with: try harness.mouseEvent(.leftMouseDown, windowPoint: CGPoint(x: 100, y: 100)))
        XCTAssertFalse(harness.controller.isArming)
    }

    @MainActor
    func testReadingModeDoesNotIntercept() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        harness.canvasVM.enableReadingMode()
        XCTAssertFalse(harness.canvasVM.isDrawingMode)

        harness.canvas.mouseDown(with: try harness.mouseEvent(.leftMouseDown, windowPoint: CGPoint(x: 300, y: 250)))
        XCTAssertFalse(harness.controller.isArming)
        XCTAssertFalse(harness.controller.isOpen)
    }

    @MainActor
    func testQuickToolsMenuCommandKeyboardPriorityVoiceOverAndFocusRestoration() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        // Select a stroke so we can verify radial menu keyboard priority beats selection nudge/clear.
        let stroke = Stroke(context: harness.context)
        stroke.id = UUID()
        stroke.points = "150.0,150.0;190.0,150.0"
        stroke.width = 3
        stroke.color = "#000000"
        stroke.pageIndex = 0
        stroke.createdAt = Date()
        stroke.note = harness.note
        try harness.context.save()

        harness.canvasVM.selectTool(.pencil) // index 2
        harness.canvasVM.setSelection([.stroke(stroke.id)], pageIndex: 0)

        // Open via "Ferramentas rápidas" command -> latched focusing active tool (index 2).
        harness.controller.openFromMenuCommand()
        XCTAssertEqual(
            harness.controller.phase,
            .openLatched(center: CGPoint(x: 300, y: 250), focusedIndex: 2, ignoringNextMouseUp: false)
        )
        XCTAssertEqual(harness.controller.lastAccessibilityAnnouncement, "Ferramentas rápidas, Lápis, selecionado")

        // Right arrow moves to index 3 (Marca-texto) and does NOT nudge the selected stroke.
        harness.pdfView.keyDown(with: try harness.keyEvent(keyCode: 124))
        XCTAssertEqual(harness.controller.overlayView.focusedIndex, 3)
        XCTAssertEqual(stroke.points, "150.0,150.0;190.0,150.0")
        XCTAssertEqual(harness.controller.lastAccessibilityAnnouncement, "Marca-texto")

        // Return confirms Marca-texto, closes menu, and returns focus to NSPDFAnnotationView.
        harness.pdfView.keyDown(with: try harness.keyEvent(keyCode: 36, characters: "\r"))
        XCTAssertEqual(harness.canvasVM.activeTool, .highlighter)
        XCTAssertFalse(harness.controller.isOpen)
        XCTAssertTrue(harness.window.firstResponder === harness.pdfView)
        XCTAssertEqual(harness.canvasVM.selectedObjects, [.stroke(stroke.id)])

        // Re-open and press Esc -> closes menu, keeps selection intact, restores focus to NSPDFAnnotationView.
        harness.controller.openFromMenuCommand()
        harness.pdfView.keyDown(with: try harness.keyEvent(keyCode: 53))
        XCTAssertFalse(harness.controller.isOpen)
        XCTAssertEqual(harness.canvasVM.selectedObjects, [.stroke(stroke.id)])
        XCTAssertTrue(harness.window.firstResponder === harness.pdfView)
    }

    @MainActor
    func testNativeNSMenuFallbackForSmallViewportAndEnlargedCenterText() throws {
        // 1. Small viewport (< 232x232) falls back to native NSMenu with 8 items + checkmark on active tool.
        let smallHarness = try makeHarness(viewportSize: CGSize(width: 220, height: 400))
        defer { smallHarness.cleanup() }

        smallHarness.canvasVM.selectTool(.eraser)
        var presentedCount = 0
        smallHarness.controller.nativeMenuPresenter = { _, _, _ in
            presentedCount += 1
        }
        smallHarness.controller.openFromMenuCommand()

        XCTAssertEqual(presentedCount, 1)
        XCTAssertFalse(smallHarness.controller.isOpen)
        let menu = try XCTUnwrap(smallHarness.controller.lastPresentedNativeMenu)
        XCTAssertEqual(menu.items.count, 8)
        XCTAssertEqual(menu.items.map(\.title), RadialMenuConfig.defaultItems.map(\.title))
        XCTAssertEqual(menu.items[4].state, .on)
        XCTAssertEqual(menu.items.filter { $0.state == .on }.count, 1)

        // Triggering menu item action switches tool.
        let shapeItem = menu.items[5]
        _ = shapeItem.target?.perform(shapeItem.action, with: shapeItem)
        XCTAssertEqual(smallHarness.canvasVM.activeTool, .shape)

        // 2. Enlarged center text exceeding 2 lines also falls back to NSMenu even in a large viewport.
        let largeHarness = try makeHarness(viewportSize: CGSize(width: 800, height: 600))
        defer { largeHarness.cleanup() }

        XCTAssertTrue(
            RadialMenuOverlayView.centerLabelsFitInTwoLines(
                items: RadialMenuConfig.defaultItems,
                font: NSFont.systemFont(ofSize: 13, weight: .semibold)
            )
        )
        let enlargedFont = NSFont.systemFont(ofSize: 24, weight: .semibold)
        XCTAssertFalse(
            RadialMenuOverlayView.centerLabelsFitInTwoLines(
                items: RadialMenuConfig.defaultItems,
                font: enlargedFont
            )
        )

        var overflowPresented = false
        largeHarness.controller.centerFontOverride = enlargedFont
        largeHarness.controller.nativeMenuPresenter = { _, _, _ in
            overflowPresented = true
        }
        largeHarness.controller.openFromMenuCommand()
        XCTAssertTrue(overflowPresented)
        XCTAssertFalse(largeHarness.controller.isOpen)
    }

    @MainActor
    func testGlobalCancellationsViaRightClickWindowResignScrollZoomAndPreferenceDisableAndOverlayDrawing() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        // Wire coordinator observers (zoom, page, reading mode, preference disable).
        let coordinator = PDFAnnotationCanvasView.Coordinator(noteVM: harness.noteVM, canvasVM: harness.canvasVM)
        coordinator.pdfView = harness.pdfView
        let scaleObs = NotificationCenter.default.addObserver(
            forName: .PDFViewScaleChanged,
            object: harness.pdfView,
            queue: .main
        ) { [weak pdfView = harness.pdfView] _ in
            MainActor.assumeIsolated {
                pdfView?.radialMenuController.cancelGlobal(restoreFocus: false)
            }
        }
        coordinator.notificationObservers.append(scaleObs)
        defer { coordinator.teardown() }

        // 1. Right-click cancels open radial menu immediately without popping a context menu.
        harness.controller.openFromMenuCommand()
        XCTAssertTrue(harness.controller.isOpen)
        harness.pdfView.rightMouseDown(with: try harness.mouseEvent(.rightMouseDown, windowPoint: CGPoint(x: 300, y: 250)))
        XCTAssertFalse(harness.controller.isOpen)

        // 2. Window resigning key cancels open radial menu.
        harness.controller.openFromMenuCommand()
        XCTAssertTrue(harness.controller.isOpen)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: harness.window)
        XCTAssertFalse(harness.controller.isOpen)

        // 3. Scroll bounds change on PDFView's internal clipView cancels open radial menu.
        harness.pdfView.installScrollObserverIfNeeded()
        if let scrollView = harness.pdfView.subviews.compactMap({ $0 as? NSScrollView }).first {
            harness.controller.openFromMenuCommand()
            XCTAssertTrue(harness.controller.isOpen)
            NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
            XCTAssertFalse(harness.controller.isOpen)
        }

        // 4. Zoom notification cancels open radial menu.
        harness.controller.openFromMenuCommand()
        XCTAssertTrue(harness.controller.isOpen)
        NotificationCenter.default.post(name: .PDFViewScaleChanged, object: harness.pdfView)
        XCTAssertFalse(harness.controller.isOpen)

        // 5. Switching to reading mode cancels open radial menu.
        harness.controller.openFromMenuCommand()
        XCTAssertTrue(harness.controller.isOpen)
        harness.canvasVM.enableReadingMode()
        XCTAssertFalse(harness.controller.isOpen)

        // 6. Disabling radialMenuEnabled preference cancels open radial menu.
        harness.canvasVM.selectTool(.fountainPen)
        harness.controller.openFromMenuCommand()
        XCTAssertTrue(harness.controller.isOpen)
        harness.settings.radialMenuEnabled = false
        XCTAssertFalse(harness.controller.isOpen)
        harness.settings.radialMenuEnabled = true

        // 7. Exercise rendering with Increase Contrast + Reduce Motion modes.
        harness.controller.increaseContrastOverride = true
        harness.controller.reduceMotionOverride = true
        harness.controller.openFromMenuCommand()
        let rep = try XCTUnwrap(harness.controller.overlayView.bitmapImageRepForCachingDisplay(in: harness.controller.overlayView.bounds))
        harness.controller.overlayView.cacheDisplay(in: harness.controller.overlayView.bounds, to: rep)
        XCTAssertEqual(rep.pixelsWide, Int(harness.controller.overlayView.bounds.width))
    }
}
