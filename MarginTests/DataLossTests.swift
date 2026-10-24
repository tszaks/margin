import XCTest
@testable import Margin

/// Regression tests for the data-loss bugs found in review of c05dec0.
final class DataLossTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("margin-dataloss-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private var tracked = [TextDocument]()
    @MainActor private func track(_ doc: TextDocument) -> TextDocument { tracked.append(doc); return doc }

    override func tearDown() {
        // Close documents before deleting their files, or NSDocument's autosave fails and shows a modal alert.
        nonisolated(unsafe) let docs = tracked
        tracked = []
        MainActor.assumeIsolated {
            for d in docs { d.stopWatching(); d.close() }
        }
        // let queued NSDocument autosave checks run while the files still exist
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        try? FileManager.default.removeItem(at: dir)
    }

    @MainActor
    private func openDoc(_ text: String, name: String = "notes.md") throws -> (TextDocument, URL) {
        let url = dir.appendingPathComponent(name)
        let data = Data(text.utf8)
        try data.write(to: url)
        let doc = track(TextDocument())
        try doc.read(from: data, ofType: TextDocument.markdownTypeID)
        doc.fileURL = url
        return (doc, url)
    }

    private func bigText() -> String {
        (0..<4000).map { String(format: "line %05d - [ ] task with some padding text\n", $0) }.joined() // ~190 KB
    }

    // 1. A same-length outside edit after byte 80 must be seen (Data.hashValue only mixed the first 80 bytes).
    @MainActor
    func testSameLengthOutsideEditAfterByte80IsReloaded() throws {
        let text = bigText()
        XCTAssertGreaterThan(text.utf8.count, 130_000)
        for target in ["line 00003 - [ ]", "line 03990 - [ ]"] { // near the start (byte > 80) and near the end
            let (doc, url) = try openDoc(text)
            let edited = text.replacingOccurrences(of: target, with: target.replacingOccurrences(of: "[ ]", with: "[x]"))
            XCTAssertEqual(edited.utf8.count, text.utf8.count)
            try Data(edited.utf8).write(to: url)
            doc.checkDiskForChanges()
            XCTAssertEqual(doc.textStorage.string, edited, "same-length edit near \(target) was not picked up")
        }
    }

    // 3. A quick save must not overwrite an outside write that landed just before it.
    @MainActor
    func testSaveRefusesToOverwriteFreshOutsideWrite() throws {
        let (doc, url) = try openDoc("alpha\nbeta\n")
        doc.textStorage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "MINE ")
        XCTAssertTrue(doc.dirtyVsDisk)
        let outside = Data("alpha\nbeta\nAGENT LINE\n".utf8)
        try outside.write(to: url) // watcher has not fired yet
        XCTAssertThrowsError(try doc.write(to: url, ofType: TextDocument.markdownTypeID, for: .autosaveInPlaceOperation, originalContentsURL: nil))
        XCTAssertEqual(try Data(contentsOf: url), outside, "the agent's write must still be on disk")
        XCTAssertEqual(doc.conflict, .changed)
        XCTAssertTrue(doc.dirtyVsDisk)
    }

    @MainActor
    func testSaveWorksWhenNothingChangedOutside() throws {
        let (doc, url) = try openDoc("alpha\n")
        doc.textStorage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "MINE ")
        try doc.write(to: url, ofType: TextDocument.markdownTypeID, for: .autosaveInPlaceOperation, originalContentsURL: nil)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "MINE alpha\n")
        XCTAssertNil(doc.conflict)
    }

    // 2. During a conflict autosave must never report success (AppKit would then close and lose the typing).
    @MainActor
    func testAutosaveFailsDuringConflict() throws {
        let (doc, _) = try openDoc("alpha\n")
        doc.textStorage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "MINE ")
        doc.conflict = .changed
        let done = expectation(description: "autosave completion")
        nonisolated(unsafe) var result: Error?
        doc.autosave(withImplicitCancellability: false) { error in result = error; done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertNotNil(result, "autosave must report failure while the file and the text disagree")
        XCTAssertTrue(doc.hasUnresolvedConflict)
    }

    // 7. Revert (read) must clear a pending conflict and forget the old bytes.
    @MainActor
    func testReadClearsConflictAndResetsKnownBytes() throws {
        let (doc, url) = try openDoc("alpha\n")
        doc.textStorage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "MINE ")
        try Data("changed\n".utf8).write(to: url)
        doc.checkDiskForChanges()
        XCTAssertEqual(doc.conflict, .changed)
        try doc.read(from: Data("changed\n".utf8), ofType: TextDocument.markdownTypeID)
        XCTAssertNil(doc.conflict)
        XCTAssertFalse(doc.dirtyVsDisk)
        doc.textStorage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "X")
        try doc.write(to: url, ofType: TextDocument.markdownTypeID, for: .autosaveInPlaceOperation, originalContentsURL: nil)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "Xchanged\n")
    }

    // 8. vim/Emacs rename-away saves: keep following the original path, not notes.md~
    @MainActor
    func testRenameAwayAndRewriteKeepsOriginalPath() throws {
        let (doc, url) = try openDoc("old text\n")
        doc.restartWatcher()
        let backup = dir.appendingPathComponent("notes.md~")
        try FileManager.default.moveItem(at: url, to: backup)
        try Data("new text from vim\n".utf8).write(to: url)
        doc.fileURL = backup // what NSDocument does when the presenter reports the move
        doc.handleMove(to: backup, settleDelay: 0.05)
        let done = expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { done.fulfill() }
        wait(for: [done], timeout: 3)
        XCTAssertEqual(doc.fileURL?.lastPathComponent, "notes.md")
        XCTAssertEqual(doc.textStorage.string, "new text from vim\n")
        doc.stopWatching()
    }

    @MainActor
    func testRealRenameKeepsFollowingTheNewName() throws {
        let (doc, url) = try openDoc("text\n")
        doc.restartWatcher()
        let renamed = dir.appendingPathComponent("renamed.md")
        try FileManager.default.moveItem(at: url, to: renamed)
        doc.fileURL = renamed
        doc.handleMove(to: renamed, settleDelay: 0.05)
        let done = expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { done.fulfill() }
        wait(for: [done], timeout: 3)
        XCTAssertEqual(doc.fileURL?.lastPathComponent, "renamed.md")
        doc.stopWatching()
    }

    // 13. NSDocument may call read/write off the main thread: must not crash.
    @MainActor
    func testReadAndWriteWorkOffTheMainThread() throws {
        let url = dir.appendingPathComponent("off.md")
        try Data("one\n".utf8).write(to: url)
        let doc = track(TextDocument())
        doc.fileURL = url
        let done = expectation(description: "background read+write")
        nonisolated(unsafe) var failure: Error?
        DispatchQueue.global().async {
            do {
                try doc.read(from: Data("two\n".utf8), ofType: TextDocument.markdownTypeID)
                try doc.write(to: url, ofType: TextDocument.markdownTypeID, for: .saveToOperation, originalContentsURL: nil)
            } catch { failure = error }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertNil(failure)
        XCTAssertEqual(doc.textStorage.string, "two\n")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "two\n")
    }
}

final class PreviewSafetyTests: XCTestCase {
    func testOnlyWebAndMailLinksOpenExternally() {
        XCTAssertEqual(LinkRouter.route(URL(string: "https://example.com/a")!), .openExternal(URL(string: "https://example.com/a")!))
        XCTAssertEqual(LinkRouter.route(URL(string: "mailto:a@b.c")!), .openExternal(URL(string: "mailto:a@b.c")!))
        XCTAssertEqual(LinkRouter.route(URL(string: "javascript:alert(1)")!), .ignore)
        XCTAssertEqual(LinkRouter.route(URL(string: "ftp://x/y")!), .ignore)
        XCTAssertEqual(LinkRouter.route(URL(string: "x-apple.systempreferences:")!), .ignore)
    }

    func testLocalFilesAreRoutedBySafetyNotJustOpened() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("margin-links-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let md = dir.appendingPathComponent("other.md"), txt = dir.appendingPathComponent("a.txt")
        let command = dir.appendingPathComponent("setup.command"), app = dir.appendingPathComponent("tool.app")
        for f in [md, txt, command] { try Data("x".utf8).write(to: f) }
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        XCTAssertEqual(LinkRouter.route(md), .openInMargin(md.standardizedFileURL))
        XCTAssertEqual(LinkRouter.route(txt), .openInMargin(txt.standardizedFileURL))
        // a .command file is text, so it opens in the editor (never runs); an app bundle is only revealed
        if case .openInMargin = LinkRouter.route(command) {} else { XCTFail("setup.command must never be opened by NSWorkspace") }
        XCTAssertEqual(LinkRouter.route(app), .reveal(app))
        let pdf = dir.appendingPathComponent("doc.pdf"); try Data("x".utf8).write(to: pdf)
        XCTAssertEqual(LinkRouter.route(pdf), .reveal(pdf))
        XCTAssertEqual(LinkRouter.route(dir.appendingPathComponent("missing.bin")), .ignore)
    }

    func testRelativeImagesBecomeScopedLocalURLs() {
        let base = URL(fileURLWithPath: "/Users/t/docs/notes")
        let html = MarkdownRenderer.html(from: "![a](pics/cat%20one.png) ![b](../shared/x.png) ![c](https://e.com/i.png) ![d](http://e.com/i.png) ![e](javascript:alert(1))", baseDirectory: base)
        XCTAssertTrue(html.contains("src=\"margin-file://local/Users/t/docs/notes/pics/cat%20one.png\""), html)
        XCTAssertTrue(html.contains("src=\"margin-file://local/Users/t/docs/shared/x.png\""), html)
        XCTAssertTrue(html.contains("src=\"https://e.com/i.png\""), html)
        XCTAssertFalse(html.contains("http://e.com"), html)
        XCTAssertFalse(html.contains("javascript:"), html)
    }

    func testTemplateCSPBlocksScriptsAndRemoteFrames() {
        let t = MarkdownRenderer.template
        XCTAssertTrue(t.contains("default-src 'none'"))
        XCTAssertTrue(t.contains("script-src 'none'"))
        XCTAssertTrue(t.contains("frame-src 'none'"))
    }
}
