import Foundation

nonisolated enum MDStyle: Equatable, Sendable {
    case heading(Int)
    case markup
    case bold
    case italic
    case boldItalic
    case code
    case codeBlock
    case fenceMarker
    case blockquote
    case linkText
    case linkURL
    case strike
}

/// A styled range. `range` is in UTF-16 units relative to the start of the line.
nonisolated struct MDSpan: Equatable, Sendable {
    var range: NSRange
    var style: MDStyle
}

nonisolated struct MDLineResult: Equatable, Sendable {
    var spans: [MDSpan]
    var inFenceAfter: Bool
    /// True for the opening and closing line of a fenced code block.
    var isFenceMarker: Bool
}

nonisolated enum MarkdownTokenizer {
    private static func regex(_ pattern: String) -> NSRegularExpression {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern)
    }

    nonisolated(unsafe) private static let fenceRE = regex("^ {0,3}(`{3,}|~{3,})(.*)$")
    nonisolated(unsafe) private static let headingRE = regex("^ {0,3}(#{1,6})(?:[ \\t]+|$)")
    nonisolated(unsafe) private static let ruleRE = regex("^ {0,3}([-*_])(?:[ \\t]*\\1){2,}[ \\t]*$")
    nonisolated(unsafe) private static let quoteRE = regex("^(?: {0,3}>[ ]?)+")
    nonisolated(unsafe) private static let listRE = regex("^([ \\t]*)([-*+]|\\d{1,9}[.)])([ \\t]+)(\\[[ xX]\\][ \\t]+)?")
    nonisolated(unsafe) private static let linkRE = regex("(!?)\\[([^\\]\\n]*)\\]\\(([^)\\n]*)\\)")
    nonisolated(unsafe) private static let bareURLRE = regex("(?<![(\\[<\"'])\\bhttps?://[^\\s<>)\\]]+")
    nonisolated(unsafe) private static let boldItalicRE = regex("(\\*\\*\\*|___)(?=\\S)(.+?)(?<=\\S)\\1")
    nonisolated(unsafe) private static let boldRE = regex("(\\*\\*|__)(?=\\S)(.+?)(?<=\\S)\\1")
    nonisolated(unsafe) private static let italicStarRE = regex("(?<![*\\\\])\\*(?![\\s*])(.+?)(?<![\\s*\\\\])\\*(?!\\*)")
    nonisolated(unsafe) private static let italicUnderRE = regex("(?<![\\w_\\\\])_(?![\\s_])(.+?)(?<![\\s_\\\\])_(?![\\w_])")
    nonisolated(unsafe) private static let strikeRE = regex("~~(?=\\S)(.+?)(?<=\\S)~~")

    /// Tokenize one line (without its trailing newline).
    static func tokenize(line: String, inFence: Bool) -> MDLineResult {
        let ns = line as NSString
        let full = NSRange(location: 0, length: ns.length)
        var spans = [MDSpan]()

        if let m = fenceRE.firstMatch(in: line, range: full) {
            let rest = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            if inFence {
                if rest.isEmpty {
                    return MDLineResult(spans: [MDSpan(range: full, style: .fenceMarker)], inFenceAfter: false, isFenceMarker: true)
                }
            } else {
                return MDLineResult(spans: [MDSpan(range: full, style: .fenceMarker)], inFenceAfter: true, isFenceMarker: true)
            }
        }
        if inFence {
            let spans = ns.length > 0 ? [MDSpan(range: full, style: .codeBlock)] : []
            return MDLineResult(spans: spans, inFenceAfter: true, isFenceMarker: false)
        }
        if ns.length == 0 { return MDLineResult(spans: [], inFenceAfter: false, isFenceMarker: false) }

        var inlineStart = 0

        if let m = headingRE.firstMatch(in: line, range: full) {
            let level = m.range(at: 1).length
            spans.append(MDSpan(range: m.range, style: .markup))
            inlineStart = NSMaxRange(m.range)
            if inlineStart < ns.length {
                spans.append(MDSpan(range: NSRange(location: inlineStart, length: ns.length - inlineStart), style: .heading(level)))
            }
        } else if ruleRE.firstMatch(in: line, range: full) != nil {
            return MDLineResult(spans: [MDSpan(range: full, style: .markup)], inFenceAfter: false, isFenceMarker: false)
        } else if let m = quoteRE.firstMatch(in: line, range: full) {
            spans.append(MDSpan(range: m.range, style: .markup))
            inlineStart = NSMaxRange(m.range)
            if inlineStart < ns.length {
                spans.append(MDSpan(range: NSRange(location: inlineStart, length: ns.length - inlineStart), style: .blockquote))
            }
        } else if let m = listRE.firstMatch(in: line, range: full) {
            spans.append(MDSpan(range: NSRange(location: m.range(at: 2).location, length: m.range.length - m.range(at: 1).length), style: .markup))
            inlineStart = NSMaxRange(m.range)
        }

        if inlineStart < ns.length {
            inline(ns, from: inlineStart, into: &spans)
        }
        return MDLineResult(spans: spans, inFenceAfter: false, isFenceMarker: false)
    }

    private static func inline(_ ns: NSString, from start: Int, into spans: inout [MDSpan]) {
        let length = ns.length
        guard start < length else { return }

        // Quick exit: nothing that could start inline markup.
        var interesting = false
        for i in start..<length {
            switch ns.character(at: i) {
            case 0x60, 0x2A, 0x5F, 0x7E, 0x5B: interesting = true
            default: break
            }
            if interesting { break }
        }
        if !interesting {
            interesting = ns.range(of: "http", options: [], range: NSRange(location: start, length: length - start)).location != NSNotFound
        }
        if !interesting { return }

        var masks = [NSRange]()
        func masked(_ r: NSRange) -> Bool { masks.contains { NSIntersectionRange($0, r).length > 0 } }
        let region = NSRange(location: start, length: length - start)
        let line = ns as String

        // 1. inline code
        var i = start
        while i < length {
            let c = ns.character(at: i)
            if c == 0x5C { i += 2; continue }
            if c == 0x60 {
                var n = 0
                while i + n < length, ns.character(at: i + n) == 0x60 { n += 1 }
                var j = i + n
                var closeStart = -1
                while j < length {
                    if ns.character(at: j) == 0x60 {
                        var m = 0
                        while j + m < length, ns.character(at: j + m) == 0x60 { m += 1 }
                        if m == n { closeStart = j; break }
                        j += m
                    } else { j += 1 }
                }
                if closeStart >= 0 {
                    let whole = NSRange(location: i, length: closeStart + n - i)
                    spans.append(MDSpan(range: whole, style: .code))
                    spans.append(MDSpan(range: NSRange(location: i, length: n), style: .markup))
                    spans.append(MDSpan(range: NSRange(location: closeStart, length: n), style: .markup))
                    masks.append(whole)
                    i = closeStart + n
                } else {
                    i += n
                }
                continue
            }
            i += 1
        }

        // 2. links and images
        for m in linkRE.matches(in: line, range: region) where !masked(m.range) {
            let bang = m.range(at: 1), text = m.range(at: 2), url = m.range(at: 3)
            if bang.length > 0 { spans.append(MDSpan(range: bang, style: .markup)) }
            spans.append(MDSpan(range: NSRange(location: text.location - 1, length: 1), style: .markup))
            if text.length > 0 { spans.append(MDSpan(range: text, style: .linkText)) }
            let urlPart = NSRange(location: text.location + text.length, length: NSMaxRange(m.range) - (text.location + text.length))
            spans.append(MDSpan(range: urlPart, style: .linkURL))
            masks.append(NSRange(location: url.location - 1, length: url.length + 2))
        }
        for m in bareURLRE.matches(in: line, range: region) where !masked(m.range) {
            spans.append(MDSpan(range: m.range, style: .linkText))
            masks.append(m.range)
        }

        // 3. emphasis
        func emphasis(_ re: NSRegularExpression, delimiter: Int?, innerGroup: Int, style: MDStyle) {
            for m in re.matches(in: line, range: region) where !masked(m.range) {
                let inner = m.range(at: innerGroup)
                let d = delimiter ?? (inner.location - m.range.location)
                spans.append(MDSpan(range: inner, style: style))
                spans.append(MDSpan(range: NSRange(location: m.range.location, length: d), style: .markup))
                spans.append(MDSpan(range: NSRange(location: NSMaxRange(inner), length: d), style: .markup))
            }
        }
        emphasis(boldItalicRE, delimiter: 3, innerGroup: 2, style: .boldItalic)
        emphasis(boldRE, delimiter: 2, innerGroup: 2, style: .bold)
        emphasis(italicStarRE, delimiter: 1, innerGroup: 1, style: .italic)
        emphasis(italicUnderRE, delimiter: 1, innerGroup: 1, style: .italic)
        emphasis(strikeRE, delimiter: 2, innerGroup: 1, style: .strike)
    }
}
