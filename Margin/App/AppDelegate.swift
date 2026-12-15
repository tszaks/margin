import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSWindowDelegate {
    private(set) var settingsWindow: NSWindow?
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
        alert.informativeText = "Review lets you resolve each one (Keep Mine or Load Theirs). Quit Anyway discards the unsaved changes in these documents."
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
        if RegularFileCheck.isRegular(url) { return true }
        if !FileManager.default.fileExists(atPath: url.path) { return true } // let the normal "does not exist" error show
        NSApp.presentError(NSError(domain: "Margin", code: 3, userInfo: [
            NSLocalizedDescriptionKey: "Margin can only open regular files.",
            NSLocalizedFailureReasonErrorKey: "\(url.lastPathComponent) is a folder, pipe or device."]))
        return false
    }

    // MARK: - Actions

    @objc func showSettings(_ sender: Any?) {
        if settingsWindow == nil {
            let window = SettingsWindow.make { [weak self] in self?.installCommandLineTool(nil) }
            window.delegate = self
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === settingsWindow { settingsWindow = nil }
    }

    @objc func newTab(_ sender: Any?) {
        if let wc = NSApp.keyWindow?.windowController as? MarginWindowController {
            wc.newWindowForTab(sender)
        } else {
            NSDocumentController.shared.newDocument(sender)
        }
    }

    /// Links the bundled `margin` script into ~/.local/bin. Replaces only an existing symlink, never a real file.
    @objc func installCommandLineTool(_ sender: Any?) {
        let fm = FileManager.default
        let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
        let link = dir.appendingPathComponent("margin")
        let alert = NSAlert()
        do {
            guard let source = Bundle.main.url(forResource: "margin", withExtension: nil) else {
                throw NSError(domain: "Margin", code: 4, userInfo: [NSLocalizedDescriptionKey: "This copy of Margin does not contain the command line tool."])
            }
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if let type = (try? fm.attributesOfItem(atPath: link.path))?[.type] as? FileAttributeType {
                guard type == .typeSymbolicLink else {
                    throw NSError(domain: "Margin", code: 5, userInfo: [NSLocalizedDescriptionKey: "\(link.path) already exists and is not a link, so Margin left it alone."])
                }
                try fm.removeItem(at: link)
            }
            try fm.createSymbolicLink(at: link, withDestinationURL: source)
            alert.messageText = "Installed the margin command"
            alert.informativeText = "\(link.path) now points to this copy of Margin.\n\nIf Terminal cannot find `margin`, add ~/.local/bin to your PATH by putting this line in ~/.zshrc:\n\nexport PATH=\"$HOME/.local/bin:$PATH\""
        } catch {
            alert.alertStyle = .warning
            alert.messageText = "Could not install the margin command"
            alert.informativeText = error.localizedDescription
        }
        alert.runModal()
    }

    // No help book: Help points at the docs on GitHub.
    private static let repo = "https://github.com/tszaks/margin"
    @objc func openHelp(_ sender: Any?) { open(Self.repo + "#readme") }
    @objc func openAgentGuide(_ sender: Any?) { open(Self.repo + "/blob/main/docs/agents.md") }
    @objc func openIssues(_ sender: Any?) { open(Self.repo + "/issues") }
    private func open(_ string: String) { if let url = URL(string: string) { NSWorkspace.shared.open(url) } }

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
