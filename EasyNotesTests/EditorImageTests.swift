import AppKit
import CoreData
import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import XCTest

final class EditorImageTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func imageData(type: UTType = .png, width: Int = 400, height: Int = 200) throws -> Data {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
                                             bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        bitmap.setFillColor(NSColor.red.cgColor)
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
        bitmap.setFillColor(NSColor.blue.cgColor)
        bitmap.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 2))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(bitmap.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func close(_ container: NSPersistentContainer) throws {
        container.viewContext.reset()
        let coordinator = container.persistentStoreCoordinator
        for store in coordinator.persistentStores { try coordinator.remove(store) }
    }

    private func pdfData(box: CGRect = CGRect(x: 40, y: 70, width: 400, height: 500),
                         rotation: Int = 90) throws -> Data {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let pdf = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: nil, nil))
        var box = box
        for _ in 0..<2 {
            pdf.beginPage(mediaBox: &box)
            pdf.setFillColor(NSColor.white.cgColor)
            pdf.fill(box)
            pdf.endPage()
        }
        pdf.closePDF()
        let document = try XCTUnwrap(PDFDocument(data: data as Data))
        document.page(at: 1)?.rotation = rotation
        return try XCTUnwrap(document.dataRepresentation())
    }

    @MainActor
    func testMigratesBaseSQLiteAndReopensImagesWithAllLegacyData() throws {
        let storeURL = try temporaryDirectory().appendingPathComponent("Base.sqlite")
        let base = CoreDataStack.makeBaseModel()
        let baseHashes = base.entityVersionHashesByName
        for entity in base.entities {
            entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
        }
        let old = NSPersistentContainer(name: "Base", managedObjectModel: base)
        let coordinator = old.persistentStoreCoordinator
        _ = try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil,
                                               at: storeURL, options: nil)
        let context = old.viewContext
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        func seed(_ entity: String, _ properties: [String: Any]) -> NSManagedObject {
            let object = NSEntityDescription.insertNewObject(forEntityName: entity, into: context)
            object.setValuesForKeys(properties)
            return object
        }
        let parent = seed("Notebook", ["id": UUID(), "name": "Pai", "colorHex": "#ABCDEF"])
        let notebook = seed("Notebook", ["id": UUID(), "name": "Filho", "parent": parent])
        let noteID = UUID()
        let strokeID = UUID()
        let shapeID = UUID()
        let originalPDF = try pdfData()
        // Large enough that Core Data writes the cover as external binary data.
        let cover = Data((0..<512_000).map { _ in UInt8.random(in: .min ... .max) })
        let note = seed("Note", [
            "id": noteID, "notebook": notebook, "title": "Legado", "content": "Texto preservado",
            "createdAt": timestamp, "updatedAt": timestamp, "pdfData": originalPDF, "pageCount": 2,
            "gridStyle": "grid", "gridColorHex": "#123456", "emoji": "📓", "coverMediaData": cover,
            "coverMediaType": UTType.png.identifier, "coverUpdatedAt": timestamp
        ])
        _ = seed("Stroke", [
            "id": strokeID, "points": "1,2;3,4", "createdAt": timestamp, "width": 13,
            "color": "#112233", "pageIndex": 1, "note": note
        ])
        _ = seed("ShapeObject", [
            "id": shapeID, "kind": "line", "points": "5,6;7,8", "createdAt": timestamp,
            "strokeColor": "#ABCDEF", "strokeWidth": 5, "pageIndex": 1, "note": note
        ])
        try context.save()
        try close(old)

        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(
            ofType: NSSQLiteStoreType, at: storeURL
        )
        XCTAssertEqual(metadata[NSStoreModelVersionHashesKey] as? [String: Data], baseHashes)
        XCTAssertFalse(TestSupport.sharedModel.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata))
        let externalFiles = FileManager.default.enumerator(atPath: storeURL.deletingLastPathComponent().path)
        XCTAssertTrue(externalFiles?.allObjects.contains { ($0 as? String)?.contains("_EXTERNAL_DATA/") == true } == true)

        let bytes = try imageData(type: .jpeg)
        func checkLegacy(_ saved: Note) {
            XCTAssertEqual(saved.id, noteID)
            XCTAssertEqual(saved.title, "Legado")
            XCTAssertEqual(saved.content, "Texto preservado")
            XCTAssertEqual(saved.notebook?.name, "Filho")
            XCTAssertEqual(saved.notebook?.parent?.colorHex, "#ABCDEF")
            XCTAssertEqual(saved.createdAt, timestamp)
            XCTAssertEqual(saved.updatedAt, timestamp)
            XCTAssertEqual(saved.pageCount, 2)
            XCTAssertEqual(saved.pdfData, originalPDF)
            XCTAssertEqual(saved.coverMediaData, cover)
            XCTAssertEqual(saved.coverMediaType, UTType.png.identifier)
            XCTAssertEqual(saved.coverUpdatedAt, timestamp)
            XCTAssertEqual(saved.emoji, "📓")
            XCTAssertEqual(saved.gridStyle, "grid")
            XCTAssertEqual(saved.gridColorHex, "#123456")
            XCTAssertEqual(saved.strokesArray.first?.id, strokeID)
            XCTAssertEqual(saved.strokesArray.first?.points, "1,2;3,4")
            XCTAssertEqual(saved.shapesArray.first?.id, shapeID)
            XCTAssertEqual(saved.shapesArray.first?.points, "5,6;7,8")
        }
        let migrated = try TestSupport.makeSQLiteContainer(at: storeURL)
        let saved = try XCTUnwrap(migrated.viewContext.fetch(NSFetchRequest<Note>(entityName: "Note")).first)
        checkLegacy(saved)
        XCTAssertEqual(saved.editorImages?.count ?? 0, 0)
        let model = NoteViewModel(context: migrated.viewContext)
        try model.insertEditorImage(data: bytes, into: saved, pageIndex: 1)
        XCTAssertEqual(saved.editorImages?.count, 1)
        try close(migrated)

        let reopened = try TestSupport.makeSQLiteContainer(at: storeURL)
        let storedNote = try XCTUnwrap(reopened.viewContext.fetch(NSFetchRequest<Note>(entityName: "Note")).first)
        checkLegacy(storedNote)
        let entry = try XCTUnwrap(storedNote.editorImages?.anyObject() as? EditorImage)
        XCTAssertEqual(entry.note.id, noteID)
        XCTAssertEqual(entry.pageIndex, 1)
        XCTAssertEqual(entry.data, bytes)
        let reopenedModel = NoteViewModel(context: reopened.viewContext)
        let page = try XCTUnwrap(reopenedModel.getPDFDocument(for: storedNote)?.page(at: 1))
        let expectedFrame = EditorImageMedia.placement(
            for: try EditorImageMedia.decode(bytes).size,
            in: page.bounds(for: .mediaBox)
        )
        XCTAssertEqual(entry.frame.origin.x, expectedFrame.origin.x, accuracy: 0.001)
        XCTAssertEqual(entry.frame.origin.y, expectedFrame.origin.y, accuracy: 0.001)
        XCTAssertEqual(entry.frame.width, expectedFrame.width, accuracy: 0.001)
        XCTAssertEqual(entry.frame.height, expectedFrame.height, accuracy: 0.001)
        reopened.viewContext.delete(storedNote)
        try reopened.viewContext.save()
        XCTAssertEqual(try reopened.viewContext.count(for: NSFetchRequest<EditorImage>(entityName: "EditorImage")), 0)
        try close(reopened)
    }

    @MainActor
    func testValidationAndReadOnlySaveLeavePendingEditsAndStoreUntouched() throws {
        let url = try temporaryDirectory().appendingPathComponent("ReadOnly.sqlite")
        let writable = try TestSupport.makeSQLiteContainer(at: url)
        let original = NoteViewModel(context: writable.viewContext)
        original.addNote(title: "No disco")
        let id = try XCTUnwrap(original.selectedNote?.id)
        try close(writable)

        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: TestSupport.sharedModel)
        _ = try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url,
                                               options: [NSReadOnlyPersistentStoreOption: true])
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        let model = NoteViewModel(context: context)
        let note = try XCTUnwrap(model.notes.first { $0.id == id })
        let related = try XCTUnwrap(model.notes.first { $0.id != id })
        let timestamp = note.updatedAt
        let pdf = note.pdfData
        note.title = "Edição pendente"
        related.content = "Outra edição pendente"
        let png = try imageData()
        let jpeg = try imageData(type: .jpeg)
        for invalid in [Data("PNG".utf8), png.prefix(png.count / 2), jpeg.dropLast(2),
                        try imageData(type: .tiff), try imageData(width: 8193, height: 1),
                        Data(count: EditorImageMedia.byteLimit + 1)] {
            XCTAssertThrowsError(try model.insertEditorImage(data: invalid, into: note, pageIndex: 0)) {
                XCTAssertTrue($0 is EditorImageImportError)
            }
        }
        XCTAssertThrowsError(try model.insertEditorImage(data: png, into: note, pageIndex: 1))
        XCTAssertThrowsError(try model.insertEditorImage(data: png, into: note, pageIndex: 0)) {
            XCTAssertFalse($0 is EditorImageImportError)
        }
        XCTAssertEqual(note.title, "Edição pendente")
        XCTAssertEqual(related.content, "Outra edição pendente")
        XCTAssertEqual(note.updatedAt, timestamp)
        XCTAssertEqual(note.pdfData, pdf)
        XCTAssertEqual(note.editorImages?.count ?? 0, 0)
        XCTAssertTrue(context.hasChanges)
        context.reset()
        let request = NSFetchRequest<Note>(entityName: "Note")
        XCTAssertEqual(try context.fetch(request).first { $0.id == id }?.title, "No disco")
        XCTAssertEqual(try context.count(for: NSFetchRequest<EditorImage>(entityName: "EditorImage")), 0)
        for store in coordinator.persistentStores { try coordinator.remove(store) }
    }

    @MainActor
    func testOverlayDrawingsAlignWithImageInThumbnailAndExportOnRotatedOffsetPage() throws {
        let (model, context) = TestSupport.makeInMemoryViewModel()
        model.addNote(title: "Duas páginas")
        let note = try XCTUnwrap(model.selectedNote)
        note.pdfData = try pdfData()
        note.pageCount = 2
        note.gridStyle = "grid"
        _ = NSApplication.shared
        try context.save()
        let document = try XCTUnwrap(model.getPDFDocument(for: note))
        let page = try XCTUnwrap(document.page(at: 1))
        let mediaBox = page.bounds(for: .mediaBox)
        // pdfData() builds pages with this media rect; map authored sample sites when PDFKit shifts origin.
        let fixtureMediaOrigin = CGPoint(x: 40, y: 70)
        func authoredPagePoint(x: CGFloat, y: CGFloat) -> CGPoint {
            CGPoint(
                x: mediaBox.origin.x + (x - fixtureMediaOrigin.x),
                y: mediaBox.origin.y + (y - fixtureMediaOrigin.y)
            )
        }

        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 720, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let pdfView = NSPDFAnnotationView()
        let tools = CanvasViewModel()
        let provider = AnnotatedPDFOverlayProvider(noteVM: model, canvasVM: tools)
        window.contentView = pdfView
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayBox = .mediaBox
        pdfView.minScaleFactor = 0.25
        pdfView.maxScaleFactor = 4
        pdfView.pageOverlayViewProvider = provider
        pdfView.document = document
        pdfView.go(to: page)
        pdfView.scaleFactor = 0.8
        pdfView.layoutDocumentView()
        window.displayIfNeeded()

        let overlay = try XCTUnwrap(provider.pdfView(pdfView, overlayViewFor: page) as? PageDrawingCanvas)
        XCTAssertTrue(overlay.window === window)
        XCTAssertEqual(pdfView.scaleFactor, 0.8, accuracy: 0.001)

        func localPoint(_ point: CGPoint) -> CGPoint {
            overlay.convert(pdfView.convert(point, from: page), from: pdfView)
        }

        func drag(from start: CGPoint, to end: CGPoint) throws {
            for (type, point) in [(NSEvent.EventType.leftMouseDown, start),
                                  (.leftMouseDragged, end), (.leftMouseUp, end)] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: overlay.convert(localPoint(point), to: nil),
                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                ))
                switch type {
                case .leftMouseDown: overlay.mouseDown(with: event)
                case .leftMouseDragged: overlay.mouseDragged(with: event)
                default: overlay.mouseUp(with: event)
                }
            }
        }

        tools.strokeColor = Color(nsColor: .green)
        tools.strokeWidth = 24
        let strokeStartPage = authoredPagePoint(x: 180, y: 320)
        try drag(from: strokeStartPage, to: authoredPagePoint(x: 300, y: 320))
        let stroke = try XCTUnwrap(note.strokesArray.first)
        XCTAssertEqual(stroke.pageIndex, 1)
        let expectedStrokeStart = localPoint(strokeStartPage)
        XCTAssertEqual(deserializeStrokePoints(stroke.points).first?.x ?? .nan, expectedStrokeStart.x, accuracy: 1)
        XCTAssertEqual(deserializeStrokePoints(stroke.points).first?.y ?? .nan, expectedStrokeStart.y, accuracy: 1)

        pdfView.scaleFactor = 1.5
        pdfView.layoutDocumentView()
        window.displayIfNeeded()
        XCTAssertEqual(pdfView.scaleFactor, 1.5, accuracy: 0.001)
        tools.activeTool = .shape
        tools.activeShapeKind = .rectangle
        tools.strokeColor = Color(nsColor: .magenta)
        tools.strokeWidth = 16
        let shapeStartPage = authoredPagePoint(x: 170, y: 265)
        try drag(from: shapeStartPage, to: authoredPagePoint(x: 240, y: 300))
        let shape = try XCTUnwrap(note.shapesArray.first)
        XCTAssertEqual(shape.pageIndex, 1)
        XCTAssertEqual(shape.kind, ShapeKind.rectangle.rawValue)
        let expectedShapeStart = localPoint(shapeStartPage)
        XCTAssertEqual(deserializeStrokePoints(shape.points).first?.x ?? .nan, expectedShapeStart.x, accuracy: 1)
        XCTAssertEqual(deserializeStrokePoints(shape.points).first?.y ?? .nan, expectedShapeStart.y, accuracy: 1)

        note.title = "Edição ainda pendente"
        let png = try imageData()
        try model.insertEditorImage(data: png, into: note, pageIndex: 1)
        XCTAssertEqual(note.title, "Edição ainda pendente")
        XCTAssertTrue(context.hasChanges)
        let persisted = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        persisted.persistentStoreCoordinator = context.persistentStoreCoordinator
        XCTAssertEqual(try (persisted.existingObject(with: note.objectID) as? Note)?.title, "Duas páginas")

        let editorEntry = try XCTUnwrap(note.editorImages?.anyObject() as? EditorImage)
        let imageFrame = editorEntry.frame
        XCTAssertNotNil(editorEntry.image)

        pdfView.layoutDocumentView()
        window.displayIfNeeded()
        overlay.needsDisplay = true
        overlay.displayIfNeeded()
        let pixelWide = max(1, Int(overlay.bounds.width.rounded(.up)))
        let pixelHigh = max(1, Int(overlay.bounds.height.rounded(.up)))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixelWide, pixelsHigh: pixelHigh,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.size = overlay.bounds.size
        let drawContext = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = drawContext
        NSColor.white.setFill()
        NSBezierPath(rect: overlay.bounds).fill()
        overlay.draw(overlay.bounds)
        NSGraphicsContext.restoreGraphicsState()
        let canvas = NSImage(size: overlay.bounds.size)
        canvas.addRepresentation(bitmap)

        func assertColor(_ color: NSColor, redMinusGreen: CGFloat? = nil,
                         blueMinusRed: CGFloat? = nil, greenMinusRed: CGFloat? = nil,
                         magentaHue: Bool = false, surface: String, label: String) {
            if let need = redMinusGreen {
                XCTAssertGreaterThan(color.redComponent - color.greenComponent, need, "\(surface) \(label)")
            }
            if let need = blueMinusRed {
                XCTAssertGreaterThan(color.blueComponent - color.redComponent, need, "\(surface) \(label)")
            }
            if let need = greenMinusRed {
                XCTAssertGreaterThan(color.greenComponent - color.redComponent, need, "\(surface) \(label)")
            }
            if magentaHue {
                XCTAssertGreaterThan(color.redComponent - color.greenComponent, 0.45, "\(surface) \(label)")
                XCTAssertGreaterThan(color.blueComponent - color.greenComponent, 0.45, "\(surface) \(label)")
            }
        }

        func assertEmbeddedEditorImageColors(surface: String) throws {
            let cgImage = try XCTUnwrap(editorEntry.image)
            let rep = NSBitmapImageRep(cgImage: cgImage)
            let red = try XCTUnwrap(
                rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.deviceRGB)
            )
            let blue = try XCTUnwrap(
                rep.colorAt(x: rep.pixelsWide / 4, y: (rep.pixelsHigh * 3) / 4)?.usingColorSpace(.deviceRGB)
            )
            assertColor(red, redMinusGreen: 0.45, surface: surface, label: "red")
            assertColor(blue, blueMinusRed: 0.45, surface: surface, label: "blue")
        }

        func shapeRect(for shape: ShapeObject) -> CGRect {
            let pts = deserializeStrokePoints(shape.points)
            guard pts.count >= 2 else { return .zero }
            return CGRect(x: min(pts[0].x, pts[1].x), y: min(pts[0].y, pts[1].y),
                          width: abs(pts[1].x - pts[0].x), height: abs(pts[1].y - pts[0].y))
        }

        func overlayOutlineProbe(for shape: ShapeObject, alongTopEdge: Bool = false) -> CGPoint {
            let rect = shapeRect(for: shape)
            let inset = max(4, CGFloat(shape.strokeWidth) * 0.35)
            if alongTopEdge {
                return CGPoint(x: rect.midX, y: rect.maxY - inset)
            }
            return CGPoint(x: rect.minX + inset, y: rect.midY)
        }

        func colorOnRenderedPage(_ overlayPoint: CGPoint, page: PDFPage,
                                 image: NSImage, size: CGSize) throws -> NSColor {
            let pageMediaBox = page.bounds(for: .mediaBox)
            let transform = page.transform(for: .mediaBox)
            let displayBounds = pageMediaBox.applying(transform)
            let native = CGPoint(
                x: pageMediaBox.minX + overlayPoint.x,
                y: pageMediaBox.minY + overlayPoint.y
            )
            let display = native.applying(transform)
            let x = (display.x - displayBounds.minX) / displayBounds.width * size.width
            let y = (display.y - displayBounds.minY) / displayBounds.height * size.height
            return try pixel(in: image, at: CGPoint(x: x, y: y), width: size.width, height: size.height)
        }

        func checkRenderedDrawings(on page: PDFPage, note: Note, pageIndex: Int, surface: String,
                                   greenOverlay: CGPoint, magentaOverlay: CGPoint) throws {
            let image = PageThumbnail.renderThumbnail(for: page, note: note, pageIndex: pageIndex)
            let size = image.size
            let green = try colorOnRenderedPage(greenOverlay, page: page, image: image, size: size)
            let magenta = try colorOnRenderedPage(magentaOverlay, page: page, image: image, size: size)
            assertColor(green, greenMinusRed: 0.45, surface: surface, label: "green")
            assertColor(magenta, magentaHue: true, surface: surface, label: "magenta")
        }

        func colorOnExportedThumbnail(_ overlayPoint: CGPoint, rotationPage: PDFPage,
                                      overlayMediaBox: CGRect, image: NSImage,
                                      size: CGSize) throws -> NSColor {
            let transform = rotationPage.transform(for: .mediaBox)
            let displayBounds = overlayMediaBox.applying(transform)
            let native = CGPoint(
                x: overlayMediaBox.minX + overlayPoint.x,
                y: overlayMediaBox.minY + overlayPoint.y
            )
            let display = native.applying(transform)
            let x = (display.x - displayBounds.minX) / displayBounds.width * size.width
            let y = (display.y - displayBounds.minY) / displayBounds.height * size.height
            return try pixel(in: image, at: CGPoint(x: x, y: y), width: size.width, height: size.height)
        }

        func magentaSamplesOnOutline(of shape: ShapeObject) -> [CGPoint] {
            let rect = shapeRect(for: shape)
            let inset = max(4, CGFloat(shape.strokeWidth) * 0.35)
            let inner = rect.insetBy(dx: inset, dy: inset)
            var points: [CGPoint] = []
            let steps = 5
            for i in 0...steps {
                let t = CGFloat(i) / CGFloat(steps)
                points.append(CGPoint(x: inner.minX + t * inner.width, y: inner.minY))
                points.append(CGPoint(x: inner.minX + t * inner.width, y: inner.maxY))
                points.append(CGPoint(x: inner.minX, y: inner.minY + t * inner.height))
                points.append(CGPoint(x: inner.maxX, y: inner.minY + t * inner.height))
            }
            return points
        }

        func rasterizedPDFPage(_ page: PDFPage, size: CGSize) throws -> NSImage {
            let pixelWide = max(1, Int(size.width.rounded(.up)))
            let pixelHigh = max(1, Int(size.height.rounded(.up)))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pixelWide, pixelsHigh: pixelHigh,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0
            ))
            bitmap.size = size
            let graphics = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            let media = page.bounds(for: .mediaBox)
            let transform = page.transform(for: .mediaBox)
            let displayBounds = media.applying(transform)
            let context = graphics.cgContext
            context.setFillColor(NSColor.white.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            context.saveGState()
            context.scaleBy(x: size.width / displayBounds.width, y: size.height / displayBounds.height)
            context.translateBy(x: -displayBounds.minX, y: -displayBounds.minY)
            page.draw(with: .mediaBox, to: context)
            context.restoreGState()
            NSGraphicsContext.restoreGraphicsState()
            let image = NSImage(size: size)
            image.addRepresentation(bitmap)
            return image
        }

        func checkExportedDrawings(on exportedPage: PDFPage, rotationPage: PDFPage,
                                   overlayMediaBox: CGRect, surface: String,
                                   greenOverlay: CGPoint, shape: ShapeObject) throws {
            let rasterSize = CGSize(width: 500, height: 400)
            let image = try rasterizedPDFPage(exportedPage, size: rasterSize)
            let size = image.size
            let green = try colorOnExportedThumbnail(
                greenOverlay, rotationPage: rotationPage, overlayMediaBox: overlayMediaBox,
                image: image, size: size
            )
            assertColor(green, greenMinusRed: 0.45, surface: surface, label: "green")
            var magentaFound = false
            for probe in magentaSamplesOnOutline(of: shape) {
                let color = try colorOnExportedThumbnail(
                    probe, rotationPage: rotationPage, overlayMediaBox: overlayMediaBox,
                    image: image, size: size
                )
                if color.redComponent - color.greenComponent > 0.45,
                   color.blueComponent - color.greenComponent > 0.45 {
                    magentaFound = true
                    break
                }
            }
            XCTAssertTrue(magentaFound, "\(surface) magenta")
        }

        func overlayMidpoint(for points: String) -> CGPoint {
            let pts = deserializeStrokePoints(points)
            guard let first = pts.first, let last = pts.last else {
                return .zero
            }
            return CGPoint(x: (first.x + last.x) / 2, y: (first.y + last.y) / 2)
        }

        let strokeOverlayMid = overlayMidpoint(for: stroke.points)
        let shapeMagentaOverlay = overlayOutlineProbe(for: shape)
        let expectedImageFrame = EditorImageMedia.placement(
            for: try EditorImageMedia.decode(png).size,
            in: mediaBox
        )
        XCTAssertEqual(imageFrame.midX, expectedImageFrame.midX, accuracy: 0.5)
        XCTAssertEqual(imageFrame.midY, expectedImageFrame.midY, accuracy: 0.5)
        try assertEmbeddedEditorImageColors(surface: "editor-image")
        try checkRenderedDrawings(
            on: page, note: note, pageIndex: 1, surface: "page-raster",
            greenOverlay: strokeOverlayMid, magentaOverlay: shapeMagentaOverlay
        )
        let canvasGreen = try pixel(in: canvas, at: strokeOverlayMid,
                                    width: overlay.bounds.width, height: overlay.bounds.height)
        let canvasMagenta = try pixel(in: canvas, at: shapeMagentaOverlay,
                                        width: overlay.bounds.width, height: overlay.bounds.height)
        assertColor(canvasGreen, greenMinusRed: 0.45, surface: "canvas", label: "green")
        assertColor(canvasMagenta, magentaHue: true, surface: "canvas", label: "magenta")
        pdfView.document = nil
        window.contentView = nil
        XCTAssertNil(overlay.window)

        let url = try temporaryDirectory().appendingPathComponent("Export.pdf")
        try model.exportPDF(for: note, to: url, options: PDFExportOptions(includeGrid: false))
        let export = try XCTUnwrap(PDFDocument(url: url))
        let source = try XCTUnwrap(model.getPDFDocument(for: note))
        let activePage = try XCTUnwrap(source.page(at: 1))
        let exportedPage = try XCTUnwrap(export.page(at: 1))
        XCTAssertEqual(exportedPage.bounds(for: .mediaBox).size, CGSize(width: 500, height: 400))
        XCTAssertNotNil(PageThumbnail.renderThumbnail(for: activePage, note: note, pageIndex: 1))
        XCTAssertGreaterThan(try Data(contentsOf: url).count, note.pdfData?.count ?? 0)
        try checkExportedDrawings(
            on: exportedPage, rotationPage: page, overlayMediaBox: mediaBox,
            surface: "export-raster", greenOverlay: strokeOverlayMid, shape: shape
        )
        let otherPage = try XCTUnwrap(export.page(at: 0))
        let blank = otherPage.thumbnail(of: CGSize(width: 224, height: 296), for: .mediaBox)
        let center = try pixel(in: blank, at: CGPoint(x: 200, y: 250), width: 400, height: 500)
        XCTAssertGreaterThan(center.greenComponent, 0.95)
        XCTAssertGreaterThan(center.blueComponent, 0.95)
    }

    private func pixel(in image: NSImage, at point: CGPoint, width: CGFloat, height: CGFloat) throws -> NSColor {
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        let x = Int(point.x / width * CGFloat(bitmap.pixelsWide))
        let y = Int((1 - point.y / height) * CGFloat(bitmap.pixelsHigh))
        return try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
    }
}
