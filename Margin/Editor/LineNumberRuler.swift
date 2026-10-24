import AppKit

/// Vertical ruler that draws logical line numbers (not wrapped fragments) for visible lines only.
final class LineNumberRuler: NSRulerView {
    weak var document: TextDocument?
    private var lastDigits = 0

    override var isFlipped: Bool { true }

    private var numberFont: NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: max(9, Prefs.fontSize - 2), weight: .regular)
    }

    func updateThickness() {
        let count = document?.lineTable.lineCount ?? 1
        let digits = max(3, String(count).count)
        guard digits != lastDigits else { return }
        lastDigits = digits
        let width = ("8" as NSString).size(withAttributes: [.font: numberFont]).width
        ruleThickness = ceil(width * CGFloat(digits) + 18)
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()

        guard let tv = clientView as? NSTextView, let lm = tv.layoutManager, let tc = tv.textContainer,
              let table = document?.lineTable else { return }
        let origin = tv.textContainerOrigin
        let visible = tv.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphRange = lm.glyphRange(forBoundingRect: visible, in: tc)
        let currentLine = table.line(containing: min(tv.selectedRange().location, tv.textStorage?.length ?? 0))
        let font = numberFont

        func draw(line: Int, fragmentRect: NSRect, baseline: CGFloat?) {
            let current = line == currentLine
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: current ? NSColor.labelColor : NSColor.tertiaryLabelColor,
            ]
            let label = String(line + 1) as NSString
            let size = label.size(withAttributes: attrs)
            let p = convert(NSPoint(x: 0, y: fragmentRect.minY + origin.y), from: tv)
            let baselineOffset = baseline ?? (fragmentRect.height * 0.8)
            let y = p.y + baselineOffset - font.ascender
            label.draw(at: NSPoint(x: bounds.maxX - size.width - 8, y: y), withAttributes: attrs)
        }

        lm.enumerateLineFragments(forGlyphRange: glyphRange) { fragmentRect, _, _, fragmentGlyphs, _ in
            let charIndex = lm.characterIndexForGlyph(at: fragmentGlyphs.location)
            let line = table.line(containing: charIndex)
            guard table.lineStart(line) == charIndex else { return }
            let baseline = lm.location(forGlyphAt: fragmentGlyphs.location).y
            draw(line: line, fragmentRect: fragmentRect, baseline: baseline)
        }
        // The empty last line after a trailing newline (or an empty document).
        let extra = lm.extraLineFragmentRect
        if lm.extraLineFragmentTextContainer != nil, extra.height > 0, extra.intersects(visible) {
            draw(line: table.lineCount - 1, fragmentRect: extra, baseline: nil)
        }
    }
}
