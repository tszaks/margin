import XCTest
@testable import Margin

/// Regression tests for the second review round.
final class ReviewTwoTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("margin-r2-\(UUID().uuidString)")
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

    // 1. symlinks to regular files must be openable; pipes and folders not
    func testSymlinkToRegularFileIsAccepted() throws {
        let real = dir.appendingPathComponent("real.md"); try Data("x".utf8).write(to: real)
        let link = dir.appendingPathComponent("link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        XCTAssertTrue(RegularFileCheck.isRegular(link))
        XCTAssertTrue(RegularFileCheck.isRegular(real))
        XCTAssertFalse(RegularFileCheck.isRegular(dir))
        let fifo = dir.appendingPathComponent("p.fifo")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        XCTAssertFalse(RegularFileCheck.isRegular(fifo))
        let fifoLink = dir.appendingPathComponent("plink.md")
        try FileManager.default.createSymbolicLink(at: fifoLink, withDestinationURL: fifo)
        XCTAssertFalse(RegularFileCheck.isRegular(fifoLink))
    }

    // 2. the in-memory buffer only ever contains \n
    func testEncodeCollapsesStrayCRBeforeExpanding() {
        let e = TextFileCodec.encode("x\r\ny\nz\rw", encoding: .utf8, hasBOM: false, lineEnding: .crlf)
        XCTAssertEqual(String(data: e.data, encoding: .utf8), "x\r\ny\r\nz\r\nw")
    }

    func testLoadNormalizesEveryBreakToLF() throws {
        let d = try TextFileCodec.decode(Data("a\nb\rc\r\nd\n".utf8))
        XCTAssertEqual(d.text, "a\nb\nc\nd\n")
        let d2 = try TextFileCodec.decode(Data("a\r\nb\rc\r\n".utf8))
        XCTAssertEqual(d2.lineEnding, .crlf)
        XCTAssertEqual(d2.text, "a\nb\nc\n")
    }

    @MainActor
    func testPastedCRLFIsNormalizedInTheTextView() throws {
        let doc = track(TextDocument())
        try doc.read(from: Data("start\r\n".utf8), ofType: TextDocument.markdownTypeID)
        doc.makeWindowControllers()
        let vc = try XCTUnwrap(doc.editor)
        _ = vc.view
        vc.textView.setSelectedRange(NSRange(location: 0, length: 0))
        vc.textView.insertText("one\r\ntwo\rthree", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertFalse(doc.textStorage.string.contains("\r"), doc.textStorage.string.debugDescription)
        XCTAssertEqual(doc.lineTable, LineTable(doc.nsText), "line numbers must not drift")
        let saved = try doc.data(ofType: TextDocument.markdownTypeID)
        XCTAssertEqual(String(data: saved, encoding: .utf8), "one\r\ntwo\r\nthree" + "start\r\n")
        doc.close()
    }

    // 3. a refused save must not announce or apply "Saved as UTF-8"
    @MainActor
    func testRefusedSaveDoesNotSwitchEncoding() throws {
        let url = dir.appendingPathComponent("latin.md")
        let bytes = Data([0x63, 0x61, 0x66, 0xE9, 0x0A])
        try bytes.write(to: url)
        let doc = track(TextDocument())
        try doc.read(from: bytes, ofType: TextDocument.markdownTypeID)
        doc.fileURL = url
        XCTAssertEqual(doc.encoding, .windows1252)
        doc.textStorage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "😀")
        try Data("outside\n".utf8).write(to: url)
        XCTAssertThrowsError(try doc.write(to: url, ofType: TextDocument.markdownTypeID, for: .autosaveInPlaceOperation, originalContentsURL: nil))
        XCTAssertEqual(doc.encoding, .windows1252, "encoding must not change when the save was refused")
    }

    // 4. quick saves wait while a move is settling; real renames update the tracked path
    @MainActor
    func testQuickSaveWaitsWhileMoveSettles() throws {
        let url = dir.appendingPathComponent("notes.md")
        try Data("old\n".utf8).write(to: url)
        let doc = track(TextDocument())
        try doc.read(from: Data("old\n".utf8), ofType: TextDocument.markdownTypeID)
        doc.fileURL = url
        doc.restartWatcher()
        let backup = dir.appendingPathComponent("notes.md~")
        try FileManager.default.moveItem(at: url, to: backup)
        doc.fileURL = backup
        doc.textStorage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "TYPED ")
        doc.handleMove(to: backup, settleDelay: 0.4)
        doc.quickSaveNow() // would write into the backup file
        let spin = expectation(description: "spin"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { spin.fulfill() }
        wait(for: [spin], timeout: 2)
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), "old\n", "no save may land in the renamed-away file")
        doc.stopWatching()
    }

    @MainActor
    func testMoveToFollowsNewPathWithTrackerAndWatcher() throws {
        let url = dir.appendingPathComponent("a.md")
        try Data("one\n".utf8).write(to: url)
        let doc = track(TextDocument())
        try doc.read(from: Data("one\n".utf8), ofType: TextDocument.markdownTypeID)
        doc.fileURL = url
        doc.restartWatcher()
        let moved = dir.appendingPathComponent("sub/b.md")
        try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: moved)
        doc.fileURL = moved
        doc.handleMove(to: moved, settleDelay: 0.05)
        let spin = expectation(description: "spin"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { spin.fulfill() }
        wait(for: [spin], timeout: 2)
        XCTAssertEqual(doc.trackedURL?.lastPathComponent, "b.md")
        // the new path is really watched: an outside edit is picked up through the watcher/poll, not only by a manual check
        try Data("two\n".utf8).write(to: moved)
        let seen = expectation(description: "reloaded")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { seen.fulfill() }
        wait(for: [seen], timeout: 4)
        XCTAssertEqual(doc.textStorage.string, "two\n")
        doc.stopWatching()
    }

    // 5. images: any readable image file, image types only
    func testImagesAnywhereButOnlyImages() throws {
        let doc = dir.appendingPathComponent("docs"); let assets = dir.appendingPathComponent("assets")
        try FileManager.default.createDirectory(at: doc, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let logo = assets.appendingPathComponent("logo.png"); try Data("png".utf8).write(to: logo)
        let secret = assets.appendingPathComponent("notes.txt"); try Data("secret".utf8).write(to: secret)
        let sneaky = assets.appendingPathComponent("sneaky.png")
        try FileManager.default.createSymbolicLink(at: sneaky, withDestinationURL: secret)
        func url(_ p: URL) -> URL { URL(string: "margin-file://local" + p.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)! }
        XCTAssertNotNil(ImageAccess.resolve(url(logo), root: doc), "../assets/logo.png must render")
        XCTAssertNotNil(ImageAccess.resolve(url(logo), root: nil), "absolute image paths must render")
        XCTAssertNil(ImageAccess.resolve(url(secret), root: doc), "text files are never served")
        XCTAssertNil(ImageAccess.resolve(url(sneaky), root: doc), "a .png symlink to a text file is not an image")
    }
}
