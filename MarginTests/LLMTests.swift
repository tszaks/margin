import XCTest
import UniformTypeIdentifiers
@testable import Margin

final class CopyForLLMTests: XCTestCase {
    func testSingleLine() {
        let s = LineSelection(startLine: 12, endLine: 12, text: "hello")
        XCTAssertEqual(CopyForLLM.format(path: "/a/notes.md", kind: .markdown, selection: s),
                       "/a/notes.md line 12:\n```markdown\nhello\n```")
    }

    func testMultiLine() {
        let s = LineSelection(startLine: 12, endLine: 20, text: "a\nb")
        XCTAssertEqual(CopyForLLM.format(path: "/a/notes.md", kind: .markdown, selection: s),
                       "/a/notes.md lines 12-20:\n```markdown\na\nb\n```")
    }

    func testSelectionEndingAfterNewlineDropsOneNewline() {
        let s = LineSelection(startLine: 3, endLine: 4, text: "a\nb\n")
        XCTAssertEqual(CopyForLLM.format(path: "/p.txt", kind: .text, selection: s), "/p.txt lines 3-4:\n```text\na\nb\n```")
    }

    func testTextWithFenceGetsLongerFence() {
        let s = LineSelection(startLine: 1, endLine: 3, text: "```swift\nx\n```")
        XCTAssertEqual(CopyForLLM.format(path: "/p.md", kind: .markdown, selection: s),
                       "/p.md lines 1-3:\n````markdown\n```swift\nx\n```\n````")
        let s2 = LineSelection(startLine: 1, endLine: 1, text: "`````")
        XCTAssertTrue(CopyForLLM.format(path: "/p.md", kind: .markdown, selection: s2).contains("``````markdown"))
    }

    func testNoSelectionIsJustThePath() {
        XCTAssertEqual(CopyForLLM.format(path: "/a/b c.md", kind: .markdown, selection: nil), "/a/b c.md")
        XCTAssertEqual(CopyForLLM.format(path: "/a/b.md", kind: .markdown, selection: LineSelection(startLine: 1, endLine: 1, text: "")), "/a/b.md")
    }

    func testUntitled() {
        XCTAssertEqual(CopyForLLM.format(path: nil, kind: .markdown, selection: nil), "Untitled (not saved)")
        let s = LineSelection(startLine: 1, endLine: 2, text: "x\ny")
        XCTAssertEqual(CopyForLLM.format(path: nil, kind: .text, selection: s), "Untitled (not saved) lines 1-2:\n```text\nx\ny\n```")
    }

    func testStatusMessage() {
        XCTAssertEqual(CopyForLLM.statusMessage(name: "notes.md", selection: LineSelection(startLine: 12, endLine: 20, text: "x")), "Copied for LLM: notes.md lines 12-20")
        XCTAssertEqual(CopyForLLM.statusMessage(name: "notes.md", selection: LineSelection(startLine: 5, endLine: 5, text: "x")), "Copied for LLM: notes.md line 5")
        XCTAssertEqual(CopyForLLM.statusMessage(name: "notes.md", selection: nil), "Copied for LLM: notes.md")
    }

    func testKindDetection() {
        XCTAssertEqual(DocumentKind.detect(typeIdentifierConformsToMarkdown: false, pathExtension: "MD"), .markdown)
        XCTAssertEqual(DocumentKind.detect(typeIdentifierConformsToMarkdown: false, pathExtension: "txt"), .text)
        XCTAssertEqual(DocumentKind.detect(typeIdentifierConformsToMarkdown: true, pathExtension: nil), .markdown)
    }
}

final class StateModelTests: XCTestCase {
    private func json(_ state: MarginState) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: state.jsonData()) as! [String: Any]
    }

    func testEncodesSchemaAndNulls() throws {
        let front = StateFront(path: nil, name: "Untitled", kind: "markdown", unsaved: true, lineCount: 1,
                               cursor: StateCursor(line: 1, column: 1), selection: nil)
        let state = MarginState(running: true, pid: 123, updated: "2026-10-24T14:03:11Z", front: front,
                                open: [StateOpenEntry(path: nil, name: "Untitled", kind: "markdown", unsaved: true, front: true)])
        let obj = try json(state)
        XCTAssertEqual(obj["app"] as? String, "Margin")
        XCTAssertEqual(obj["schema"] as? Int, 1)
        XCTAssertEqual(obj["running"] as? Bool, true)
        XCTAssertEqual(obj["pid"] as? Int, 123)
        let f = obj["front"] as! [String: Any]
        XCTAssertTrue(f["path"] is NSNull)
        XCTAssertTrue(f["selection"] is NSNull)
        XCTAssertEqual((f["cursor"] as! [String: Int])["line"], 1)
        let open = obj["open"] as! [[String: Any]]
        XCTAssertTrue(open[0]["path"] is NSNull)
        XCTAssertEqual(open[0]["front"] as? Bool, true)
    }

    func testStoppedState() throws {
        let obj = try json(.stopped(pid: 9, updated: "2026-10-24T14:03:11Z"))
        XCTAssertEqual(obj["running"] as? Bool, false)
        XCTAssertEqual((obj["open"] as! [Any]).count, 0)
        XCTAssertTrue(obj["front"] is NSNull)
    }

    func testPathWithSlashesNotEscaped() throws {
        let data = try MarginState(running: true, pid: 1, updated: "x", front: nil,
                                   open: [StateOpenEntry(path: "/a/b.md", name: "b.md", kind: "markdown", unsaved: false, front: true)]).jsonData()
        XCTAssertTrue(String(data: data, encoding: .utf8)!.contains("\"/a/b.md\""))
    }

    func testTimestampFormat() {
        let t = MarginState.timestamp(Date(timeIntervalSince1970: 0))
        XCTAssertEqual(t, "1970-01-01T00:00:00Z")
    }

    func testCursorAndSelectionLines() {
        let text = "alpha\nbeta\ngamma\n"
        let ns = text as NSString
        let table = LineTable(text: text)
        XCTAssertEqual(TextPosition.cursor(table: table, text: ns, offset: 0), StateCursor(line: 1, column: 1))
        XCTAssertEqual(TextPosition.cursor(table: table, text: ns, offset: 8), StateCursor(line: 2, column: 3))
        // select "beta\n" (offset 6, length 5): ends right after a newline, so it ends on line 2
        let sel = TextPosition.selection(table: table, text: ns, range: NSRange(location: 6, length: 5))!
        XCTAssertEqual(sel.startLine, 2); XCTAssertEqual(sel.endLine, 2); XCTAssertEqual(sel.text, "beta\n"); XCTAssertFalse(sel.truncated)
        // select "beta\ngam"
        let sel2 = TextPosition.selection(table: table, text: ns, range: NSRange(location: 6, length: 8))!
        XCTAssertEqual(sel2.endLine, 3)
        XCTAssertNil(TextPosition.selection(table: table, text: ns, range: NSRange(location: 3, length: 0)))
    }

    func testColumnsCountCharactersNotUTF16Units() {
        let text = "a😀é\u{0301}b\nnext" // emoji (2 units), e + combining accent (1 character, 2 units)
        let ns = text as NSString
        let table = LineTable(text: text)
        // offset after "a😀é́": 1 + 2 + 2 = 5 units, 3 characters -> column 4
        XCTAssertEqual(TextPosition.cursor(table: table, text: ns, offset: 5).column, 4)
        XCTAssertEqual(TextPosition.cursor(table: table, text: ns, offset: ns.length).line, 2)
        // FILE:L:C uses the same unit
        XCTAssertEqual(TextPosition.utf16Offset(inLine: "a😀é\u{0301}b", column: 4), 5)
        XCTAssertEqual(TextPosition.utf16Offset(inLine: "a😀é\u{0301}b", column: 99), 6)
        XCTAssertEqual(TextPosition.utf16Offset(inLine: "abc", column: 1), 0)
    }

    func testSelectionTruncatedAt20000() {
        let text = String(repeating: "a", count: 30_000)
        let table = LineTable(text: text)
        let sel = TextPosition.selection(table: table, text: text as NSString, range: NSRange(location: 0, length: 30_000))!
        XCTAssertTrue(sel.truncated)
        XCTAssertEqual(sel.text.utf16.count, 20_000)
        let small = TextPosition.selection(table: table, text: text as NSString, range: NSRange(location: 0, length: 20_000))!
        XCTAssertFalse(small.truncated)
    }

    func testTruncationDoesNotSplitSurrogatePair() {
        let text = String(repeating: "a", count: 19_999) + "😀" + "tail"
        let table = LineTable(text: text)
        let sel = TextPosition.selection(table: table, text: text as NSString, range: NSRange(location: 0, length: (text as NSString).length))!
        XCTAssertTrue(sel.truncated)
        XCTAssertEqual(sel.text.utf16.count, 19_999)
    }
}

final class MarginURLTests: XCTestCase {
    func testParseWithLineAndColumn() {
        let url = URL(string: "margin://open?path=%2FUsers%2Ftyler%2FMy%20Notes%2Fa%26b.md&line=42&column=7")!
        XCTAssertEqual(MarginURL.parse(url), MarginOpenRequest(path: "/Users/tyler/My Notes/a&b.md", line: 42, column: 7))
    }

    func testParsePathOnly() {
        XCTAssertEqual(MarginURL.parse(URL(string: "margin://open?path=/tmp/x.md")!), MarginOpenRequest(path: "/tmp/x.md", line: nil, column: nil))
    }

    func testRejectsRelativeAndWrongHost() {
        XCTAssertNil(MarginURL.parse(URL(string: "margin://open?path=x.md")!))
        XCTAssertNil(MarginURL.parse(URL(string: "margin://other?path=/x.md")!))
        XCTAssertNil(MarginURL.parse(URL(string: "https://open?path=/x.md")!))
    }

    func testMakeRoundTrip() {
        let url = MarginURL.make(path: "/a b/é&=?.md", line: 3, column: 4)!
        XCTAssertEqual(MarginURL.parse(url), MarginOpenRequest(path: "/a b/é&=?.md", line: 3, column: 4))
    }
}

final class TextStatsTests: XCTestCase {
    func testCounts() {
        let r = TextStats.count("one two\nthree  four\n" as NSString)
        XCTAssertEqual(r.words, 4)
        XCTAssertEqual(r.characters, 20)
        XCTAssertEqual(TextStats.count("" as NSString).words, 0)
    }
}

final class DocumentTypesTests: XCTestCase {
    /// The untitled Save panel builds its File Format menu from these.
    @MainActor
    func testSavePanelOffersMarkdownAndPlainText() {
        let types = TextDocument().writableTypes(for: .saveAsOperation)
        XCTAssertTrue(types.contains("net.daringfireball.markdown"), "\(types)")
        XCTAssertTrue(types.contains("public.plain-text"), "\(types)")
        XCTAssertEqual(NSDocumentController.shared.defaultType, "net.daringfireball.markdown", "new documents default to Markdown")
        XCTAssertEqual(UTType("net.daringfireball.markdown")?.preferredFilenameExtension, "md")
        XCTAssertEqual(UTType("public.plain-text")?.preferredFilenameExtension, "txt")
    }

    @MainActor
    func testNewDocumentIsMarkdown() {
        let doc = TextDocument()
        XCTAssertEqual(doc.kind, .markdown)
        XCTAssertNil(doc.fileURL)
    }
}
