import XCTest
@testable import Margin

/// Typing and loading cost on big files, measured through the real TextDocument path
/// (line table update + markdown restyle on every edit).
final class PerformanceTests: XCTestCase {
    static var isDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    private func markdown(approxBytes: Int) -> String {
        var out = ""
        var i = 0
        while out.utf8.count < approxBytes {
            i += 1
            switch i % 6 {
            case 0: out += "## Section \(i)\n\n"
            case 1: out += "Paragraph \(i) with **bold** and *italic* and `code` and a [link](http://x.com/\(i)) and more words.\n\n"
            case 2: out += "- item \(i) one\n- item \(i) two with _emphasis_\n- [ ] task \(i)\n\n"
            case 3: out += "> quote \(i) with ~~strike~~\n\n"
            case 4: out += "```python\nprint(\(i))  # *not styled*\n```\n\n"
            default: out += "| a | b |\n|---|---|\n| \(i) | \(i + 1) |\n\n"
            }
        }
        return out
    }

    @MainActor
    func testTypingInOneMegabyteMarkdownStaysFast() throws {
        let text = markdown(approxBytes: 1_000_000)
        let doc = TextDocument()
        let loadStart = Date()
        try doc.read(from: Data(text.utf8), ofType: TextDocument.markdownTypeID)
        let load = Date().timeIntervalSince(loadStart)
        XCTAssertTrue(doc.styler.enabled)

        let ns = doc.nsText
        var worst = 0.0, total = 0.0
        let edits = 300
        for i in 0..<edits {
            // type a character in the middle region, away from the start
            // find a position inside a plain paragraph line (after the first 12 chars of a "Paragraph" line)
            let probe = ns.range(of: "Paragraph ", options: [], range: NSRange(location: ns.length / 2 + i * 600, length: ns.length / 2 - i * 600 - 10))
            let loc = probe.location + 12
            let t = Date()
            doc.textStorage.replaceCharacters(in: NSRange(location: loc, length: 0), with: "x")
            let dt = Date().timeIntervalSince(t)
            total += dt; worst = max(worst, dt)
        }
        // type a fence line: forces a whole-document restyle (rare)
        let fenceStart = Date()
        doc.textStorage.replaceCharacters(in: NSRange(location: ns.length / 2, length: 0), with: "```\n")
        let fence = Date().timeIntervalSince(fenceStart)

        print("PERF (\(Self.isDebugBuild ? "debug" : "release") build, 1 MB markdown, \(doc.lineTable.lineCount) lines): load+style \(load) s, " +
              "per keystroke avg \(total / Double(edits) * 1000) ms worst \(worst * 1000) ms, fence-line edit (full restyle) \(fence) s")
        // Debug builds are many times slower than Release; the Release numbers are printed above when run with -configuration Release.
        let limit = Self.isDebugBuild ? 0.05 : 0.008
        XCTAssertLessThan(total / Double(edits), limit, "average keystroke cost")
        // the incremental line table must still equal a rebuild
        XCTAssertEqual(doc.lineTable, LineTable(doc.nsText))
    }

    @MainActor
    func testFiveMegabytePlainTextLoadAndType() throws {
        let line = "The quick brown fox jumps over the lazy dog 0123456789 abcdefghijklmnopqrstuvwxyz.\n"
        let text = String(repeating: line, count: 65_000)
        let doc = TextDocument()
        doc.fileType = "public.plain-text"
        let loadStart = Date()
        try doc.read(from: Data(text.utf8), ofType: "public.plain-text")
        let load = Date().timeIntervalSince(loadStart)
        XCTAssertEqual(doc.lineTable.lineCount, 65_001)
        var total = 0.0
        for i in 0..<200 {
            let t = Date()
            doc.textStorage.replaceCharacters(in: NSRange(location: 2_000_000 + i * 3, length: 0), with: "y")
            total += Date().timeIntervalSince(t)
        }
        print("PERF (\(Self.isDebugBuild ? "debug" : "release") build, 5 MB txt): load \(load) s, per keystroke avg \(total / 200 * 1000) ms")
        XCTAssertLessThan(total / 200, Self.isDebugBuild ? 0.05 : 0.008)
        XCTAssertEqual(doc.lineTable, LineTable(doc.nsText))
    }
}
