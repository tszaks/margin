import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    func applicationWillFinishLaunching(_ notification: Notification) {
        Prefs.register()
        NSApp.mainMenu = MainMenu.build(target: self)
        if isTesting { StateWriter.shared.disabled = true }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        StateWriter.shared.observeApp()
        StateWriter.shared.schedule()
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        if isTesting { return false }
        // Launched by a file or margin:// request: do not add an empty Untitled window.
        if let event = NSAppleEventManager.shared().currentAppleEvent {
            let odoc = fourCC("odoc"), gurl = fourCC("GURL")
            if event.eventID == odoc || event.eventID == gurl { return false }
        }
        return true
    }

    /// Quitting must not drop typing that conflicts with a file changed on disk.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let conflicted = NSApp.orderedDocuments.compactMap { $0 as? TextDocument }.filter { $0.hasUnresolvedConflict }
        guard !conflicted.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = conflicted.count == 1
            ? "\(conflicted[0].displayName) changed on disk while you had unsaved changes."
            : "\(conflicted.count) documents changed on disk while you had unsaved changes."
        alert.informativeText = "Resolve each one (Keep Mine or Load Theirs) before quitting, so no typing is lost."
        alert.addButton(withTitle: "Review")
        alert.addButton(withTitle: "Quit Anyway")
        if alert.runModal() == .alertFirstButtonReturn {
            conflicted.first?.windowControllers.first?.window?.makeKeyAndOrderFront(nil)
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        StateWriter.shared.writeStopped()
    }

    private func fourCC(_ s: String) -> AEEventID {
        s.utf8.reduce(0) { ($0 << 8) | AEEventID($1) }
    }

    // MARK: - Opening files and margin:// URLs

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme?.lowercased() == "margin" {
                guard let request = MarginURL.parse(url) else {
                    NSLog("Margin: ignoring URL it could not read: \(url)")
                    continue
                }
                open(request)
            } else if url.isFileURL {
                guard checkRegularFile(url) else { continue }
                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                    if let error { NSApp.presentError(error) }
                }
            }
        }
        NSApp.activate()
    }

    private func open(_ request: MarginOpenRequest) {
        let url = URL(fileURLWithPath: request.path)
        guard checkRegularFile(url) else { return }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, _, error in
            if let error { NSApp.presentError(error); return }
            guard let doc = document as? TextDocument else { return }
            if let line = request.line { doc.goTo(line: line, column: request.column) }
            doc.windowControllers.first?.window?.makeKeyAndOrderFront(nil)
        }
    }

    /// Margin only opens regular files (not folders, pipes or devices; reading a FIFO would hang the app).
    private func checkRegularFile(_ url: URL) -> Bool {
        if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { return true }
        if !FileManager.default.fileExists(atPath: url.path) { return true } // let the normal "does not exist" error show
        NSApp.presentError(NSError(domain: "Margin", code: 3, userInfo: [
            NSLocalizedDescriptionKey: "Margin can only open regular files.",
            NSLocalizedFailureReasonErrorKey: "\(url.lastPathComponent) is a folder, pipe or device."]))
        return false
    }

    // MARK: - Actions

    @objc func newTab(_ sender: Any?) {
        if let wc = NSApp.keyWindow?.windowController as? MarginWindowController {
            wc.newWindowForTab(sender)
        } else {
            NSDocumentController.shared.newDocument(sender)
        }
    }

    @objc func toggleLineNumbers(_ sender: Any?) { Prefs.showLineNumbers.toggle() }
    @objc func toggleMonospaced(_ sender: Any?) { Prefs.monospaced.toggle() }
    @objc func biggerFont(_ sender: Any?) { Prefs.fontSize += 1 }
    @objc func smallerFont(_ sender: Any?) { Prefs.fontSize -= 1 }
    @objc func actualSizeFont(_ sender: Any?) { Prefs.fontSize = 13 }
    @objc func togglePreview(_ sender: Any?) { Prefs.showPreview.toggle() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleLineNumbers(_:)): item.state = Prefs.showLineNumbers ? .on : .off
        case #selector(toggleMonospaced(_:)): item.state = Prefs.monospaced ? .on : .off
        case #selector(togglePreview(_:)):
            item.state = Prefs.showPreview ? .on : .off
            return (NSDocumentController.shared.currentDocument as? TextDocument)?.kind == .markdown
        default: break
        }
        return true
    }
}
