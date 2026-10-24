import XCTest
@testable import Margin

final class MarkdownTokenizerTests: XCTestCase {
    private func spans(_ line: String, inFence: Bool = false) -> [MDSpan] {
        MarkdownTokenizer.tokenize(line: line, inFence: inFence).spans
    }

    private func has(_ spans: [MDSpan], _ style: MDStyle, _ loc: Int, _ len: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(spans.contains(MDSpan(range: NSRange(location: loc, length: len), style: style)),
                      "missing \(style) at \(loc),\(len) in \(spans)", file: file, line: line)
    }

    func testHeadings() {
        let s = spans("## Title")
        has(s, .markup, 0, 3)
        has(s, .heading(2), 3, 5)
        has(spans("# One"), .heading(1), 2, 3)
        has(spans("###### Six"), .heading(6), 7, 3)
        XCTAssertFalse(spans("####### seven").contains { if case .heading = $0.style { return true } else { return false } })
        XCTAssertFalse(spans("#hashtag").contains { if case .heading = $0.style { return true } else { return false } })
    }

    func testBoldItalicStrike() {
        let b = spans("a **bold** b")
        has(b, .bold, 4, 4); has(b, .markup, 2, 2); has(b, .markup, 8, 2)
        let i = spans("a *it* b")
        has(i, .italic, 3, 2); has(i, .markup, 2, 1); has(i, .markup, 5, 1)
        let u = spans("a _it_ b")
        has(u, .italic, 3, 2)
        let bi = spans("***both***")
        has(bi, .boldItalic, 3, 4)
        let st = spans("~~gone~~")
        has(st, .strike, 2, 4)
    }

    func testSnakeCaseNotItalic() {
        XCTAssertTrue(spans("some_snake_case_word").isEmpty)
        XCTAssertTrue(spans("2 * 3 * 4").isEmpty)
    }

    func testInlineCode() {
        let s = spans("use `code *x*` here")
        has(s, .code, 4, 10); has(s, .markup, 4, 1); has(s, .markup, 13, 1)
        XCTAssertFalse(s.contains { $0.style == .italic }, "emphasis inside code must not be styled")
        let dbl = spans("``a ` b``")
        has(dbl, .code, 0, 9)
    }

    func testLinks() {
        let s = spans("see [text](http://x.com/a_b_c) ok")
        has(s, .linkText, 5, 4)
        has(s, .linkURL, 9, 21)
        XCTAssertFalse(s.contains { $0.style == .italic })
        let img = spans("![alt](pic.png)")
        has(img, .markup, 0, 1); has(img, .linkText, 2, 3)
    }

    func testBlockquoteAndLists() {
        let q = spans("> quoted *x*")
        has(q, .markup, 0, 2); has(q, .blockquote, 2, 10); has(q, .italic, 10, 1)
        has(spans("- item"), .markup, 0, 2)
        has(spans("12. item"), .markup, 0, 4)
        has(spans("  * nested"), .markup, 2, 2)
        has(spans("- [x] done"), .markup, 0, 6)
        has(spans("---"), .markup, 0, 3)
    }

    func testFences() {
        let open = MarkdownTokenizer.tokenize(line: "```swift", inFence: false)
        XCTAssertTrue(open.isFenceMarker); XCTAssertTrue(open.inFenceAfter)
        XCTAssertEqual(open.spans, [MDSpan(range: NSRange(location: 0, length: 8), style: .fenceMarker)])
        let body = MarkdownTokenizer.tokenize(line: "# not a heading *x*", inFence: true)
        XCTAssertFalse(body.isFenceMarker); XCTAssertTrue(body.inFenceAfter)
        XCTAssertEqual(body.spans, [MDSpan(range: NSRange(location: 0, length: 19), style: .codeBlock)])
        let close = MarkdownTokenizer.tokenize(line: "```", inFence: true)
        XCTAssertTrue(close.isFenceMarker); XCTAssertFalse(close.inFenceAfter)
        // a fence line with an info string does not close a block
        XCTAssertTrue(MarkdownTokenizer.tokenize(line: "```swift", inFence: true).inFenceAfter)
        XCTAssertTrue(MarkdownTokenizer.tokenize(line: "~~~", inFence: false).inFenceAfter)
    }

    func testEmptyAndPlain() {
        XCTAssertTrue(spans("").isEmpty)
        XCTAssertTrue(spans("just words here.").isEmpty)
    }

    func testHeadingWithInlineStyles() {
        let s = spans("# Hello **world**")
        has(s, .heading(1), 2, 15); has(s, .bold, 10, 5)
    }
}

final class MarkdownRendererTests: XCTestCase {
    func testTableRendersAsTable() {
        let html = MarkdownRenderer.html(from: "| a | b |\n|---|---|\n| 1 | 2 |\n")
        XCTAssertTrue(html.contains("<table>"), html)
        XCTAssertTrue(html.contains("<td>1</td>"), html)
        XCTAssertTrue(html.contains("<th>a</th>"), html)
    }

    func testTaskListRendersCheckbox() {
        let html = MarkdownRenderer.html(from: "- [ ] todo\n- [x] done\n")
        XCTAssertTrue(html.contains("<input type=\"checkbox\" disabled> todo"), html)
        XCTAssertTrue(html.contains("<input type=\"checkbox\" disabled checked> done"), html)
    }

    func testStrikethrough() {
        let html = MarkdownRenderer.html(from: "~~gone~~")
        XCTAssertTrue(html.contains("<del>gone</del>"), html)
    }

    func testBasics() {
        let html = MarkdownRenderer.html(from: "# Hi\n\nSome **bold** and `code`.\n")
        XCTAssertTrue(html.contains("<h1>Hi</h1>"), html)
        XCTAssertTrue(html.contains("<strong>bold</strong>"), html)
        XCTAssertTrue(html.contains("<code>code</code>"), html)
    }

    func testCodeAndTextAreEscaped() {
        let html = MarkdownRenderer.html(from: "1 < 2 & 3\n\n```html\n<div class=\"x\">hi</div>\n```\n\n`<b>`")
        XCTAssertTrue(html.contains("1 &lt; 2 &amp; 3"), html)
        XCTAssertTrue(html.contains("&lt;div class=&quot;x&quot;&gt;hi&lt;/div&gt;"), html)
        XCTAssertFalse(html.contains("<div"), html)
        XCTAssertTrue(html.contains("<code>&lt;b&gt;</code>"), html)
    }

    func testHeadingKeepsInlineMarkup() {
        let html = MarkdownRenderer.html(from: "# Hello **world** `x`")
        XCTAssertTrue(html.contains("<h1>Hello <strong>world</strong> <code>x</code></h1>"), html)
    }

    func testTightListHasNoParagraphsLooseListDoes() {
        let tight = MarkdownRenderer.html(from: "- a\n- b\n")
        XCTAssertTrue(tight.contains("<li>a</li>"), tight)
        let loose = MarkdownRenderer.html(from: "- a\n\n- b\n")
        XCTAssertTrue(loose.contains("<li><p>a</p>"), loose)
    }

    func testTableAlignmentAndJavascriptLinkBlocked() {
        let html = MarkdownRenderer.html(from: "| a | b |\n|:--|--:|\n| 1 | 2 |\n\n[x](javascript:alert(1))")
        XCTAssertTrue(html.contains("<th align=\"left\">a</th>"), html)
        XCTAssertTrue(html.contains("<td align=\"right\">2</td>"), html)
        XCTAssertFalse(html.contains("javascript:"), html)
    }
}
