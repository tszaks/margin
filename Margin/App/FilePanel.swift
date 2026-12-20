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

    private nonisolated struct Launch: Codable {
        let request: Request
        let wasFrontmost: Bool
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

    // nil is the shared slot for Open when there is no document window.
    private static var active: [ObjectIdentifier?: Picker] = [:]

    static func present(_ request: Request, on window: NSWindow?, completion: @escaping (Selection?) -> Void) {
        let key = window.map(ObjectIdentifier.init)
        guard active[key] == nil, window?.attachedSheet == nil else { completion(nil); return }
        let wasFrontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
        let launch = Launch(request: request, wasFrontmost: wasFrontmost)
        let picker = Picker(key: key, completion: completion)
        active[key] = picker
        do {
            try picker.start(launch, on: window)
        } catch {
            active[key] = nil
            completion(nil)
            report(error, on: window)
        }
    }

    private final class Picker: NSObject {
        let key: ObjectIdentifier?
        let process = makeProcess()
        let alert = NSAlert()
        let completion: (Selection?) -> Void

        init(key: ObjectIdentifier?, completion: @escaping (Selection?) -> Void) {
            self.key = key
            self.completion = completion
        }

        func start(_ launch: Launch, on window: NSWindow?) throws {
            let input = Pipe(), output = Pipe()
            // Cancel can close the reader before the background write starts. Treat
            // a broken pipe as an I/O error instead of terminating the editor.
            guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            process.standardInput = input
            process.standardOutput = output
            let data = try JSONEncoder().encode(launch)
            try process.run()
            alert.messageText = "Waiting for the file panel…"
            let button = alert.addButton(withTitle: "Cancel")
            if let window {
                alert.beginSheetModal(for: window) { [weak self] _ in self?.cancel() }
            } else {
                alert.layout()
                button.target = self
                button.action = #selector(cancel)
                button.keyEquivalent = "\u{1b}"
                alert.window.center()
                alert.window.makeKeyAndOrderFront(nil)
            }
            Task {
                guard active[key] === self else { return }
                let result = await exchange(data, input: input.fileHandleForWriting, output: output.fileHandleForReading)
                // Cancellation may already have delivered the callback and started another picker.
                guard active[key] === self else { return }
                switch result {
                case .success(let selection): finish(selection.urls.isEmpty ? nil : selection)
                case .failure(let error):
                    finish(nil)
                    report(error, on: window)
                }
            }
        }

        @objc func cancel() {
            guard active[key] === self else { return }
            if process.isRunning { process.terminate() }
            finish(nil)
        }

        private func finish(_ selection: Selection?) {
            active[key] = nil
            if let parent = alert.window.sheetParent { parent.endSheet(alert.window) }
            else { alert.window.orderOut(nil) }
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == process.processIdentifier {
                NSApp.activate()
            }
            completion(selection)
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
        let parentPID = getppid()
        let parent = DispatchSource.makeProcessSource(identifier: parentPID, eventMask: .exit, queue: .global())
        parent.setEventHandler { exit(0) }
        parent.resume()
        defer { parent.cancel() }
        let data = try FileHandle.standardInput.readToEnd() ?? Data()
        let launch = try JSONDecoder().decode(Launch.self, from: data)
        func activateIfStillFrontmost() {
            guard launch.wasFrontmost, NSWorkspace.shared.frontmostApplication?.processIdentifier == parentPID else { return }
            NSApp.activate(ignoringOtherApps: true)
        }
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = MainMenu.buildForFilePanel()
        NSApp.finishLaunching()
        var selection = Selection(urls: [])
        switch launch.request {
        case .open:
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = true
            activateIfStillFrontmost()
            if panel.runModal() == .OK { selection.urls = panel.urls }
        case let .save(name, directory, type):
            let panel = NSSavePanel()
            let formats = Formats(panel: panel, type: type)
            panel.directoryURL = directory
            panel.nameFieldStringValue = name
            activateIfStillFrontmost()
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
