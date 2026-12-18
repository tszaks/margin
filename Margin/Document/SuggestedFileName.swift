import Foundation

nonisolated enum SuggestedFileName {
    static func from(_ text: String) -> String? {
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)[...]
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            lines = lines[(end + 1)...]
        }

        var first: Substring?
        var fence: Substring?
        for line in lines {
            let content = line.drop(while: { $0 == " " })
            guard !content.isEmpty else { continue }
            let indented = line.starts(with: "    ")
            if let opening = fence {
                if !indented, content.hasPrefix(opening),
                   content.drop(while: { $0 == opening.first }).allSatisfy(\.isWhitespace) {
                    fence = nil
                }
                continue
            }
            if !indented, content.hasPrefix("```") || content.hasPrefix("~~~") {
                let marker = content.prefix(while: { $0 == content.first })
                if marker.first == "~" || !content.dropFirst(marker.count).contains("`") {
                    fence = marker
                    continue
                }
            }
            if !indented, content.first == "#", content.dropFirst().first?.isWhitespace ?? true {
                return clean(content)
            }
            if first == nil, !content.allSatisfy(\.isWhitespace) { first = content }
        }
        return first.flatMap(clean)
    }

    private static func clean(_ line: Substring) -> String? {
        let prefix = #"^\s*(?:>\s*|(?:#{1,6}|[-*+]|\d+[.)]|\[[ xX]\])(?:\s+|$))*"#
        let source = String(line).replacingOccurrences(of: prefix, with: "", options: .regularExpression)
        // Parse just the selected line so inline markup and image labels follow Markdown rules.
        let inline = try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        let plain = inline.map { String($0.characters) } ?? source
        let words = plain.split { $0.isWhitespace || $0 == "/" || $0 == ":" || $0.unicodeScalars.first?.properties.generalCategory == .control }
        let name = words.joined(separator: " ").drop(while: { $0 == "." || $0 == " " })
        var result = name.prefix(60)
        if result.endIndex < name.endIndex, name[result.endIndex] != " ",
           let space = result.lastIndex(of: " ") {
            result = result[..<space]
        }
        while let last = result.last, last.isWhitespace || last.isPunctuation {
            result.removeLast()
        }
        return result.isEmpty ? nil : String(result)
    }
}
