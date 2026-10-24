import Foundation
import Markdown

/// Renders a swift-markdown tree to HTML.
///
/// swift-markdown ships `HTMLFormatter`, but it does not escape text or code (a `<div>` inside a code block
/// would render as a real element) and it flattens inline markup in headings, so Margin walks the tree itself.
nonisolated struct HTMLRenderer: MarkupVisitor {
    typealias Result = String

    private var tightStack = [Bool]()
    /// Folder of the document. Relative image paths are turned into `margin-file://` URLs under it.
    var baseDirectory: URL?

    init(baseDirectory: URL? = nil) { self.baseDirectory = baseDirectory }

    static let localScheme = "margin-file"

    /// Image sources the preview may load: https, data, or a local file served through `margin-file://`.
    static func imageSource(_ raw: String?, baseDirectory: URL?) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        let lower = raw.lowercased()
        if lower.hasPrefix("https:") || lower.hasPrefix("data:image/") { return escape(raw) }
        if lower.hasPrefix("http:") || lower.hasPrefix("javascript:") || lower.hasPrefix("vbscript:") || lower.hasPrefix("margin-file:") { return "" }
        var path: String
        if lower.hasPrefix("file://") { path = URL(string: raw)?.path ?? "" }
        else if raw.hasPrefix("/") { path = raw }
        else if let base = baseDirectory {
            let decoded = raw.removingPercentEncoding ?? raw
            path = base.appendingPathComponent(decoded).standardizedFileURL.path
        } else { return "" }
        path = (path as NSString).standardizingPath
        guard !path.isEmpty, let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return "" }
        return "\(localScheme)://local\(encoded)"
    }

    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        for ch in s.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.unicodeScalars.append(ch)
            }
        }
        return out
    }

    private static func safeURL(_ s: String?) -> String {
        guard let s, !s.isEmpty else { return "" }
        let lower = s.trimmingCharacters(in: .whitespaces).lowercased()
        if lower.hasPrefix("javascript:") || lower.hasPrefix("vbscript:") || lower.hasPrefix("data:text/html") { return "#" }
        return escape(s)
    }

    mutating func defaultVisit(_ markup: Markup) -> String {
        descend(markup)
    }

    private mutating func descend(_ markup: Markup) -> String {
        var out = ""
        for child in markup.children { out += visit(child) }
        return out
    }

    // MARK: Blocks

    mutating func visitBlockQuote(_ blockQuote: BlockQuote) -> String {
        "<blockquote>\n\(descend(blockQuote))</blockquote>\n"
    }

    mutating func visitCodeBlock(_ codeBlock: CodeBlock) -> String {
        var attr = ""
        if let lang = codeBlock.language, !lang.isEmpty { attr = " class=\"language-\(Self.escape(lang))\"" }
        return "<pre><code\(attr)>\(Self.escape(codeBlock.code))</code></pre>\n"
    }

    mutating func visitHeading(_ heading: Heading) -> String {
        let level = max(1, min(6, heading.level))
        return "<h\(level)>\(descend(heading))</h\(level)>\n"
    }

    mutating func visitThematicBreak(_ thematicBreak: ThematicBreak) -> String { "<hr>\n" }

    mutating func visitHTMLBlock(_ html: HTMLBlock) -> String { html.rawHTML }

    mutating func visitParagraph(_ paragraph: Paragraph) -> String {
        if tightStack.last == true, paragraph.parent is ListItem { return descend(paragraph) }
        return "<p>\(descend(paragraph))</p>\n"
    }

    mutating func visitUnorderedList(_ list: UnorderedList) -> String {
        tightStack.append(Self.isTight(list))
        defer { tightStack.removeLast() }
        return "<ul>\n\(descend(list))</ul>\n"
    }

    mutating func visitOrderedList(_ list: OrderedList) -> String {
        tightStack.append(Self.isTight(list))
        defer { tightStack.removeLast() }
        let start = list.startIndex != 1 ? " start=\"\(list.startIndex)\"" : ""
        return "<ol\(start)>\n\(descend(list))</ol>\n"
    }

    mutating func visitListItem(_ item: ListItem) -> String {
        var out = "<li>"
        if let checkbox = item.checkbox {
            out += "<input type=\"checkbox\" disabled" + (checkbox == .checked ? " checked" : "") + "> "
        }
        out += descend(item)
        // keep nested block output on its own lines
        return out + "</li>\n"
    }

    /// The AST does not record tight/loose, so look at the source lines: a list is loose when a blank line
    /// separates items, or separates blocks inside one item.
    private static func isTight(_ list: Markup) -> Bool {
        var previousEnd: Int?
        for item in list.children {
            guard let range = item.range else { return true }
            if let previousEnd, range.lowerBound.line > previousEnd + 1 { return false }
            var blockEnd: Int?
            for block in item.children {
                guard let r = block.range else { continue }
                if let blockEnd, r.lowerBound.line > blockEnd + 1 { return false }
                blockEnd = r.upperBound.line
            }
            previousEnd = blockEnd ?? range.upperBound.line
        }
        return true
    }

    mutating func visitTable(_ table: Markdown.Table) -> String {
        let aligns = table.columnAlignments
        func attr(_ index: Int) -> String {
            guard index < aligns.count, let a = aligns[index] else { return "" }
            switch a {
            case .left: return " align=\"left\""
            case .center: return " align=\"center\""
            case .right: return " align=\"right\""
            }
        }
        var out = "<table>\n<thead>\n<tr>"
        for (i, cell) in table.head.cells.enumerated() { out += "<th\(attr(i))>\(descend(cell))</th>" }
        out += "</tr>\n</thead>\n"
        if !Array(table.body.rows).isEmpty {
            out += "<tbody>\n"
            for row in table.body.rows {
                out += "<tr>"
                for (i, cell) in row.cells.enumerated() { out += "<td\(attr(i))>\(descend(cell))</td>" }
                out += "</tr>\n"
            }
            out += "</tbody>\n"
        }
        return out + "</table>\n"
    }

    // MARK: Inline

    mutating func visitText(_ text: Text) -> String { Self.escape(text.string) }
    mutating func visitInlineCode(_ code: InlineCode) -> String { "<code>\(Self.escape(code.code))</code>" }
    mutating func visitEmphasis(_ e: Emphasis) -> String { "<em>\(descend(e))</em>" }
    mutating func visitStrong(_ s: Strong) -> String { "<strong>\(descend(s))</strong>" }
    mutating func visitStrikethrough(_ s: Strikethrough) -> String { "<del>\(descend(s))</del>" }
    mutating func visitInlineHTML(_ html: InlineHTML) -> String { html.rawHTML }
    mutating func visitLineBreak(_ b: LineBreak) -> String { "<br>\n" }
    mutating func visitSoftBreak(_ b: SoftBreak) -> String { "\n" }

    mutating func visitLink(_ link: Markdown.Link) -> String {
        "<a href=\"\(Self.safeURL(link.destination))\">\(descend(link))</a>"
    }

    mutating func visitImage(_ image: Markdown.Image) -> String {
        var out = "<img src=\"\(Self.imageSource(image.source, baseDirectory: baseDirectory))\" alt=\"\(Self.escape(image.plainText))\""
        if let title = image.title, !title.isEmpty { out += " title=\"\(Self.escape(title))\"" }
        return out + ">"
    }

    mutating func visitSymbolLink(_ link: SymbolLink) -> String {
        "<code>\(Self.escape(link.destination ?? ""))</code>"
    }
}
