import AppKit
import CoreData
import XCTest

final class StrokePressureTests: XCTestCase {
    func testRewritingPointsPreservesMatchingSamples() {
        let original = StrokePressure.storing([0.2, 0.8], in: "1.0,2.0;3.0,4.0")
        let rewritten = StrokePressure.rewritingPoints(
            "10.0,20.0;30.0,40.0",
            preservingPressureFrom: original,
            pointCount: 2
        )
        XCTAssertEqual(StrokePressure.samples(in: rewritten, pointCount: 2), [0.2, 0.8])
        XCTAssertTrue(rewritten.hasSuffix(";pressure-v1:0.2|0.8"))
    }

    func testRewritingPointsSkipsWhenSampleCountMismatches() {
        let original = StrokePressure.storing([0.5], in: "1.0,2.0;3.0,4.0")
        let plain = "10.0,20.0;30.0,40.0"
        XCTAssertEqual(
            StrokePressure.rewritingPoints(plain, preservingPressureFrom: original, pointCount: 2),
            plain
        )
    }

    func testRewritingPointsLeavesLegacyCoordinatesUntouched() {
        let legacy = "50.0,60.0;70.0,80.0"
        XCTAssertEqual(
            StrokePressure.rewritingPoints("10.0,20.0;30.0,40.0", preservingPressureFrom: legacy, pointCount: 2),
            "10.0,20.0;30.0,40.0"
        )
    }

    func testPreferenceDefaultsOffPersistsAndResets() throws {
        let suite = "StrokePressureTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettingsStore(defaults: defaults)
        XCTAssertFalse(settings.pressureSensitivityEnabled)
        settings.pressureSensitivityEnabled = true
        let reloaded = AppSettingsStore(defaults: defaults)
        XCTAssertTrue(reloaded.pressureSensitivityEnabled)
        reloaded.resetAll()
        XCTAssertFalse(AppSettingsStore(defaults: defaults).pressureSensitivityEnabled)
    }

    func testLegacyStrokeRendersIdenticallyToPreRefactorPath() throws {
        /// Baseline from `origin/main` at e09391e (`PDFAnnotationCanvasView.renderStrokes`).
        func renderLegacyBaseline(points: String, width: CGFloat, color: NSColor, into context: CGContext) {
            let decoded = deserializeStrokePoints(points)
            guard !decoded.isEmpty else { return }
            context.saveGState()
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setStrokeColor(color.cgColor)
            context.beginPath()
            context.move(to: decoded[0])
            for point in decoded.dropFirst() {
                context.addLine(to: point)
            }
            context.strokePath()
            context.restoreGState()
        }

        func rasterize(width: Int, height: Int, draw: (CGContext) -> Void) throws -> [UInt8] {
            let context = try XCTUnwrap(CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.setFillColor(NSColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            draw(context)
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            return Array(UnsafeBufferPointer(start: bytes, count: width * height * 4))
        }

        let fixtures: [(String, CGFloat, NSColor, String)] = [
            ("10.0,20.0;30.0,40.0;55.5,12.0", 3, .black, "#000000"),
            ("10.0,20.0;30.0,40.0;55.5,12.0", 12, .red, "#FF0000"),
            ("80,10;120,90;40,70", 6, NSColor(calibratedRed: 0.1, green: 0.4, blue: 0.9, alpha: 1), "#1A66E6"),
        ]

        for (points, width, color, colorHex) in fixtures {
            let (model, context) = TestSupport.makeInMemoryViewModel()
            model.addNote(title: "Export")
            let note = try XCTUnwrap(model.selectedNote)
            let stroke = Stroke(context: context)
            stroke.id = UUID()
            stroke.points = points
            stroke.width = Float(width)
            stroke.color = colorHex
            stroke.pageIndex = 0
            stroke.createdAt = Date()
            stroke.note = note
            try context.save()
            XCTAssertEqual((note.strokes as? Set<Stroke>)?.count, 1)
            XCTAssertEqual(stroke.points, points)
            XCTAssertEqual(Double(stroke.width), Double(width), accuracy: 0.01)
            let resolvedColor = NSColor(hex: colorHex) ?? color

            let baseline = try rasterize(width: 200, height: 120) { bitmap in
                renderLegacyBaseline(points: points, width: width, color: resolvedColor, into: bitmap)
            }
            let exported = try rasterize(width: 200, height: 120) { bitmap in
                renderStrokes(for: note, pageIndex: 0, into: bitmap)
            }
            XCTAssertEqual(baseline, exported, "Legacy export bitmap mismatch for width \(width)")
        }
    }

    /// Baseline copied verbatim from `origin/main` (`PageDrawingCanvas.draw` legacy NSBezierPath loop).
    @MainActor
    private func drawMainLegacyOnScreenStrokes(_ strokes: [Stroke], path: NSBezierPath) {
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        for stroke in strokes {
            let points = deserializeStrokePoints(stroke.points)
            guard !points.isEmpty else { continue }

            if let color = NSColor(hex: stroke.color) {
                color.setStroke()
            } else {
                NSColor.black.setStroke()
            }

            path.removeAllPoints()
            path.lineWidth = CGFloat(stroke.width)
            path.move(to: points[0])
            for i in 1..<points.count {
                path.line(to: points[i])
            }
            path.stroke()
        }
    }

    @MainActor
    func testOnScreenLegacyStrokesMatchMainBezierDrawingFlippedAndUnflipped() throws {
        _ = NSApplication.shared
        let (model, context) = TestSupport.makeInMemoryViewModel()
        model.addNote(title: "Tela")
        let note = try XCTUnwrap(model.selectedNote)
        note.gridStyle = GridStyle.none.rawValue
        let canvasVM = CanvasViewModel()
        canvasVM.isDrawingMode = true
        canvasVM.clearSelection()

        let fixtures: [(String, Float, String)] = [
            ("10.0,20.0;90.0,40.0;120.0,30.0", 3, "#000000"),
            ("20.0,80.0;100.0,80.0", 12, "#FF0000"),
            ("40.0,10.0;80.0,10.0;60.0,70.0", 6, "#3366CC"),
            ("55.5,12.0", 4, "#00AA00"),
        ]

        final class ParityCanvas: PageDrawingCanvas {
            var flippedCoordinates = false
            override var isFlipped: Bool { flippedCoordinates }
        }

        var strokes: [Stroke] = []
        for (points, width, colorHex) in fixtures {
            let stroke = Stroke(context: context)
            stroke.id = UUID()
            stroke.points = points
            stroke.width = width
            stroke.color = colorHex
            stroke.pageIndex = 0
            stroke.createdAt = Date()
            stroke.note = note
            strokes.append(stroke)
        }
        try context.save()

        func rasterizeDraw(_ draw: () -> Void, flipped: Bool) throws -> [UInt8] {
            let size = NSSize(width: 220, height: 180)
            let rep = try XCTUnwrap(NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(size.width),
                pixelsHigh: Int(size.height),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ))
            rep.size = size
            let graphicsContext = NSGraphicsContext(bitmapImageRep: rep)
            graphicsContext?.imageInterpolation = .none
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphicsContext
            if flipped {
                var transform = AffineTransform(translationByX: 0, byY: size.height)
                transform.scale(x: 1, y: -1)
                NSAffineTransform(transform: transform).concat()
            }
            NSColor.white.setFill()
            NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()
            draw()
            NSGraphicsContext.restoreGraphicsState()
            let bytes = try XCTUnwrap(rep.bitmapData)
            return Array(UnsafeBufferPointer(start: bytes, count: Int(size.width * size.height * 4)))
        }

        for flipped in [false, true] {
            let canvas = ParityCanvas(pageIndex: 0, noteVM: model, canvasVM: canvasVM)
            canvas.flippedCoordinates = flipped
            canvas.frame = NSRect(x: 0, y: 0, width: 220, height: 180)

            let production = try rasterizeDraw({ canvas.draw(canvas.bounds) }, flipped: flipped)
            let baseline = try rasterizeDraw({
                let path = NSBezierPath()
                drawMainLegacyOnScreenStrokes(strokes, path: path)
            }, flipped: flipped)
            XCTAssertEqual(production, baseline, "On-screen mismatch (flipped=\(flipped))")
        }
    }

    @MainActor
    func testTabletZeroPressureStartsCaptureAndPersistsSamples() throws {
        _ = NSApplication.shared
        let suite = "StrokePressureTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettingsStore(defaults: defaults)
        settings.pressureSensitivityEnabled = true
        let tools = CanvasViewModel(settings: settings)
        let (model, _) = TestSupport.makeInMemoryViewModel()
        model.addNote(title: "Pressão zero")
        let canvas = PageDrawingCanvas(pageIndex: 0, noteVM: model, canvasVM: tools)

        func tabletEvent(_ type: CGEventType, x: CGFloat, pressure: Double) throws -> NSEvent {
            let event = try XCTUnwrap(CGEvent(
                mouseEventSource: nil, mouseType: .leftMouseDown,
                mouseCursorPosition: CGPoint(x: x, y: 30), mouseButton: .left
            ))
            event.type = type
            event.setIntegerValueField(.mouseEventSubtype, value: 1)
            event.setIntegerValueField(.tabletEventDeviceID, value: 7)
            event.setDoubleValueField(.tabletEventPointPressure, value: pressure)
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }

        canvas.mouseDown(with: try tabletEvent(.leftMouseDown, x: 20, pressure: 0))
        canvas.mouseDragged(with: try tabletEvent(.leftMouseDragged, x: 60, pressure: 0.5))
        canvas.mouseDragged(with: try tabletEvent(.leftMouseDragged, x: 100, pressure: 0.8))
        canvas.mouseUp(with: try tabletEvent(.leftMouseUp, x: 100, pressure: 0))

        let stroke = try XCTUnwrap((model.selectedNote?.strokes as? Set<Stroke>)?.first)
        let samples = try XCTUnwrap(StrokePressure.samples(in: stroke.points, pointCount: 3))
        XCTAssertEqual(samples[0], 0, accuracy: 0.001)
        XCTAssertEqual(samples[1], 0.5, accuracy: 0.001)
        XCTAssertEqual(samples[2], 0.8, accuracy: 0.001)
    }

    @MainActor
    func testPlainMouseStrokeStoresCoordinatesOnlyWithPressureSettingOnOrOff() throws {
        _ = NSApplication.shared
        let suite = "StrokePressureTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettingsStore(defaults: defaults)
        let (model, _) = TestSupport.makeInMemoryViewModel()
        model.addNote(title: "Mouse")
        let note = try XCTUnwrap(model.selectedNote)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled], backing: .buffered, defer: false
        )

        func drawStroke(settingEnabled: Bool) throws -> String {
            settings.pressureSensitivityEnabled = settingEnabled
            let tools = CanvasViewModel(settings: settings)
            tools.selectTool(.fountainPen)
            let canvas = PageDrawingCanvas(pageIndex: 0, noteVM: model, canvasVM: tools)
            window.contentView?.subviews.forEach { $0.removeFromSuperview() }
            window.contentView?.addSubview(canvas)

            func mouseEvent(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(
                    with: type,
                    location: CGPoint(x: x, y: 40),
                    modifierFlags: [],
                    timestamp: 0,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: 1,
                    pressure: 1
                ))
            }

            canvas.mouseDown(with: try mouseEvent(.leftMouseDown, x: 30))
            canvas.mouseDragged(with: try mouseEvent(.leftMouseDragged, x: 90))
            canvas.mouseUp(with: try mouseEvent(.leftMouseUp, x: 90))
            let stroke = try XCTUnwrap((note.strokes as? Set<Stroke>)?.sorted { $0.createdAt < $1.createdAt }.last)
            return stroke.points
        }

        let expected = "30.0,40.0;90.0,40.0"
        let offPoints = try drawStroke(settingEnabled: false)
        let onPoints = try drawStroke(settingEnabled: true)
        for stored in [offPoints, onPoints] {
            XCTAssertFalse(stored.contains(";pressure-v1:"), "Mouse stroke must not persist pressure suffix: \(stored)")
            XCTAssertEqual(stored, expected)
            XCTAssertEqual(deserializeStrokePoints(stored).count, 2)
        }
    }

    func testMouseEventPressureIsIgnored() throws {
        let mouse = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0.6
        ))
        XCTAssertGreaterThan(mouse.pressure, 0)
        XCTAssertNil(TabletPressureSample(event: mouse))
    }

    @MainActor
    func testTabletMouseEventsPersistSamplesUsingPreferenceAtMouseDown() throws {
        _ = NSApplication.shared
        let suite = "StrokePressureTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettingsStore(defaults: defaults)
        let tools = CanvasViewModel(settings: settings)
        let (model, _) = TestSupport.makeInMemoryViewModel()
        model.addNote(title: "Mesa digitalizadora")
        let note = try XCTUnwrap(model.selectedNote)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let canvas = PageDrawingCanvas(pageIndex: 0, noteVM: model, canvasVM: tools)
        window.contentView?.addSubview(canvas)

        func tabletEvent(_ type: CGEventType, x: CGFloat, pressure: Double) throws -> NSEvent {
            let event = try XCTUnwrap(CGEvent(
                mouseEventSource: nil, mouseType: type,
                mouseCursorPosition: CGPoint(x: x, y: 30), mouseButton: .left
            ))
            event.setIntegerValueField(.mouseEventSubtype, value: 1) // kCGEventMouseSubtypeTabletPoint
            event.setIntegerValueField(.tabletEventDeviceID, value: 42)
            if type == .leftMouseDragged {
                event.setDoubleValueField(.mouseEventPressure, value: pressure)
            } else {
                event.setDoubleValueField(.tabletEventPointPressure, value: pressure)
            }
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }

        let down = try tabletEvent(.leftMouseDown, x: 30, pressure: 0.25)
        let drag = try tabletEvent(.leftMouseDragged, x: 80, pressure: 0.75)
        let up = try tabletEvent(.leftMouseUp, x: 80, pressure: 0)
        let dragWithoutPressure = try tabletEvent(.leftMouseDragged, x: 80, pressure: 0)
        XCTAssertEqual(try XCTUnwrap(TabletPressureSample(event: dragWithoutPressure)?.value), 0, accuracy: 0.001)
        settings.pressureSensitivityEnabled = true
        canvas.mouseDown(with: down)
        settings.pressureSensitivityEnabled = false
        canvas.mouseDragged(with: drag)
        canvas.mouseUp(with: up)

        canvas.mouseDown(with: down)
        settings.pressureSensitivityEnabled = true
        canvas.mouseDragged(with: drag)
        canvas.mouseUp(with: up)

        let strokes = try XCTUnwrap(note.strokes as? Set<Stroke>).sorted { $0.createdAt < $1.createdAt }
        XCTAssertEqual(strokes.count, 2)
        let first = try XCTUnwrap(strokes.first)
        let last = try XCTUnwrap(strokes.last)
        let samples = try XCTUnwrap(StrokePressure.samples(in: first.points, pointCount: 2))
        XCTAssertEqual(samples[0], 0.25, accuracy: 0.001)
        XCTAssertEqual(samples[1], 0.75, accuracy: 0.002)
        XCTAssertNil(StrokePressure.samples(in: last.points, pointCount: 2))
    }

    @MainActor
    func testNativeTabletPointUpdatesPressureWithoutMouseMovement() throws {
        _ = NSApplication.shared
        let suite = "StrokePressureTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettingsStore(defaults: defaults)
        settings.pressureSensitivityEnabled = true
        let (model, _) = TestSupport.makeInMemoryViewModel()
        let tools = CanvasViewModel(settings: settings)
        model.addNote(title: "Ponta parada")
        let canvas = PageDrawingCanvas(pageIndex: 0, noteVM: model, canvasVM: tools)

        func event(_ type: CGEventType, pressure: Double) throws -> NSEvent {
            let cgEvent = try XCTUnwrap(CGEvent(
                mouseEventSource: nil, mouseType: .leftMouseDown,
                mouseCursorPosition: CGPoint(x: 30, y: 30), mouseButton: .left
            ))
            cgEvent.type = type
            cgEvent.setIntegerValueField(.mouseEventSubtype, value: 1)
            cgEvent.setIntegerValueField(.tabletEventDeviceID, value: 42)
            cgEvent.setDoubleValueField(.tabletEventPointPressure, value: pressure)
            return try XCTUnwrap(NSEvent(cgEvent: cgEvent))
        }

        canvas.mouseDown(with: try event(.leftMouseDown, pressure: 0.25))
        canvas.tabletPoint(with: try event(.tabletPointer, pressure: 0.8))
        canvas.mouseUp(with: try event(.leftMouseUp, pressure: 0))

        let strokes = try XCTUnwrap(model.selectedNote?.strokes as? Set<Stroke>)
        let stroke = try XCTUnwrap(strokes.first)
        let samples = try XCTUnwrap(StrokePressure.samples(in: stroke.points, pointCount: 1))
        XCTAssertEqual(samples[0], 0.8, accuracy: 0.002)
    }

    @MainActor
    func testInterleavedTabletPointAtMovedPositionPreservesInitialPressureWithoutDuplication() throws {
        _ = NSApplication.shared
        let suite = "StrokePressureTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettingsStore(defaults: defaults)
        settings.pressureSensitivityEnabled = true
        let (model, _) = TestSupport.makeInMemoryViewModel()
        let tools = CanvasViewModel(settings: settings)
        model.addNote(title: "Intercalação tablet")
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let canvas = PageDrawingCanvas(pageIndex: 0, noteVM: model, canvasVM: tools)
        window.contentView?.addSubview(canvas)

        func makeEvent(_ type: CGEventType, location: CGPoint, pressure: Double) throws -> NSEvent {
            let cgEvent = try XCTUnwrap(CGEvent(
                mouseEventSource: nil, mouseType: .leftMouseDown,
                mouseCursorPosition: location, mouseButton: .left
            ))
            cgEvent.type = type
            cgEvent.setIntegerValueField(.mouseEventSubtype, value: 1)
            cgEvent.setIntegerValueField(.tabletEventDeviceID, value: 42)
            cgEvent.setDoubleValueField(.tabletEventPointPressure, value: pressure)
            return try XCTUnwrap(NSEvent(cgEvent: cgEvent))
        }

        let pointA = CGPoint(x: 30, y: 30)
        let pointB = CGPoint(x: 90, y: 50)
        canvas.mouseDown(with: try makeEvent(.leftMouseDown, location: pointA, pressure: 0.25))
        canvas.tabletPoint(with: try makeEvent(.tabletPointer, location: pointB, pressure: 0.8))
        canvas.mouseDragged(with: try makeEvent(.leftMouseDragged, location: pointB, pressure: 0.8))
        canvas.mouseUp(with: try makeEvent(.leftMouseUp, location: pointB, pressure: 0))

        let strokes = try XCTUnwrap(model.selectedNote?.strokes as? Set<Stroke>)
        let stroke = try XCTUnwrap(strokes.first)
        let points = deserializeStrokePoints(stroke.points)
        XCTAssertEqual(points.count, 2)
        let samples = try XCTUnwrap(StrokePressure.samples(in: stroke.points, pointCount: 2))
        XCTAssertEqual(samples[0], 0.25, accuracy: 0.002)
        XCTAssertEqual(samples[1], 0.8, accuracy: 0.002)
    }

    func testSharpTurnPressureOutlineUsesRoundJoinWithoutMiterSpike() throws {
        let width = 100
        let height = 100
        let bitmap = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let points = [CGPoint(x: 10, y: 40), CGPoint(x: 50, y: 40), CGPoint(x: 30, y: 70)]
        let pressure: [CGFloat] = [1.0, 1.0, 1.0]
        FreehandStrokeRenderer.draw(
            points: points,
            pressure: pressure,
            width: 12,
            color: NSColor(calibratedRed: 0, green: 0, blue: 0, alpha: 0.5),
            into: bitmap
        )

        let bytes = try XCTUnwrap(bitmap.data).assumingMemoryBound(to: UInt8.self)
        func distanceToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
            let abx = b.x - a.x
            let aby = b.y - a.y
            let lengthSquared = abx * abx + aby * aby
            guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
            let t = max(0, min(1, ((p.x - a.x) * abx + (p.y - a.y) * aby) / lengthSquared))
            return hypot(p.x - (a.x + t * abx), p.y - (a.y + t * aby))
        }

        var maxDistance: CGFloat = 0
        var maxAlpha: UInt8 = 0
        for y in 0..<height {
            for x in 0..<width {
                let alpha = bytes[(y * width + x) * 4 + 3]
                if alpha > maxAlpha { maxAlpha = alpha }
                if alpha >= 60 {
                    // CGContext pixel row 0 is at y = height - 1 in Quartz coordinates.
                    let point = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(height - 1 - y) + 0.5)
                    let dist = min(
                        distanceToSegment(point, points[0], points[1]),
                        distanceToSegment(point, points[1], points[2])
                    )
                    if dist > maxDistance { maxDistance = dist }
                }
            }
        }

        XCTAssertLessThanOrEqual(maxDistance, 6.8, "Sharp turn outline spiked to \(maxDistance) pt from centerline")
        XCTAssertLessThanOrEqual(maxAlpha, 130, "Translucent ink should only be filled once (alpha=\(maxAlpha))")
    }

    func testLongPressureStrokeRendersWithoutAPathPerSample() throws {
        let bitmap = try XCTUnwrap(CGContext(
            data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let points = (0..<4_000).map { index in
            CGPoint(x: 20 + Double(index) * 0.24, y: 512 + 120 * sin(Double(index) / 200))
        }
        let pressure = (0..<4_000).map { CGFloat(0.5 + 0.4 * sin(Double($0) / 90)) }

        let start = ProcessInfo.processInfo.systemUptime
        FreehandStrokeRenderer.draw(points: points, pressure: pressure, width: 12, color: .black, into: bitmap)
        let elapsed = ProcessInfo.processInfo.systemUptime - start

        XCTAssertLessThan(elapsed, 1, "Drawing one long stroke took \(elapsed) seconds")
    }

    func testGesturePolicyAndSampleFallback() throws {
        let first = try XCTUnwrap(TabletPressureSample(deviceID: 1, value: 0.25))
        let second = try XCTUnwrap(TabletPressureSample(deviceID: 1, value: 0.8))
        var capture = StrokePressureCapture(enabled: true, tool: .fountainPen, firstSample: first)
        capture.append(second)
        XCTAssertEqual(capture.samples, [0.25, 0.8])
        capture.append(nil)
        capture.append(second)
        XCTAssertEqual(capture.samples, [0.25, 0.8, 0.8, 0.8])
        XCTAssertTrue(capture.updateLast(first))
        XCTAssertEqual(capture.samples, [0.25, 0.8, 0.8, 0.25])

        var differentDevice = StrokePressureCapture(enabled: true, tool: .fountainPen, firstSample: first)
        differentDevice.append(TabletPressureSample(deviceID: 2, value: 0.8))
        XCTAssertEqual(differentDevice.samples, [0.25, 0.25])
        XCTAssertFalse(differentDevice.updateLast(try XCTUnwrap(TabletPressureSample(deviceID: 2, value: 0.8))))

        var missingStart = StrokePressureCapture(enabled: true, tool: .fountainPen, firstSample: nil)
        missingStart.append(second)
        XCTAssertNil(missingStart.samples)
        XCTAssertNil(StrokePressureCapture(enabled: false, tool: .fountainPen, firstSample: first).samples)
        for tool in ToolType.allCases where tool != .fountainPen {
            XCTAssertNil(StrokePressureCapture(enabled: true, tool: tool, firstSample: first).samples)
        }
        XCTAssertNil(TabletPressureSample(deviceID: 1, value: .nan))
        XCTAssertNil(TabletPressureSample(deviceID: 1, value: 1.1))
    }

    func testSQLiteReopenPreservesLegacyAndPressureStrokes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("notes.sqlite")

        let coordinates = "100.1,200.2;300.3,400.4"
        let pressures: [CGFloat] = [0.2, 0.95]
        let pressurePoints = StrokePressure.storing(pressures, in: coordinates)
        XCTAssertNil(StrokePressure.samples(in: coordinates + ";pressure-v1:0.3", pointCount: 2))
        XCTAssertNil(StrokePressure.samples(in: coordinates + ";pressure-v1:0.3|nan", pointCount: 2))

        let original = try TestSupport.makeSQLiteContainer(at: storeURL)
        let context = original.viewContext
        let viewModel = NoteViewModel(context: context, coverCache: NoteCoverCache())
        viewModel.addNote(title: "Traços", content: "")
        let note = try XCTUnwrap(viewModel.notes.first)

        for (index, data) in [coordinates, pressurePoints].enumerated() {
            let stroke = Stroke(context: context)
            stroke.id = UUID()
            stroke.width = 12
            stroke.color = "#FF0000"
            stroke.createdAt = Date()
            stroke.pageIndex = Int16(index)
            stroke.points = data
            stroke.note = note
        }
        try context.save()
        context.reset()
        let originalStore = try XCTUnwrap(original.persistentStoreCoordinator.persistentStores.first)
        try original.persistentStoreCoordinator.remove(originalStore)

        let reopened = try TestSupport.makeSQLiteContainer(at: storeURL)
        let reopenedStore = try XCTUnwrap(reopened.persistentStoreCoordinator.persistentStores.first)
        defer {
            reopened.viewContext.reset()
            try? reopened.persistentStoreCoordinator.remove(reopenedStore)
        }
        let strokes = try reopened.viewContext.fetch(NSFetchRequest<Stroke>(entityName: "Stroke"))
        XCTAssertEqual(strokes.count, 2)
        let legacy = try XCTUnwrap(strokes.first { $0.pageIndex == 0 })
        let variable = try XCTUnwrap(strokes.first { $0.pageIndex == 1 })
        XCTAssertEqual(legacy.points, coordinates)
        XCTAssertNil(StrokePressure.samples(in: legacy.points, pointCount: 2))
        XCTAssertEqual(variable.points, pressurePoints)
        XCTAssertEqual(StrokePressure.samples(in: variable.points, pointCount: 2), pressures)
        XCTAssertEqual(legacy.width, variable.width)
        XCTAssertEqual(deserializeStrokePoints(variable.points), deserializeStrokePoints(coordinates))
        XCTAssertEqual(variable.note?.title, "Traços")
    }
}
