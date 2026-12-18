import AppKit
import XCTest

final class TextBlockFormattingTests: XCTestCase {

  // MARK: - Legacy baseline (copied from renderTextBlocks in TextBlock.swift)

    private func renderTextBlocksBaseline(
        text: String,
        fontSize: Float,
        colorHex: String
    ) -> NSAttributedString {
        let size = CGFloat(max(8.0, fontSize))
        let font = NSFont.systemFont(ofSize: size, weight: .regular)
        let textColor = TextBlockLayout.resolvedTextColor(from: colorHex)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byWordWrapping
        paragraphStyle.alignment = .left
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: paragraphStyle
        ]
        return NSAttributedString(string: text, attributes: attributes)
    }

    private func assertAttributesEqual(
        _ lhs: [NSAttributedString.Key: Any],
        _ rhs: [NSAttributedString.Key: Any],
        file: StaticString = #file,
        line: UInt = #line
    ) {
        XCTAssertEqual(lhs.count, rhs.count, file: file, line: line)

        if let lFont = lhs[.font] as? NSFont, let rFont = rhs[.font] as? NSFont {
            XCTAssertEqual(lFont.pointSize, rFont.pointSize, accuracy: 0.01, file: file, line: line)
            XCTAssertEqual(lFont.fontName, rFont.fontName, file: file, line: line)
        } else {
            XCTFail("Missing font", file: file, line: line)
        }

        if let lColor = lhs[.foregroundColor] as? NSColor, let rColor = rhs[.foregroundColor] as? NSColor {
            XCTAssertTrue(lColor.isEqual(rColor), file: file, line: line)
        } else {
            XCTFail("Missing foregroundColor", file: file, line: line)
        }

        let lPara = lhs[.paragraphStyle] as? NSParagraphStyle
        let rPara = rhs[.paragraphStyle] as? NSParagraphStyle
        XCTAssertEqual(lPara?.lineBreakMode, rPara?.lineBreakMode, file: file, line: line)
        XCTAssertEqual(lPara?.alignment, rPara?.alignment, file: file, line: line)
    }

    func testLegacyBlockMatchesRenderTextBlocksAttributes() {
        let text = "Olá, mundo"
        let fontSize: Float = 18
        let colorHex = "#2B7A8C"

        let baseline = renderTextBlocksBaseline(text: text, fontSize: fontSize, colorHex: colorHex)
        let produced = TextBlockFormatting.attributedText(
            text: text,
            fontSize: fontSize,
            colorHex: colorHex,
            richTextData: nil
        )

        XCTAssertEqual(produced.string, text)
        let range = NSRange(location: 0, length: produced.length)
        assertAttributesEqual(
            produced.attributes(at: 0, effectiveRange: nil),
            baseline.attributes(at: 0, effectiveRange: nil)
        )
    }

    func testCorruptRichTextDataFallsBackToLegacy() throws {
        let text = "Fallback"
        let fontSize: Float = 20
        let colorHex = TextBlockLayout.defaultColorHex

        let baseline = renderTextBlocksBaseline(text: text, fontSize: fontSize, colorHex: colorHex)

        for corrupt in [Data(), Data([0xDE, 0xAD, 0xBE, 0xEF]), Data("not rtf".utf8)] {
            let produced = TextBlockFormatting.attributedText(
                text: text,
                fontSize: fontSize,
                colorHex: colorHex,
                richTextData: corrupt
            )
            assertAttributesEqual(
                produced.attributes(at: 0, effectiveRange: nil),
                baseline.attributes(at: 0, effectiveRange: nil)
            )
        }

        let truncatedRTF = Data("{\\rtf1\\ansi".utf8)
        let truncatedResult = TextBlockFormatting.attributedText(
            text: text,
            fontSize: fontSize,
            colorHex: colorHex,
            richTextData: truncatedRTF
        )
        assertAttributesEqual(
            truncatedResult.attributes(at: 0, effectiveRange: nil),
            baseline.attributes(at: 0, effectiveRange: nil)
        )
    }

    func testRTFRoundTripPreservesFormatting() throws {
        let attributed = NSMutableAttributedString(string: "AaBbCc", attributes: [
            .font: NSFont.systemFont(ofSize: 20, weight: .regular),
            .foregroundColor: NSColor.systemRed
        ])

        attributed.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 20), range: NSRange(location: 0, length: 1))
        attributed.addAttribute(.font, value: NSFontManager.shared.convert(
            NSFont.systemFont(ofSize: 20), toHaveTrait: .italicFontMask
        ), range: NSRange(location: 1, length: 1))
        attributed.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 2, length: 1))
        attributed.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 3, length: 1))

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineHeightMultiple = 1.5
        paragraph.lineBreakMode = .byWordWrapping
        attributed.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: attributed.length))

        let rtf = try XCTUnwrap(TextBlockFormatting.rtfData(from: attributed))
        let roundTrip = TextBlockFormatting.attributedText(
            text: "AaBbCc",
            fontSize: 15,
            colorHex: TextBlockLayout.defaultColorHex,
            richTextData: rtf
        )

        XCTAssertEqual(roundTrip.length, 6)

        let boldFont = try XCTUnwrap(roundTrip.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(boldFont.fontDescriptor.symbolicTraits.contains(.bold))

        let italicFont = try XCTUnwrap(roundTrip.attribute(.font, at: 1, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(italicFont.fontDescriptor.symbolicTraits.contains(.italic))

        let underline = try XCTUnwrap(roundTrip.attribute(.underlineStyle, at: 2, effectiveRange: nil) as? Int)
        XCTAssertNotEqual(underline, 0)

        let strike = try XCTUnwrap(roundTrip.attribute(.strikethroughStyle, at: 3, effectiveRange: nil) as? Int)
        XCTAssertNotEqual(strike, 0)

        let para = try XCTUnwrap(roundTrip.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(para.alignment, .center)
        XCTAssertEqual(para.lineHeightMultiple, 1.5, accuracy: 0.01)

        let color = try XCTUnwrap(roundTrip.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
        XCTAssertTrue(color.isEqual(NSColor.systemRed))

        let sizeFont = try XCTUnwrap(roundTrip.attribute(.font, at: 4, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(sizeFont.pointSize, 20, accuracy: 0.01)
    }

    func testSanitizeRemovesDisallowedAttributesAndClampsValues() throws {
        let attributed = NSMutableAttributedString(string: "X", attributes: [
            .font: NSFont(name: "Papyrus", size: 6) ?? NSFont.systemFont(ofSize: 6),
            .foregroundColor: NSColor.systemBlue,
            .link: URL(string: "https://example.com")!,
            .backgroundColor: NSColor.yellow,
            .kern: 5.0
        ])
        attributed.addAttribute(.attachment, value: NSTextAttachment(), range: NSRange(location: 0, length: 1))

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 5.0
        attributed.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: 1))

        let oversized = NSMutableAttributedString(string: "Y", attributes: [
            .font: NSFont.systemFont(ofSize: 72),
            .foregroundColor: NSColor.black
        ])

        let combined = NSMutableAttributedString(attributedString: attributed)
        combined.append(oversized)

        let sanitized = TextBlockFormatting.sanitize(
            combined,
            defaultSize: 15,
            defaultColor: .black
        )

        XCTAssertNil(sanitized.attribute(.link, at: 0, effectiveRange: nil))
        XCTAssertNil(sanitized.attribute(.backgroundColor, at: 0, effectiveRange: nil))
        XCTAssertNil(sanitized.attribute(.kern, at: 0, effectiveRange: nil))

        let fontSmall = try XCTUnwrap(sanitized.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(fontSmall.pointSize, TextBlockLayout.fontSizeRange.lowerBound, accuracy: 0.01)
        XCTAssertEqual(TextBlockFormatting.fontDesign(for: fontSmall), .default)

        let fontLarge = try XCTUnwrap(sanitized.attribute(.font, at: 1, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(fontLarge.pointSize, TextBlockLayout.fontSizeRange.upperBound, accuracy: 0.01)

        let para = try XCTUnwrap(sanitized.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(para.lineHeightMultiple, 2.0, accuracy: 0.01)
        XCTAssertEqual(para.lineBreakMode, .byWordWrapping)
    }

    func testDecodeRTFReturnsNilOnFailure() {
        XCTAssertNil(TextBlockFormatting.decodeRTF(Data()))
        XCTAssertNil(TextBlockFormatting.decodeRTF(Data([1, 2, 3])))
    }

    func testFontDesignDisplayNamesPortuguese() {
        XCTAssertEqual(TextBlockFormatting.FontDesign.default.rawValue, "Sistema")
        XCTAssertEqual(TextBlockFormatting.FontDesign.serif.rawValue, "Serifada")
        XCTAssertEqual(TextBlockFormatting.FontDesign.monospaced.rawValue, "Monoespaçada")
        XCTAssertEqual(TextBlockFormatting.FontDesign.rounded.rawValue, "Arredondada")
    }
}