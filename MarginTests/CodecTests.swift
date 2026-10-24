import XCTest
@testable import Margin

final class CodecTests: XCTestCase {
    private func roundTrip(_ data: Data, file: StaticString = #filePath, line: UInt = #line) throws -> Data {
        let d = try TextFileCodec.decode(data)
        let e = TextFileCodec.encode(d.text, encoding: d.encoding, hasBOM: d.hasBOM, lineEnding: d.lineEnding)
        XCTAssertFalse(e.fellBackToUTF8, file: file, line: line)
        return e.data
    }

    func testUTF8RoundTrip() throws {
        let data = Data("héllo\nwörld ✓\n".utf8)
        let d = try TextFileCodec.decode(data)
        XCTAssertEqual(d.encoding, .utf8); XCTAssertFalse(d.hasBOM); XCTAssertEqual(d.lineEnding, .lf)
        XCTAssertEqual(try roundTrip(data), data)
    }

    func testUTF8BOMRoundTrip() throws {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data("abc\n".utf8)
        let d = try TextFileCodec.decode(data)
        XCTAssertTrue(d.hasBOM); XCTAssertEqual(d.text, "abc\n")
        XCTAssertEqual(try roundTrip(data), data)
    }

    func testUTF16LEBOMRoundTrip() throws {
        let data = Data([0xFF, 0xFE]) + "héllo\nx".data(using: .utf16LittleEndian)!
        let d = try TextFileCodec.decode(data)
        XCTAssertEqual(d.encoding, .utf16LE); XCTAssertTrue(d.hasBOM); XCTAssertEqual(d.text, "héllo\nx")
        XCTAssertEqual(try roundTrip(data), data)
    }

    func testUTF16BEBOMRoundTrip() throws {
        let data = Data([0xFE, 0xFF]) + "ab\n".data(using: .utf16BigEndian)!
        let d = try TextFileCodec.decode(data)
        XCTAssertEqual(d.encoding, .utf16BE)
        XCTAssertEqual(try roundTrip(data), data)
    }

    func testWindows1252RoundTrip() throws {
        let data = "caf\u{e9} \u{20ac}5\n".data(using: .windowsCP1252)!
        let d = try TextFileCodec.decode(data)
        XCTAssertEqual(d.encoding, .windows1252)
        XCTAssertEqual(d.text, "caf\u{e9} \u{20ac}5\n")
        XCTAssertEqual(try roundTrip(data), data)
    }

    func testCRLFRoundTrip() throws {
        let data = Data("a\r\nb\r\nc\r\n".utf8)
        let d = try TextFileCodec.decode(data)
        XCTAssertEqual(d.lineEnding, .crlf); XCTAssertEqual(d.text, "a\nb\nc\n")
        XCTAssertEqual(try roundTrip(data), data)
    }

    func testCRRoundTrip() throws {
        let data = Data("a\rb\rc".utf8)
        let d = try TextFileCodec.decode(data)
        XCTAssertEqual(d.lineEnding, .cr); XCTAssertEqual(d.text, "a\nb\nc")
        XCTAssertEqual(try roundTrip(data), data)
    }

    func testNoTrailingNewlineRoundTrip() throws {
        let data = Data("no newline at end".utf8)
        XCTAssertEqual(try roundTrip(data), data)
        let crlf = Data("a\r\nb".utf8)
        XCTAssertEqual(try roundTrip(crlf), crlf)
    }

    func testTrailingNewlinePresenceKept() throws {
        XCTAssertEqual(try TextFileCodec.decode(Data("a\n".utf8)).text, "a\n")
        XCTAssertEqual(try TextFileCodec.decode(Data("a".utf8)).text, "a")
    }

    func testEmptyFile() throws {
        let d = try TextFileCodec.decode(Data())
        XCTAssertEqual(d.text, ""); XCTAssertEqual(d.encoding, .utf8)
    }

    func testBinaryRefused() {
        let data = Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0x02])
        XCTAssertThrowsError(try TextFileCodec.decode(data)) { error in
            XCTAssertEqual(error.localizedDescription, "This looks like a binary file")
        }
    }

    func testEmojiIn1252FallsBackToUTF8() {
        let e = TextFileCodec.encode("caf\u{e9} 😀\n", encoding: .windows1252, hasBOM: false, lineEnding: .crlf)
        XCTAssertTrue(e.fellBackToUTF8)
        XCTAssertEqual(e.encoding, .utf8)
        XCTAssertEqual(String(data: e.data, encoding: .utf8), "caf\u{e9} 😀\r\n")
    }

    func testMixedLineEndingsPickDominant() throws {
        let d = try TextFileCodec.decode(Data("a\r\nb\r\nc\nd".utf8))
        XCTAssertEqual(d.lineEnding, .crlf)
        XCTAssertEqual(d.text, "a\nb\nc\nd")
    }

    func testLoneCRInsideLFFileIsKeptAsACharacter() throws {
        let data = Data("progress 10%\rprogress 20%\rdone\nnext\n".utf8)
        let d = try TextFileCodec.decode(data)
        XCTAssertEqual(d.lineEnding, .lf)
        XCTAssertEqual(d.text, "progress 10%\rprogress 20%\rdone\nnext\n")
        XCTAssertEqual(try roundTrip(data), data)
    }

    func testLoneCRInsideCRLFFileSurvivesRoundTrip() throws {
        for s in ["a\r\nb\rc\r\nd\r\n", "a\r\r\nb\r\n", "x\r\ny\r\nz\r"] {
            let data = Data(s.utf8)
            let d = try TextFileCodec.decode(data)
            XCTAssertEqual(d.lineEnding, .crlf, s)
            XCTAssertEqual(try roundTrip(data), data, s)
        }
    }

    func testInvalidUTF8FallsBackToLegacy() throws {
        let data = Data([0x63, 0x61, 0x66, 0xE9]) // "caf" + e-acute in Latin-1
        let d = try TextFileCodec.decode(data)
        XCTAssertEqual(d.encoding, .windows1252); XCTAssertEqual(d.text, "caf\u{e9}")
    }
}
