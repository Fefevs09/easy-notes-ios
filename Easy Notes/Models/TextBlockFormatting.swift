import AppKit
import Foundation

/// Pure formatting helpers for `TextBlock` rich text (slice T2 — no model callers yet).
public enum TextBlockFormatting {

    /// System font designs exposed for a later UI slice (display names in pt-BR).
    public enum FontDesign: String, CaseIterable, Sendable {
        case `default` = "Sistema"
        case serif = "Serifada"
        case monospaced = "Monoespaçada"
        case rounded = "Arredondada"

        var systemDesign: NSFontDescriptor.SystemDesign {
            switch self {
            case .default: return .default
            case .serif: return .serif
            case .monospaced: return .monospaced
            case .rounded: return .rounded
            }
        }
    }

    private static let lineHeightRange: ClosedRange<CGFloat> = 1.0...2.0

    // MARK: - Public API

    /// Builds display attributes for a persisted `TextBlock` (T3 renderer entry point).
    public static func attributedText(for block: TextBlock) -> NSAttributedString {
        if let data = block.richTextData, !data.isEmpty, let decoded = decodeRTF(data) {
            let defaultSize = CGFloat(max(8.0, block.fontSize))
            let defaultColor = TextBlockLayout.resolvedTextColor(from: block.colorHex)
            return sanitize(decoded, defaultSize: defaultSize, defaultColor: defaultColor)
        }
        return legacyAttributedString(text: block.text, fontSize: block.fontSize, colorHex: block.colorHex)
    }

    public static func attributedText(
        text: String,
        fontSize: Float,
        colorHex: String,
        richTextData: Data?
    ) -> NSAttributedString {
        if let data = richTextData, let decoded = decodeRTF(data) {
            let defaultSize = CGFloat(max(8.0, fontSize))
            let defaultColor = TextBlockLayout.resolvedTextColor(from: colorHex)
            return sanitize(decoded, defaultSize: defaultSize, defaultColor: defaultColor)
        }
        return legacyAttributedString(text: text, fontSize: fontSize, colorHex: colorHex)
    }

    public static func rtfData(from attributedString: NSAttributedString) -> Data? {
        let cleaned = sanitize(
            attributedString,
            defaultSize: TextBlockLayout.defaultFontSize,
            defaultColor: TextBlockLayout.resolvedTextColor(from: TextBlockLayout.defaultColorHex)
        )
        let range = NSRange(location: 0, length: cleaned.length)
        return try? cleaned.data(
            from: range,
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
    }

    public static func decodeRTF(_ data: Data) -> NSAttributedString? {
        guard !data.isEmpty else { return nil }
        return try? NSAttributedString(
            data: data,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
        )
    }

    public static func sanitize(
        _ attributedString: NSAttributedString,
        defaultSize: CGFloat,
        defaultColor: NSColor
    ) -> NSAttributedString {
        guard attributedString.length > 0 else {
            return NSAttributedString(string: attributedString.string, attributes: legacyAttributes(
                fontSize: defaultSize,
                textColor: defaultColor
            ))
        }

        let result = NSMutableAttributedString()
        let fullRange = NSRange(location: 0, length: attributedString.length)

        attributedString.enumerateAttributes(in: fullRange, options: []) { attributes, range, _ in
            let substring = attributedString.attributedSubstring(from: range).string
            var sanitized = legacyAttributes(fontSize: defaultSize, textColor: defaultColor)

            if let font = attributes[.font] as? NSFont {
                sanitized[.font] = sanitizedFont(from: font, defaultSize: defaultSize)
            }

            if let color = attributes[.foregroundColor] as? NSColor {
                sanitized[.foregroundColor] = color
            }

            if let underline = attributes[.underlineStyle] as? Int, underline != 0 {
                sanitized[.underlineStyle] = underline
            }

            if let strike = attributes[.strikethroughStyle] as? Int, strike != 0 {
                sanitized[.strikethroughStyle] = strike
            }

            let paragraph = sanitizedParagraphStyle(
                from: attributes[.paragraphStyle] as? NSParagraphStyle,
                defaultSize: defaultSize
            )
            sanitized[.paragraphStyle] = paragraph

            result.append(NSAttributedString(string: substring, attributes: sanitized))
        }

        return result
    }

    // MARK: - Legacy baseline (matches `renderTextBlocks` in TextBlock.swift)

    static func legacyAttributedString(text: String, fontSize: Float, colorHex: String) -> NSAttributedString {
        let size = CGFloat(max(8.0, fontSize))
        let color = TextBlockLayout.resolvedTextColor(from: colorHex)
        return NSAttributedString(string: text, attributes: legacyAttributes(fontSize: size, textColor: color))
    }

    static func legacyAttributes(fontSize: CGFloat, textColor: NSColor) -> [NSAttributedString.Key: Any] {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byWordWrapping
        paragraphStyle.alignment = .left
        return [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: paragraphStyle
        ]
    }

    // MARK: - Font mapping

    static func fontDesign(for font: NSFont) -> FontDesign {
        let family = (font.familyName ?? "").lowercased()
        let name = font.fontName.lowercased()

        if name.contains("rounded") || family.contains("rounded") {
            return .rounded
        }
        if font.fontDescriptor.symbolicTraits.contains(.monoSpace)
            || family.contains("mono")
            || name.contains("mono")
            || name.contains("menlo")
            || name.contains("courier") {
            return .monospaced
        }
        if family.contains("times")
            || family.contains("serif")
            || family.contains("new york")
            || name.contains("georgia") {
            return .serif
        }
        return .default
    }

    static func sanitizedFont(from font: NSFont, defaultSize: CGFloat) -> NSFont {
        let design = fontDesign(for: font)
        let clampedSize = min(
            max(font.pointSize, TextBlockLayout.fontSizeRange.lowerBound),
            TextBlockLayout.fontSizeRange.upperBound
        )
        let traits = font.fontDescriptor.symbolicTraits
        let isBold = traits.contains(.bold)
        let isItalic = traits.contains(.italic)

        let weight: NSFont.Weight = isBold ? .bold : .regular
        let base = NSFont.systemFont(ofSize: clampedSize, weight: weight)
        var descriptor = base.fontDescriptor

        if let withDesign = descriptor.withDesign(design.systemDesign) {
            descriptor = withDesign
        }

        if isItalic {
            descriptor = descriptor.withSymbolicTraits([.italic])
        }

        descriptor = descriptor.withSize(clampedSize)
        return NSFont(descriptor: descriptor, size: clampedSize) ?? base
    }

    private static func sanitizedParagraphStyle(
        from style: NSParagraphStyle?,
        defaultSize: CGFloat
    ) -> NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping

        let alignment = style?.alignment ?? .left
        switch alignment {
        case .left, .center, .right, .justified:
            paragraph.alignment = alignment
        default:
            paragraph.alignment = .left
        }

        let lineHeight = style?.lineHeightMultiple ?? 0
        if lineHeight > 0 {
            paragraph.lineHeightMultiple = min(
                max(lineHeight, lineHeightRange.lowerBound),
                lineHeightRange.upperBound
            )
        } else {
            paragraph.lineHeightMultiple = 0
        }

        return paragraph
    }
}