import XCTest
@testable import Margin

/// Text must always wrap to the window and never slide sideways.
final class WrapTests: XCTestCase {
    @MainActor
    private func check(rulerOn: Bool, width: CGFloat) throws {
        UserDefaults.standard.set(rulerOn, forKey: "showLineNumbers")
        defer { UserDefaults.standard.removeObject(forKey: "showLineNumbers") }
        let doc = TextDocument()
        let longLine = String(repeating: "abcdefghij0123456789", count: 250) // 5000 chars, no spaces
        try doc.read(from: Data((longLine + "\nshort line\n").utf8), ofType: TextDocument.markdownTypeID)
        doc.makeWindowControllers()
        let window = try XCTUnwrap(doc.windowControllers.first?.window)
        window.setContentSize(NSSize(width: width, height: 500))
        window.layoutIfNeeded()
        let vc = try XCTUnwrap(doc.editor)
        vc.view.layoutSubtreeIfNeeded()
        let scroll = vc.scrollView
        let clip = scroll.contentView

        XCTAssertTrue(scroll.contentView is HorizontalLockClipView)
        XCTAssertTrue(scroll.documentView === vc.textView, "document view survives the clip view swap")
        XCTAssertFalse(scroll.hasHorizontalScroller)
        XCTAssertEqual(scroll.horizontalScrollElasticity, .none)
        let visible = clip.bounds.width - clip.contentInsets.left - clip.contentInsets.right
        XCTAssertEqual(vc.textView.frame.width, visible, accuracy: 0.5, "text view width equals the visible width")
        XCTAssertLessThanOrEqual(vc.textView.frame.width, clip.bounds.width)

        // the 5000-char line must be broken into several fragments, none wider than the container
        let lm = try XCTUnwrap(vc.textView.layoutManager), tc = try XCTUnwrap(vc.textView.textContainer)
        lm.ensureLayout(for: tc)
        var fragments = 0
        lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { _, used, _, _, _ in
            fragments += 1
            XCTAssertLessThanOrEqual(used.width, tc.size.width + 0.5)
        }
        XCTAssertGreaterThan(fragments, 5)

        // try to slide sideways
        clip.scroll(to: NSPoint(x: 200, y: 0))
        scroll.reflectScrolledClipView(clip)
        XCTAssertEqual(clip.bounds.origin.x, -clip.contentInsets.left, accuracy: 0.01)
        doc.close()
    }

    @MainActor func testWrapsWithRulerOff() throws { try check(rulerOn: false, width: 800) }
    @MainActor func testWrapsWithRulerOn() throws { try check(rulerOn: true, width: 800) }
    @MainActor func testWrapsWhenNarrow() throws { try check(rulerOn: true, width: 450) }

    @MainActor func testDefaultsHaveLineNumbersOff() {
        UserDefaults.standard.removeObject(forKey: "showLineNumbers")
        Prefs.register()
        XCTAssertFalse(Prefs.showLineNumbers)
    }
}
