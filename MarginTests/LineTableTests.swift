import XCTest
@testable import Margin

final class LineTableTests: XCTestCase {
    func testBasics() {
        let t = LineTable(text: "ab\ncd\n\nef")
        XCTAssertEqual(t.starts, [0, 3, 6, 7])
        XCTAssertEqual(t.lineCount, 4)
        XCTAssertEqual(t.line(containing: 0), 0)
        XCTAssertEqual(t.line(containing: 2), 0)   // the newline belongs to its line
        XCTAssertEqual(t.line(containing: 3), 1)
        XCTAssertEqual(t.line(containing: 6), 2)
        XCTAssertEqual(t.line(containing: 9), 3)
    }

    func testEmptyAndTrailingNewline() {
        XCTAssertEqual(LineTable(text: "").lineCount, 1)
        XCTAssertEqual(LineTable(text: "a\n").lineCount, 2)
    }

    func testIncrementalMatchesRebuildOnRandomEdits() {
        var rng = SystemRandomNumberGenerator()
        let alphabet = ["a", "b", "\n", "\n", "é", "😀", " "]
        var text = NSMutableString(string: "hello\nworld\n\nfoo bar\nbaz")
        var table = LineTable(text: text as String)
        for _ in 0..<2000 {
            let len = text.length
            let loc = Int.random(in: 0...len, using: &rng)
            let maxDel = min(6, len - loc)
            var delLen = Int.random(in: 0...maxDel, using: &rng)
            // avoid cutting surrogate pairs
            if delLen > 0 {
                let r = text.rangeOfComposedCharacterSequences(for: NSRange(location: loc, length: delLen))
                if r.location != loc { continue }
                delLen = r.length
            }
            if loc < len, loc > 0, UTF16.isTrailSurrogate(text.character(at: loc)) { continue }
            let ins = (0..<Int.random(in: 0...4, using: &rng)).map { _ in alphabet.randomElement(using: &rng)! }.joined()
            let range = NSRange(location: loc, length: delLen)
            text.replaceCharacters(in: range, with: ins)
            table.edit(oldRange: range, newLength: (ins as NSString).length, in: text)
            XCTAssertEqual(table, LineTable(text: text as String), "after edit at \(loc) del \(delLen) ins \(ins.debugDescription)")
            if table != LineTable(text: text as String) { return }
        }
    }

    func testLargeFileIsFast() {
        let line = String(repeating: "x", count: 59) + "\n"
        let text = String(repeating: line, count: 90_000) // ~5.4 MB
        let buildStart = Date()
        let table = LineTable(text: text)
        let buildTime = Date().timeIntervalSince(buildStart)
        XCTAssertEqual(table.lineCount, 90_001)
        XCTAssertLessThan(buildTime, 5.0, "full build of a 5 MB file (debug build)")
        let ns = NSMutableString(string: text)
        var t = table
        let start = Date()
        for i in 0..<200 {
            let loc = (i * 12_345) % ns.length
            ns.insert("z", at: loc)
            t.edit(oldRange: NSRange(location: loc, length: 0), newLength: 1, in: ns)
        }
        let perEdit = Date().timeIntervalSince(start) / 200
        print("LineTable: build \(buildTime)s, per incremental edit \(perEdit * 1000) ms (debug build, 90k lines)")
        XCTAssertLessThan(perEdit, 0.05, "per incremental edit on a 90k-line table (debug build; Release is far faster)")
    }
}
