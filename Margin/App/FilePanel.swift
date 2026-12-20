import AppKit
import UniformTypeIdentifiers

/// NSSavePanel.init waits synchronously for the system service to populate its sidebar.
/// Even beginSheetModal is too late to prevent a stalled File Provider blocking the editor.
/// Run just the picker in another instance of this executable, before starting any editor services.
enum FilePanel {
    static let argument = "--margin-file-panel"

    nonisolated enum Request: Codable {
        case open
        case save(name: String, directory: URL?, type: String)
    }

    nonisolated struct Selection: Codable {
        var urls: [URL]
        var type: String?
    }

    static var makeProcess = {
        let process = Process()
        process.executableURL = Bundle.main.executableURL
        process.arguments = [argument]
        // A hosted test's injection libraries must never start another test runner in the picker.
        process.environment = ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("XCTest") && $0.key != "DYLD_INSERT_LIBRARIES"
        }
        return process
    }

    static func present(_ request: Request, on window: NSWindow?, completion: @escaping (Selection?) -> Void) {
        guard window?.attachedSheet == nil else { completion(nil); return }
        let process = makeProcess()
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        do {
            let data = try JSONEncoder().encode(request)
            try process.run()
            let alert = NSAlert()
            alert.messageText = "Waiting for the file panel…"
            alert.addButton(withTitle: "Cancel")
            var finished = false
            if let window {
                alert.beginSheetModal(for: window) { _ in
                    guard !finished else { return }
                    finished = true
                    if process.isRunning { process.terminate() }
                    NSApp.activate()
                    completion(nil)
                }
            }
            Task {
                let result = await exchange(data, input: input.fileHandleForWriting, output: output.fileHandleForReading)
                guard !finished else { return }
                finished = true
                if alert.window.sheetParent != nil { window?.endSheet(alert.window) }
                NSApp.activate()
                switch result {
                case .success(let selection): completion(selection.urls.isEmpty ? nil : selection)
                case .failure(let error):
                    completion(nil)
                    report(error, on: window)
                }
            }
        } catch {
            completion(nil)
            report(error, on: window)
        }
    }

    // The wait for EOF can last as long as the picker. Keep blocking pipe I/O off
    // both the main thread and Swift's cooperative executor.
    private static func exchange(_ data: Data, input: FileHandle, output: FileHandle) async -> Result<Selection, Error> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: Result {
                    try input.write(contentsOf: data)
                    try input.close()
                    let reply = try output.readToEnd() ?? Data()
                    return try JSONDecoder().decode(Selection.self, from: reply)
                })
            }
        }
    }

    private static func report(_ error: Error, on window: NSWindow?) {
        let alert = NSAlert(error: error)
        alert.messageText = "Could not open the file panel."
        if let window { alert.beginSheetModal(for: window) }
        else { NSApp.presentError(error) }
    }

    static func runHelper() throws {
        let parent = DispatchSource.makeProcessSource(identifier: getppid(), eventMask: .exit, queue: .global())
        parent.setEventHandler { exit(0) }
        parent.resume()
        defer { parent.cancel() }
        let data = try FileHandle.standardInput.readToEnd() ?? Data()
        let request = try JSONDecoder().decode(Request.self, from: data)
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        var selection = Selection(urls: [])
        switch request {
        case .open:
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = true
            NSApp.activate(ignoringOtherApps: true)
            if panel.runModal() == .OK { selection.urls = panel.urls }
        case let .save(name, directory, type):
            let panel = NSSavePanel()
            let formats = Formats(panel: panel, type: type)
            panel.directoryURL = directory
            panel.nameFieldStringValue = name
            NSApp.activate(ignoringOtherApps: true)
            if panel.runModal() == .OK, let url = panel.url {
                selection = Selection(urls: [url], type: formats.type)
            }
        }
        try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(selection))
    }

    private final class Formats: NSObject {
        let panel: NSSavePanel
        let popup = NSPopUpButton()
        let types = TextDocument.writableTypes
        var type: String { types[popup.indexOfSelectedItem] }

        init(panel: NSSavePanel, type: String) {
            self.panel = panel
            super.init()
            popup.addItems(withTitles: types.map { NSDocumentController.shared.displayName(forType: $0) ?? $0 })
            popup.selectItem(at: types.firstIndex(of: type) ?? 0)
            popup.target = self
            popup.action = #selector(update)
            popup.sizeToFit()
            panel.accessoryView = popup
            update()
        }

        @objc func update() {
            panel.allowedContentTypes = type == "public.data" ? [] : [UTType(type) ?? .plainText]
        }
    }
}
