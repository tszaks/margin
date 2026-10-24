import AppKit

/// Applies markdown styling as text attributes. Attributes are never saved; saving uses the plain string.
final class MarkdownStyler {
    static let maxStyledLength = 2 * 1024 * 1024
    private static let headingScale: [CGFloat] = [1.5, 1.3, 1.15, 1.05, 1.0, 1.0]

    private let storage: NSTextStorage
    var enabled = false
    var baseFont: NSFont = Prefs.baseFont
    /// Offsets of the opening/closing lines of fenced code blocks.
    private var fenceMarkerStarts = [Int]()

    init(storage: NSTextStorage) {
        self.storage = storage
    }

    private var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: baseFont, .foregroundColor: NSColor.labelColor]
    }

    /// Resets attributes over the whole text and styles it (markdown) or leaves it plain.
    func restyleAll() {
        fontCache.removeAll()
        let length = storage.length
        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: NSRange(location: 0, length: length))
        fenceMarkerStarts = []
        if enabled, length <= Self.maxStyledLength {
            let ns = storage.mutableString
            var loc = 0
            var inFence = false
            while loc < length {
                let lineRange = ns.lineRange(for: NSRange(location: loc, length: 0))
                let result = styleLine(ns, lineRange: lineRange, inFence: inFence)
                if result.isFenceMarker { fenceMarkerStarts.append(lineRange.location) }
                inFence = result.inFenceAfter
                loc = NSMaxRange(lineRange)
            }
        }
        storage.endEditing()
    }

    /// Called from didProcessEditing with the edited range in new coordinates.
    func handleEdit(editedRange: NSRange, changeInLength delta: Int) {
        guard enabled, storage.length <= Self.maxStyledLength else {
            if !enabled || storage.length > Self.maxStyledLength { resetPlain(around: editedRange) }
            return
        }
        let ns = storage.mutableString
        let newPara = ns.paragraphRange(for: NSRange(location: min(editedRange.location, ns.length), length: min(editedRange.length, max(0, ns.length - editedRange.location))))
        let oldParaEnd = NSMaxRange(newPara) - delta

        let firstFence = lowerBound(fenceMarkerStarts, newPara.location)
        let touchedFence = firstFence < fenceMarkerStarts.count && fenceMarkerStarts[firstFence] < max(oldParaEnd, newPara.location + 1)
        if touchedFence || rangeHasFenceLine(ns, newPara) {
            restyleAllInEdit()
            return
        }
        if delta != 0 {
            for i in lowerBound(fenceMarkerStarts, oldParaEnd)..<fenceMarkerStarts.count { fenceMarkerStarts[i] += delta }
        }
        let inFence = firstFence % 2 == 1
        storage.setAttributes(baseAttributes, range: newPara)
        var loc = newPara.location
        while loc < NSMaxRange(newPara) {
            let lineRange = ns.lineRange(for: NSRange(location: loc, length: 0))
            _ = styleLine(ns, lineRange: lineRange, inFence: inFence)
            loc = NSMaxRange(lineRange)
        }
    }

    /// Index of the first element >= value in a sorted array.
    private func lowerBound(_ array: [Int], _ value: Int) -> Int {
        var lo = 0, hi = array.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if array[mid] < value { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    private func resetPlain(around range: NSRange) {
        let ns = storage.mutableString
        guard ns.length > 0 else { return }
        let loc = min(range.location, ns.length)
        let para = ns.paragraphRange(for: NSRange(location: loc, length: min(range.length, ns.length - loc)))
        storage.setAttributes(baseAttributes, range: para)
    }

    /// Full restyle while inside didProcessEditing (no begin/endEditing allowed to nest oddly).
    private func restyleAllInEdit() {
        let length = storage.length
        storage.setAttributes(baseAttributes, range: NSRange(location: 0, length: length))
        fenceMarkerStarts = []
        let ns = storage.mutableString
        var loc = 0
        var inFence = false
        while loc < length {
            let lineRange = ns.lineRange(for: NSRange(location: loc, length: 0))
            let result = styleLine(ns, lineRange: lineRange, inFence: inFence)
            if result.isFenceMarker { fenceMarkerStarts.append(lineRange.location) }
            inFence = result.inFenceAfter
            loc = NSMaxRange(lineRange)
        }
    }

    private func rangeHasFenceLine(_ ns: NSString, _ range: NSRange) -> Bool {
        var loc = range.location
        while loc < NSMaxRange(range) {
            let lr = ns.lineRange(for: NSRange(location: loc, length: 0))
            var i = lr.location
            var spaces = 0
            while i < NSMaxRange(lr), spaces < 3, ns.character(at: i) == 0x20 { i += 1; spaces += 1 }
            if i + 2 < NSMaxRange(lr) {
                let c = ns.character(at: i)
                if (c == 0x60 || c == 0x7E), ns.character(at: i + 1) == c, ns.character(at: i + 2) == c { return true }
            }
            loc = NSMaxRange(lr)
        }
        return false
    }

    private func styleLine(_ ns: NSString, lineRange: NSRange, inFence: Bool) -> MDLineResult {
        var contentRange = lineRange
        while contentRange.length > 0 {
            let last = ns.character(at: NSMaxRange(contentRange) - 1)
            if last == 0x0A || last == 0x0D || last == 0x2028 || last == 0x2029 { contentRange.length -= 1 } else { break }
        }
        let line = ns.substring(with: contentRange)
        let result = MarkdownTokenizer.tokenize(line: line, inFence: inFence)
        for span in result.spans {
            let r = NSRange(location: contentRange.location + span.range.location, length: span.range.length)
            guard r.length > 0, NSMaxRange(r) <= storage.length else { continue }
            apply(span.style, to: r)
        }
        return result
    }

    private func apply(_ style: MDStyle, to range: NSRange) {
        switch style {
        case .heading(let level):
            let scale = Self.headingScale[max(1, min(6, level)) - 1]
            modifyFonts(in: range) { font in
                self.cached(font, op: 1000 + level) {
                    let sized = NSFont(descriptor: font.fontDescriptor, size: self.baseFont.pointSize * scale) ?? font
                    return self.withTrait(sized, .boldFontMask)
                }
            }
        case .markup, .linkURL:
            storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: range)
        case .bold:
            modifyFonts(in: range) { self.withTrait($0, .boldFontMask) }
        case .italic:
            italicize(range)
        case .boldItalic:
            modifyFonts(in: range) { self.withTrait($0, .boldFontMask) }
            italicize(range)
        case .code:
            storage.addAttribute(.backgroundColor, value: NSColor.quaternarySystemFill, range: range)
            modifyFonts(in: range) { self.monospaced($0) }
        case .codeBlock:
            storage.addAttribute(.backgroundColor, value: NSColor.quaternarySystemFill, range: range)
            modifyFonts(in: range) { self.monospaced($0) }
        case .fenceMarker:
            storage.addAttributes([.foregroundColor: NSColor.tertiaryLabelColor,
                                   .backgroundColor: NSColor.quaternarySystemFill], range: range)
            modifyFonts(in: range) { self.monospaced($0) }
        case .blockquote:
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: range)
        case .linkText:
            storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: range)
        case .strike:
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        }
    }

    private func modifyFonts(in range: NSRange, _ transform: (NSFont) -> NSFont) {
        var changes = [(NSRange, NSFont)]()
        storage.enumerateAttribute(.font, in: range) { value, r, _ in
            let font = (value as? NSFont) ?? baseFont
            changes.append((r, transform(font)))
        }
        for (r, f) in changes { storage.addAttribute(.font, value: f, range: r) }
    }

    private struct FontKey: Hashable {
        let name: String
        let size: CGFloat
        let op: Int
    }
    private var fontCache = [FontKey: NSFont]()

    private func cached(_ font: NSFont, op: Int, _ make: () -> NSFont) -> NSFont {
        let key = FontKey(name: font.fontName, size: font.pointSize, op: op)
        if let hit = fontCache[key] { return hit }
        let made = make()
        fontCache[key] = made
        return made
    }

    private func withTrait(_ font: NSFont, _ trait: NSFontTraitMask) -> NSFont {
        cached(font, op: Int(trait.rawValue)) { NSFontManager.shared.convert(font, toHaveTrait: trait) }
    }

    private func italicize(_ range: NSRange) {
        var obliqueRuns = [NSRange]()
        var changes = [(NSRange, NSFont)]()
        storage.enumerateAttribute(.font, in: range) { value, r, _ in
            let font = (value as? NSFont) ?? baseFont
            let converted = cached(font, op: Int(NSFontTraitMask.italicFontMask.rawValue)) {
                NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            if NSFontManager.shared.traits(of: converted).contains(.italicFontMask) {
                changes.append((r, converted))
            } else {
                obliqueRuns.append(r)
            }
        }
        for (r, f) in changes { storage.addAttribute(.font, value: f, range: r) }
        for r in obliqueRuns { storage.addAttribute(.obliqueness, value: 0.2, range: r) }
    }

    private func monospaced(_ font: NSFont) -> NSFont {
        cached(font, op: -1) {
            let bold = NSFontManager.shared.traits(of: font).contains(.boldFontMask)
            let size = baseFont.pointSize == font.pointSize && baseFont.fontDescriptor.symbolicTraits.contains(.monoSpace)
                ? font.pointSize : font.pointSize * 0.92
            return NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
        }
    }
}
