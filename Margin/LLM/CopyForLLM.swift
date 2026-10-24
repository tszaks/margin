import Foundation

nonisolated enum DocumentKind: String, Sendable, Equatable {
    case markdown, text

    var fenceLanguage: String { self == .markdown ? "markdown" : "text" }

    static func detect(typeIdentifierConformsToMarkdown: Bool, pathExtension: String?) -> DocumentKind {
        if typeIdentifierConformsToMarkdown { return .markdown }
        if let ext = pathExtension?.lowercased(), ["md", "markdown", "mdown", "mkd", "mkdn"].contains(ext) {
            return .markdown
        }
        return .text
    }
}

/// A selection described in 1-based line numbers.
nonisolated struct LineSelection: Equatable, Sendable {
    var startLine: Int
    var endLine: Int
    var text: String
}

nonisolated enum CopyForLLM {
    static let untitledLabel = "Untitled (not saved)"

    static func format(path: String?, kind: DocumentKind, selection: LineSelection?) -> String {
        let label = path ?? untitledLabel
        guard let selection, !selection.text.isEmpty else { return label }
        let range = selection.startLine == selection.endLine
            ? "line \(selection.startLine)"
            : "lines \(selection.startLine)-\(selection.endLine)"
        var body = selection.text
        if body.hasSuffix("\r\n") { body.removeLast(2) } else if body.hasSuffix("\n") { body.removeLast() }
        let fence = String(repeating: "`", count: max(3, longestBacktickRun(in: body) + 1))
        return "\(label) \(range):\n\(fence)\(kind.fenceLanguage)\n\(body)\n\(fence)"
    }

    static func statusMessage(name: String, selection: LineSelection?) -> String {
        guard let selection, !selection.text.isEmpty else { return "Copied for LLM: \(name)" }
        if selection.startLine == selection.endLine {
            return "Copied for LLM: \(name) line \(selection.startLine)"
        }
        return "Copied for LLM: \(name) lines \(selection.startLine)-\(selection.endLine)"
    }

    static func longestBacktickRun(in text: String) -> Int {
        var longest = 0, current = 0
        for byte in text.utf8 {
            if byte == 0x60 { current += 1; longest = max(longest, current) } else { current = 0 }
        }
        return longest
    }
}
