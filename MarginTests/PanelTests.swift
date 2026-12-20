import AppKit
import XCTest
@testable import Margin

final class PanelTests: XCTestCase {
    @MainActor
    func testPanelActionsDoNotConstructPanelsInEditor() async throws {
        let document = TextDocument()
        let old = UserDefaults.standard.object(forKey: "showPreview")
        Prefs.showPreview = true
        defer { document.close(); UserDefaults.standard.set(old, forKey: "showPreview") }
        try document.read(from: Data("# Panel test".utf8), ofType: TextDocument.markdownTypeID)
        document.makeWindowControllers()
        document.showWindows()
        let window = try XCTUnwrap(document.windowForSheet)
        let original = FilePanel.makeProcess
        defer { FilePanel.makeProcess = original }
        // Model a picker stuck before its first response. Keep the real pipes and cancellation path.
        var child: Process?
        FilePanel.makeProcess = {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sleep")
            process.arguments = ["10"]
            child = process
            return process
        }
        for action in ["saveDocument:", "saveDocumentAs:", "openDocument:"] {
            window.makeKeyAndOrderFront(nil)
            child = nil
            let timer = Timer(timeInterval: 0.1, repeats: true) { _ in
                MainActor.assumeIsolated {
                    for panel in NSApp.windows.compactMap({ $0 as? NSSavePanel }) where panel.isVisible {
                        XCTFail("\(action) initialized \(type(of: panel)) on the editor main thread")
                        panel.cancel(nil)
                    }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            defer { timer.invalidate() }
            let target: AnyObject = action == "openDocument:" ? NSDocumentController.shared : document
            XCTAssertTrue(NSApp.sendAction(NSSelectorFromString(action), to: target, from: nil))
            try await Task.sleep(for: .milliseconds(100))
            let picker = try XCTUnwrap(child, action)
            XCTAssertTrue(picker.isRunning, action)
            let sheet = try XCTUnwrap(window.attachedSheet, action)
            window.endSheet(sheet, returnCode: .alertFirstButtonReturn)
            for _ in 0..<100 where picker.isRunning { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertFalse(picker.isRunning, action)
            XCTAssertNil(document.fileURL)
        }
    }

    @MainActor
    func testHelperEditShortcutsUseTheFieldEditor() throws {
        let menu = MainMenu.buildForFilePanel()
        let edit = try XCTUnwrap(menu.item(withTitle: "Edit")?.submenu)
        for (action, key) in [("undo:", "z"), ("redo:", "z"), ("cut:", "x"),
                              ("copy:", "c"), ("paste:", "v"), ("selectAll:", "a")] {
            let item = try XCTUnwrap(edit.items.first { $0.action == NSSelectorFromString(action) }, action)
            XCTAssertNil(item.target, "The first responder handles \(action)")
            XCTAssertEqual(item.keyEquivalent, key)
            XCTAssertEqual(item.keyEquivalentModifierMask, action == "redo:" ? [.command, .shift] : .command)
        }
    }

    @MainActor
    func testStalledOpenDoesNotBlockSaveInAnotherWindow() async throws {
        let original = FilePanel.makeProcess
        let first = NSWindow(), second = NSWindow()
        var children: [Process] = []
        defer {
            FilePanel.makeProcess = original
            for child in children where child.isRunning { child.terminate() }
            first.orderOut(nil)
            second.orderOut(nil)
        }
        FilePanel.makeProcess = {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sleep")
            process.arguments = ["10"]
            children.append(process)
            return process
        }
        var callbacks = [String]()
        let save = FilePanel.Request.save(name: "Draft", directory: nil, type: TextDocument.markdownTypeID)
        FilePanel.present(.open, on: first) { _ in callbacks.append("first") }
        FilePanel.present(save, on: first) { _ in callbacks.append("duplicate") }
        FilePanel.present(save, on: second) { _ in callbacks.append("second") }
        XCTAssertEqual(children.count, 2)
        XCTAssertEqual(callbacks, ["duplicate"])
        let firstSheet = try XCTUnwrap(first.attachedSheet)
        if let sheet = second.attachedSheet {
            second.endSheet(sheet)
            for _ in 0..<100 where !callbacks.contains("second") { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertTrue(children[0].isRunning)
            XCTAssertEqual(callbacks, ["duplicate", "second"])
        } else { XCTFail("Save should have its own sheet") }
        first.endSheet(firstSheet)
        for _ in 0..<100 where !callbacks.contains("first") { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(callbacks, ["duplicate", "second", "first"])
    }

    @MainActor
    func testWindowlessOpenAllowsOnePickerAndCanCancelAndRetry() async throws {
        let original = FilePanel.makeProcess
        var children: [Process] = []
        defer {
            FilePanel.makeProcess = original
            for child in children where child.isRunning { child.terminate() }
        }
        FilePanel.makeProcess = {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sleep")
            process.arguments = ["10"]
            children.append(process)
            return process
        }
        func cancelButton(in view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.title == "Cancel" { return button }
            for child in view.subviews {
                if let button = cancelButton(in: child) { return button }
            }
            return nil
        }
        let existing = Set(NSApp.windows)
        var callbacks = [Int]()
        for attempt in 1...2 {
            FilePanel.present(.open, on: nil) { XCTAssertNil($0); callbacks.append(attempt) }
            FilePanel.present(.open, on: nil) { XCTAssertNil($0); callbacks.append(-attempt) }
            XCTAssertEqual(children.count, attempt)
            XCTAssertEqual(callbacks.last, -attempt)
            let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.isVisible })
            XCTAssertNil(window.sheetParent)
            let button = try XCTUnwrap(cancelButton(in: try XCTUnwrap(window.contentView)))
            button.performClick(nil)
            let child = try XCTUnwrap(children.last)
            for _ in 0..<100 where child.isRunning { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertFalse(child.isRunning)
            XCTAssertFalse(window.isVisible)
            XCTAssertEqual(callbacks.last, attempt)
        }
        XCTAssertEqual(callbacks, [-1, 1, -2, 2])
    }

    @MainActor
    func testFirstSaveContinuesDocumentActivity() async throws {
        let document = TextDocument()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).md")
        defer {
            document.close()
            try? FileManager.default.removeItem(at: url)
        }
        let bytes = Data("# Panel test".utf8)
        try document.read(from: bytes, ofType: TextDocument.markdownTypeID)
        let original = FilePanel.makeProcess
        defer { FilePanel.makeProcess = original }
        let selection = FilePanel.Selection(urls: [url], type: TextDocument.markdownTypeID)
        let reply = String(decoding: try JSONEncoder().encode(selection), as: UTF8.self)
        FilePanel.makeProcess = {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", #"/bin/cat >/dev/null && printf '%s' "$1""#, "picker", reply]
            return process
        }
        document.save(nil)
        for _ in 0..<100 where document.fileURL == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(document.fileURL, url)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }
}
