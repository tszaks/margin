import AppKit
import XCTest
@testable import Margin

final class SuggestedFileNameTests: XCTestCase {
    @MainActor
    func testPanelSuggestsOnlyForUntitledDocuments() throws {
        let document = TextDocument()
        defer { document.close() }
        try document.read(from: Data("# Q1 planning notes".utf8), ofType: TextDocument.markdownTypeID)
        let title = document.displayName
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Untitled"
        XCTAssertTrue(document.prepareSavePanel(panel))
        XCTAssertEqual(panel.nameFieldStringValue, "Q1 planning notes")
        XCTAssertEqual(document.displayName, title)

        document.fileURL = URL(fileURLWithPath: "/tmp/current.md")
        panel.nameFieldStringValue = "current.md"
        XCTAssertTrue(document.prepareSavePanel(panel))
        XCTAssertEqual(panel.nameFieldStringValue, "current.md")
    }

    func testFirstATXHeadingWins() {
        XCTAssertEqual(SuggestedFileName.from("Intro\n## Smaller\n#tag\n # First ###\n# Second"), "First")
        XCTAssertEqual(SuggestedFileName.from("# Q1 planning notes"), "Q1 planning notes")
    }

    func testFirstVisibleLine() {
        XCTAssertEqual(SuggestedFileName.from("\n \t\nFirst line.\nSecond"), "First line")
        XCTAssertEqual(SuggestedFileName.from("---\r\n# Hidden\r\n---\r\n## Visible"), "Visible")
        XCTAssertEqual(SuggestedFileName.from("````swift\n# Hidden\n```\n# Still hidden\n````\nVisible"), "Visible")
        XCTAssertEqual(SuggestedFileName.from("Intro\n~~~\n# Hidden\n~~~\n# Visible"), "Visible")
    }

    func testMarkupAndUnsafeCharacters() {
        for marker in ["> - [x]", "* [ ]", "+", "1.", ">"] {
            XCTAssertEqual(SuggestedFileName.from("\(marker) **Plan** _for_ [May](url) ![map](pic) ~~old~~ `v2`:"),
                           "Plan for May map old v2")
        }
        XCTAssertEqual(SuggestedFileName.from(" ...A/B:  C\u{7}D\tE,;."), "A B C D E")
        XCTAssertEqual(SuggestedFileName.from("# Café 👩🏽‍💻 東京"), "Café 👩🏽‍💻 東京")
    }

    func testLengthLimit() {
        let prose = "Tyler, you've been at Astral for 14 working days, and you've already accumulated enough real-world experience..."
        XCTAssertEqual(SuggestedFileName.from(prose), "Tyler, you've been at Astral for 14 working days, and you've")
        let word = String(repeating: "a", count: 54)
        XCTAssertEqual(SuggestedFileName.from(word + ", another word"), word)
        XCTAssertEqual(SuggestedFileName.from(String(repeating: "🦊", count: 70)), String(repeating: "🦊", count: 60))
    }

    func testKeepDefault() {
        for text in ["", " \n\t", "---\ntitle: Draft\n---", "```\n# Code", "# ...", "- [ ]"] {
            XCTAssertNil(SuggestedFileName.from(text), text)
        }
    }
}
