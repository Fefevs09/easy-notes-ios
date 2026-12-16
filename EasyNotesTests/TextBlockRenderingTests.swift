import AppKit
import CoreData
import CoreText
import PDFKit
import XCTest

/// Pixel-level rendering acceptance for T3 (`renderTextBlocks` + `TextBlockFormatting`).
final class TextBlockRenderingTests: XCTestCase {

    private let pageSize = CGSize(width: 612, height: 792)

    // MARK: - e09391e baseline (verbatim)

    /// Verbatim `renderTextBlocks` from commit `e09391e` (inline attribute construction).
    private func renderTextBlocksLegacyBaseline(
        for note: Note,
        pageIndex: Int,
        into context: CGContext,
        excluding editingID: UUID? = nil
    ) {
        let blocks = note.textBlocksArray.filter { block in
            Int(block.pageIndex) == pageIndex && block.id != editingID
        }
        guard !blocks.isEmpty else { return }

        let fillColor = CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.92)
        let borderColor = CGColor(srgbRed: 0.835, green: 0.820, blue: 0.776, alpha: 0.90)

        context.saveGState()
        for block in blocks {
            let trimmedText = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedText.isEmpty else { continue }

            let frame = block.frame
            guard frame.width > 1, frame.height > 1 else { continue }

            let radius = min(TextBlockLayout.cardCornerRadius, min(frame.width, frame.height) / 2)
            let cardPath = CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)

            context.saveGState()
            context.addPath(cardPath)
            context.setFillColor(fillColor)
            context.fillPath()

            context.addPath(cardPath)
            context.setStrokeColor(borderColor)
            context.setLineWidth(0.75)
            context.strokePath()
            context.restoreGState()

            let textRect = frame.insetBy(
                dx: TextBlockLayout.horizontalPadding,
                dy: TextBlockLayout.verticalPadding
            )
            guard !block.text.isEmpty, textRect.width > 2, textRect.height > 2 else { continue }

            let fontSize = CGFloat(max(8.0, block.fontSize))
            let font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
            let textColor = TextBlockLayout.resolvedTextColor(from: block.colorHex)
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineBreakMode = .byWordWrapping
            paragraphStyle.alignment = .left
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: paragraphStyle
            ]
            let attributedString = NSAttributedString(string: block.text, attributes: attributes)
            let framesetter = CTFramesetterCreateWithAttributedString(attributedString)
            let textPath = CGPath(rect: textRect, transform: nil)
            let ctFrame = CTFramesetterCreateFrame(
                framesetter,
                CFRange(location: 0, length: attributedString.length),
                textPath,
                nil
            )

            context.saveGState()
            context.clip(to: textRect)
            context.textMatrix = .identity
            CTFrameDraw(ctFrame, context)
            context.restoreGState()
        }
        context.restoreGState()
    }

    // MARK: - Helpers

  private typealias RenderFn = (Note, Int, CGContext, UUID?) -> Void

    private func makeNote(context: NSManagedObjectContext, blocks: [TextBlock]) -> Note {
        let note = Note(context: context)
        note.id = UUID()
        note.title = "Render Test"
        note.createdAt = Date()
        note.updatedAt = Date()
        for block in blocks {
            block.note = note
        }
        try? context.save()
        return note
    }

    private func makeBlock(
        context: NSManagedObjectContext,
        text: String,
        fontSize: Float,
        colorHex: String,
        frame: CGRect,
        richTextData: Data? = nil
    ) -> TextBlock {
        let block = TextBlock(context: context)
        block.id = UUID()
        block.text = text
        block.fontSize = fontSize
        block.colorHex = colorHex
        block.frame = frame
        block.pageIndex = 0
        block.createdAt = Date()
        block.updatedAt = Date()
        block.richTextData = richTextData
        return block
    }

    private func renderToImage(
        note: Note,
        render: RenderFn,
        flipped: Bool
    ) throws -> CGImage {
        let width = Int(pageSize.width)
        let height = Int(pageSize.height)
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(origin: .zero, size: pageSize))
        ctx.setAllowsFontSmoothing(false)
        if flipped {
            ctx.translateBy(x: 0, y: pageSize.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        render(note, 0, ctx, nil)
        return try XCTUnwrap(ctx.makeImage())
    }

    private func assertByteIdentical(_ lhs: CGImage, _ rhs: CGImage, file: StaticString = #file, line: UInt = #line) {
        XCTAssertEqual(lhs.width, rhs.width, file: file, line: line)
        XCTAssertEqual(lhs.height, rhs.height, file: file, line: line)
        let repL = NSBitmapImageRep(cgImage: lhs)
        let repR = NSBitmapImageRep(cgImage: rhs)
        XCTAssertEqual(repL.pixelsWide, repR.pixelsWide, file: file, line: line)
        XCTAssertEqual(repL.pixelsHigh, repR.pixelsHigh, file: file, line: line)

        for y in 0..<repL.pixelsHigh {
            for x in 0..<repL.pixelsWide {
                guard let colorL = repL.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      let colorR = repR.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
                    XCTFail("Missing pixel", file: file, line: line)
                    return
                }
                XCTAssertEqual(colorL.redComponent, colorR.redComponent, accuracy: 0.0001, file: file, line: line)
                XCTAssertEqual(colorL.greenComponent, colorR.greenComponent, accuracy: 0.0001, file: file, line: line)
                XCTAssertEqual(colorL.blueComponent, colorR.blueComponent, accuracy: 0.0001, file: file, line: line)
                XCTAssertEqual(colorL.alphaComponent, colorR.alphaComponent, accuracy: 0.0001, file: file, line: line)
            }
        }
    }

    private func makePDFData(note: Note, render: RenderFn) throws -> Data {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        let pdf = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        pdf.beginPage(mediaBox: &mediaBox)
        pdf.setFillColor(NSColor.white.cgColor)
        pdf.fill(mediaBox)
        render(note, 0, pdf, nil)
        pdf.endPage()
        pdf.closePDF()
        return data as Data
    }

    /// Mirrors `NoteViewModel.exportPDF` layering (stored page + text blocks only).
    private func makeExportStylePDF(note: Note, render: RenderFn) throws -> Data {
        let sourceData = try XCTUnwrap(note.pdfData)
        return try makeExportStylePDF(note: note, sourceData: sourceData, render: render)
    }

    private func makeExportStylePDF(note: Note, sourceData: Data, render: RenderFn) throws -> Data {
        let sourceDoc = try XCTUnwrap(PDFDocument(data: sourceData))
        let outputData = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: outputData))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: nil, nil))

        for pageIndex in 0..<sourceDoc.pageCount {
            guard let page = sourceDoc.page(at: pageIndex) else { continue }
            let mediaBox = page.bounds(for: .mediaBox)
            let transform = page.transform(for: .mediaBox)
            var outputBox = mediaBox.applying(transform)
            context.beginPage(mediaBox: &outputBox)
            context.saveGState()
            page.draw(with: .mediaBox, to: context)
            context.restoreGState()
            context.saveGState()
            context.concatenate(transform)
            render(note, pageIndex, context, nil)
            context.restoreGState()
            context.endPage()
        }
        context.closePDF()
        return outputData as Data
    }

    private func rasterizePDF(_ data: Data, scale: CGFloat = 2.0) throws -> CGImage {
        let doc = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(doc.page(at: 0))
        let box = page.bounds(for: .mediaBox)
        let size = CGSize(width: box.width * scale, height: box.height * scale)
        let image = page.thumbnail(of: size, for: .mediaBox)
        return try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }

    private func inkBoundingBox(
        in rep: NSBitmapImageRep,
        crop: CGRect,
        threshold: CGFloat = 0.88
    ) -> CGRect? {
        let minX = max(0, Int(crop.minX))
        let maxX = min(rep.pixelsWide - 1, Int(crop.maxX))
        let minY = max(0, Int(crop.minY))
        let maxY = min(rep.pixelsHigh - 1, Int(crop.maxY))

        var foundMinX = rep.pixelsWide
        var foundMinY = rep.pixelsHigh
        var foundMaxX = 0
        var foundMaxY = 0
        var any = false

        for x in minX...maxX {
            for y in minY...maxY {
                guard let rgb = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let luminance = min(rgb.redComponent, min(rgb.greenComponent, rgb.blueComponent))
                if luminance < threshold {
                    any = true
                    foundMinX = min(foundMinX, x)
                    foundMaxX = max(foundMaxX, x)
                    foundMinY = min(foundMinY, y)
                    foundMaxY = max(foundMaxY, y)
                }
            }
        }
        guard any else { return nil }
        return CGRect(x: foundMinX, y: foundMinY, width: foundMaxX - foundMinX + 1, height: foundMaxY - foundMinY + 1)
    }

    private func inkPixelCount(in rep: NSBitmapImageRep, crop: CGRect, threshold: CGFloat = 0.88) -> Int {
        let minX = max(0, Int(crop.minX))
        let maxX = min(rep.pixelsWide - 1, Int(crop.maxX))
        let minY = max(0, Int(crop.minY))
        let maxY = min(rep.pixelsHigh - 1, Int(crop.maxY))
        var count = 0
        for x in minX...maxX {
            for y in minY...maxY {
                guard let rgb = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if min(rgb.redComponent, min(rgb.greenComponent, rgb.blueComponent)) < threshold {
                    count += 1
                }
            }
        }
        return count
    }

    private func pdfCropRect(for frame: CGRect, scale: CGFloat) -> CGRect {
        CGRect(
            x: frame.minX * scale,
            y: (pageSize.height - frame.maxY) * scale,
            width: frame.width * scale,
            height: frame.height * scale
        )
    }

    // MARK: - Legacy parity

    private func baselineAttributedString(for block: TextBlock) -> NSAttributedString {
        let fontSize = CGFloat(max(8.0, block.fontSize))
        let font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        let textColor = TextBlockLayout.resolvedTextColor(from: block.colorHex)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byWordWrapping
        paragraphStyle.alignment = .left
        return NSAttributedString(string: block.text, attributes: [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: paragraphStyle
        ])
    }

    private func assertAttributedStringsEquivalent(
        _ lhs: NSAttributedString,
        _ rhs: NSAttributedString,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        XCTAssertEqual(lhs.string, rhs.string, file: file, line: line)
        lhs.enumerateAttributes(in: NSRange(location: 0, length: lhs.length), options: []) { attrs, range, _ in
            let rhsAttrs = rhs.attributes(at: range.location, effectiveRange: nil)
            if let lf = attrs[.font] as? NSFont, let rf = rhsAttrs[.font] as? NSFont {
                XCTAssertEqual(lf.fontName, rf.fontName, file: file, line: line)
                XCTAssertEqual(lf.pointSize, rf.pointSize, accuracy: 0.001, file: file, line: line)
            }
            if let lc = attrs[.foregroundColor] as? NSColor, let rc = rhsAttrs[.foregroundColor] as? NSColor {
                XCTAssertTrue(lc.isEqual(rc), file: file, line: line)
            }
            let lp = attrs[.paragraphStyle] as? NSParagraphStyle
            let rp = rhsAttrs[.paragraphStyle] as? NSParagraphStyle
            XCTAssertEqual(lp?.alignment, rp?.alignment, file: file, line: line)
            XCTAssertEqual(lp?.lineBreakMode, rp?.lineBreakMode, file: file, line: line)
        }
    }

    func testRenderTextBlocksProducesDeterministicPixels() throws {
        let context = TestSupport.makeInMemoryContext()
        let block = makeBlock(
            context: context,
            text: "Determinismo",
            fontSize: 16,
            colorHex: "#1C1C1E",
            frame: CGRect(x: 50, y: 500, width: 200, height: 80)
        )
        let note = makeNote(context: context, blocks: [block])
        let first = try renderToImage(note: note, render: renderTextBlocks, flipped: false)
        let second = try renderToImage(note: note, render: renderTextBlocks, flipped: false)
        assertByteIdentical(first, second)
    }

    func testLegacyBlocksByteIdenticalToE09391eBaselineInFlippedAndUnflippedContexts() throws {
        let context = TestSupport.makeInMemoryContext()
        let longText = "Palavra muito longa para forçar quebra de linha em largura estreita."
        let specs: [(String, Float, String, CGRect)] = [
            ("Tamanho 12", 12, "#1C1C1E", CGRect(x: 40, y: 600, width: 180, height: 100)),
            ("Tamanho 18", 18, "#2B7A8C", CGRect(x: 240, y: 500, width: 220, height: 90)),
            ("Tamanho 36", 36, "#FF0000", CGRect(x: 80, y: 360, width: 260, height: 120)),
            (longText, 15, "#1C1C1E", CGRect(x: 320, y: 320, width: 120, height: 140)),
            ("", 15, TextBlockLayout.defaultColorHex, CGRect(x: 40, y: 200, width: 120, height: 60)),
            ("   \n  ", 15, TextBlockLayout.defaultColorHex, CGRect(x: 40, y: 120, width: 120, height: 60))
        ]

        for flipped in [false, true] {
            for (text, size, hex, frame) in specs {
                let block = makeBlock(context: context, text: text, fontSize: size, colorHex: hex, frame: frame)
                XCTAssertNil(block.richTextData)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    assertAttributedStringsEquivalent(
                        baselineAttributedString(for: block),
                        TextBlockFormatting.attributedText(for: block)
                    )
                }
                let note = makeNote(context: context, blocks: [block])
                let legacy = try renderToImage(note: note, render: renderTextBlocksLegacyBaseline, flipped: flipped)
                let current = try renderToImage(note: note, render: renderTextBlocks, flipped: flipped)
                assertByteIdentical(legacy, current)
                context.reset()
            }
        }
    }

    func testLegacyBlocksByteIdenticalThroughPDFRasterization() throws {
        let context = TestSupport.makeInMemoryContext()
        let block = makeBlock(
            context: context,
            text: "Export\nParidade",
            fontSize: 18,
            colorHex: "#2B7A8C",
            frame: CGRect(x: 100, y: 420, width: 200, height: 96)
        )
        let note = makeNote(context: context, blocks: [block])

        let legacyPDF = try makePDFData(note: note, render: renderTextBlocksLegacyBaseline)
        let currentPDF = try makePDFData(note: note, render: renderTextBlocks)
        let legacyImage = try rasterizePDF(legacyPDF, scale: 2.0)
        let currentImage = try rasterizePDF(currentPDF, scale: 2.0)
        assertByteIdentical(legacyImage, currentImage)
    }

    @MainActor
    func testLegacyBlocksByteIdenticalThroughNoteViewModelExportPDF() throws {
        let (vm, _) = TestSupport.makeInMemoryViewModel()
        vm.addNote(title: "Export VM")
        let note = try XCTUnwrap(vm.selectedNote)
        _ = try vm.addTextBlock(
            to: note,
            pageIndex: 0,
            frame: CGRect(x: 88, y: 500, width: 210, height: 88),
            text: "VM Export",
            fontSize: 16,
            colorHex: "#1C1C1E"
        )
        XCTAssertNil(note.textBlocksArray.first?.richTextData)

        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: dest) }
        try vm.exportPDF(for: note, to: dest, options: PDFExportOptions(includeGrid: false))

        let exportedPDF = try Data(contentsOf: dest)
        let legacyPDF = try makeExportStylePDF(note: note, render: renderTextBlocksLegacyBaseline)
        assertByteIdentical(try rasterizePDF(exportedPDF, scale: 2.0), try rasterizePDF(legacyPDF, scale: 2.0))
    }

    // MARK: - Formatted rendering

    func testBoldUsesMoreInkThanRegular() throws {
        let context = TestSupport.makeInMemoryContext()
        let frame = CGRect(x: 60, y: 500, width: 220, height: 72)
        let regular = NSMutableAttributedString(
            string: "MMMM",
            attributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.black]
        )
        let bold = NSMutableAttributedString(
            string: "MMMM",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 24), .foregroundColor: NSColor.black]
        )
        let regularBlock = makeBlock(
            context: context,
            text: "MMMM",
            fontSize: 24,
            colorHex: "#000000",
            frame: frame,
            richTextData: try XCTUnwrap(TextBlockFormatting.rtfData(from: regular))
        )
        let boldBlock = makeBlock(
            context: context,
            text: "MMMM",
            fontSize: 24,
            colorHex: "#000000",
            frame: CGRect(x: 320, y: 500, width: 220, height: 72),
            richTextData: try XCTUnwrap(TextBlockFormatting.rtfData(from: bold))
        )
        let note = makeNote(context: context, blocks: [regularBlock, boldBlock])
        let image = try renderToImage(note: note, render: renderTextBlocks, flipped: false)
        let rep = NSBitmapImageRep(cgImage: image)
        let regularInk = inkPixelCount(in: rep, crop: pdfCropRect(for: frame, scale: 1))
        let boldInk = inkPixelCount(in: rep, crop: pdfCropRect(for: boldBlock.frame, scale: 1))
        XCTAssertGreaterThan(boldInk, regularInk)
    }

    func testCenteredTextInkBoundingBoxCenteredInFrame() throws {
        let context = TestSupport.makeInMemoryContext()
        let frame = CGRect(x: 120, y: 480, width: 300, height: 80)
        let centered = NSMutableAttributedString(
            string: "Centro",
            attributes: [
                .font: NSFont.systemFont(ofSize: 22),
                .foregroundColor: NSColor.black
            ]
        )
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        centered.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: centered.length))

        let block = makeBlock(
            context: context,
            text: "Centro",
            fontSize: 22,
            colorHex: "#000000",
            frame: frame,
            richTextData: try XCTUnwrap(TextBlockFormatting.rtfData(from: centered))
        )
        let note = makeNote(context: context, blocks: [block])
        let image = try renderToImage(note: note, render: renderTextBlocks, flipped: false)
        let rep = NSBitmapImageRep(cgImage: image)
        let crop = pdfCropRect(for: frame, scale: 1).insetBy(dx: 8, dy: 6)
        let bbox = try XCTUnwrap(inkBoundingBox(in: rep, crop: crop))
        let inkCenterX = bbox.midX
        let frameCenterX = crop.midX
        XCTAssertEqual(inkCenterX, frameCenterX, accuracy: 1.0)
    }

    func testLineHeightMultipleIncreasesLinePitch() throws {
        let context = TestSupport.makeInMemoryContext()
        let frame = CGRect(x: 80, y: 420, width: 200, height: 120)
        let text = "Linha\nDois"

        func pitch(multiple: CGFloat) throws -> CGFloat {
            let localContext = TestSupport.makeInMemoryContext()
            let attr = NSMutableAttributedString(
                string: text,
                attributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.black]
            )
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineHeightMultiple = multiple
            attr.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: attr.length))
            let block = makeBlock(
                context: localContext,
                text: text,
                fontSize: 18,
                colorHex: "#000000",
                frame: frame,
                richTextData: try XCTUnwrap(TextBlockFormatting.rtfData(from: attr))
            )
            let note = makeNote(context: localContext, blocks: [block])
            let rep = NSBitmapImageRep(cgImage: try renderToImage(note: note, render: renderTextBlocks, flipped: false))
            let crop = pdfCropRect(for: frame, scale: 1).insetBy(dx: 8, dy: 6)

            var rowSums = [Int: Int]()
            let minX = max(0, Int(crop.minX))
            let maxX = min(rep.pixelsWide - 1, Int(crop.maxX))
            let minY = max(0, Int(crop.minY))
            let maxY = min(rep.pixelsHigh - 1, Int(crop.maxY))
            for y in minY...maxY {
                var rowInk = 0
                for x in minX...maxX {
                    guard let rgb = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if min(rgb.redComponent, min(rgb.greenComponent, rgb.blueComponent)) < 0.88 {
                        rowInk += 1
                    }
                }
                if rowInk > 6 { rowSums[y] = rowInk }
            }
            let clusters = rowSums.keys.sorted().reduce(into: [[Int]]()) { clusters, y in
                if let last = clusters.last, let prev = last.last, y - prev <= 3 {
                    clusters[clusters.count - 1].append(y)
                } else {
                    clusters.append([y])
                }
            }
            XCTAssertGreaterThanOrEqual(clusters.count, 2)
            let firstCenter = CGFloat(clusters[0].reduce(0, +)) / CGFloat(clusters[0].count)
            let secondCenter = CGFloat(clusters[1].reduce(0, +)) / CGFloat(clusters[1].count)
            return abs(secondCenter - firstCenter)
        }

        let pitch10 = try pitch(multiple: 1.0)
        let pitch15 = try pitch(multiple: 1.5)
        XCTAssertEqual(pitch15, pitch10 * 1.5, accuracy: 1.0)
    }

    func testUnderlineAndStrikethroughVisibleOnCanvasAndExportPaths() throws {
        let context = TestSupport.makeInMemoryContext()
        let frame = CGRect(x: 70, y: 520, width: 240, height: 72)

        func decoratedBlock() throws -> TextBlock {
            let attr = NSMutableAttributedString(
                string: "Decor",
                attributes: [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.black]
            )
            attr.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: attr.length))
            attr.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: attr.length))
            return makeBlock(
                context: context,
                text: "Decor",
                fontSize: 20,
                colorHex: "#000000",
                frame: frame,
                richTextData: try XCTUnwrap(TextBlockFormatting.rtfData(from: attr))
            )
        }

        func plainBlock() -> TextBlock {
            makeBlock(
                context: context,
                text: "Decor",
                fontSize: 20,
                colorHex: "#000000",
                frame: frame,
                richTextData: nil
            )
        }

        func diffPixels(plain: CGImage, decorated: CGImage, crop: CGRect) -> Int {
            let a = NSBitmapImageRep(cgImage: plain)
            let b = NSBitmapImageRep(cgImage: decorated)
            var diff = 0
            let minX = max(0, Int(crop.minX))
            let maxX = min(a.pixelsWide - 1, Int(crop.maxX))
            let minY = max(0, Int(crop.minY))
            let maxY = min(a.pixelsHigh - 1, Int(crop.maxY))
            for y in minY...maxY {
                for x in minX...maxX {
                    let pa = a.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                    let pb = b.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                    if abs(pa.redComponent - pb.redComponent) > 0.02 { diff += 1 }
                }
            }
            return diff
        }

        let crop = pdfCropRect(for: frame, scale: 1).insetBy(dx: 8, dy: 6)
        let plainNote = makeNote(context: context, blocks: [plainBlock()])
        let decorNote = makeNote(context: context, blocks: [try decoratedBlock()])
        let canvasDiff = diffPixels(
            plain: try renderToImage(note: plainNote, render: renderTextBlocks, flipped: false),
            decorated: try renderToImage(note: decorNote, render: renderTextBlocks, flipped: false),
            crop: crop
        )
        XCTAssertGreaterThan(canvasDiff, 40, "Canvas path should paint underline/strikethrough via CTFrameDraw")

        let exportPlain = try rasterizePDF(try makePDFData(note: plainNote, render: renderTextBlocks), scale: 2.0)
        let exportDecor = try rasterizePDF(try makePDFData(note: decorNote, render: renderTextBlocks), scale: 2.0)
        let exportDiff = diffPixels(
            plain: exportPlain,
            decorated: exportDecor,
            crop: pdfCropRect(for: frame, scale: 2.0).insetBy(dx: 16, dy: 12)
        )
        XCTAssertGreaterThan(exportDiff, 40, "Export path should paint underline/strikethrough via CTFrameDraw")
    }

    func testCTFrameDrawDrawsUnderlineAndStrikethroughWithoutManualPass() throws {
        // Regression guard documented in T3: Core Text already paints these decorations.
        let plain = NSMutableAttributedString(string: "Hello", attributes: [
            .font: NSFont.systemFont(ofSize: 20),
            .foregroundColor: NSColor.black
        ])
        let decorated = NSMutableAttributedString(string: "Hello", attributes: [
            .font: NSFont.systemFont(ofSize: 20),
            .foregroundColor: NSColor.black,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .strikethroughStyle: NSUnderlineStyle.single.rawValue
        ])
        func diffPixels(against base: NSAttributedString, styled: NSAttributedString) throws -> Int {
            func draw(_ string: NSAttributedString) throws -> NSBitmapImageRep {
                let ctx = try XCTUnwrap(CGContext(
                    data: nil, width: 200, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ))
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 80))
                let fs = CTFramesetterCreateWithAttributedString(string)
                let path = CGPath(rect: CGRect(x: 10, y: 10, width: 180, height: 60), transform: nil)
                let frame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: string.length), path, nil)
                ctx.textMatrix = .identity
                CTFrameDraw(frame, ctx)
                return NSBitmapImageRep(cgImage: try XCTUnwrap(ctx.makeImage()))
            }
            let a = try draw(base)
            let b = try draw(styled)
            var diff = 0
            for x in 0..<200 {
                for y in 0..<80 {
                    let pa = try XCTUnwrap(a.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                    let pb = try XCTUnwrap(b.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                    if abs(pa.redComponent - pb.redComponent) > 0.02 { diff += 1 }
                }
            }
            return diff
        }
        XCTAssertGreaterThan(try diffPixels(against: plain, styled: decorated), 50)
    }
}