import AppKit

/// Writes ~/Library/Application Support/Margin/state.json so that LLM agents can see what is open.
final class StateWriter {
    static let shared = StateWriter()

    static var stateURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Margin/state.json")
    }

    /// Tests turn this off so the unit-test host never overwrites the real state file.
    var disabled = false
    private var pending: DispatchWorkItem?

    func schedule() {
        guard !disabled else { return }
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.writeNow() }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }

    func snapshot() -> MarginState {
        let docs = NSApp.orderedDocuments.compactMap { $0 as? TextDocument }
        let current = NSDocumentController.shared.currentDocument as? TextDocument
        let front = current ?? docs.first
        var ordered = docs
        if let front, !ordered.contains(where: { $0 === front }) { ordered.insert(front, at: 0) }
        let entries = ordered.map { $0.stateEntry(isFront: $0 === front) }
        return MarginState(running: true, pid: ProcessInfo.processInfo.processIdentifier,
                           updated: MarginState.timestamp(), front: front?.stateFront(), open: entries)
    }

    func writeNow() {
        guard !disabled else { return }
        pending?.cancel()
        write(snapshot())
    }

    func writeStopped() {
        guard !disabled else { return }
        pending?.cancel()
        write(.stopped(pid: ProcessInfo.processInfo.processIdentifier, updated: MarginState.timestamp()))
    }

    private func write(_ state: MarginState) {
        do {
            let url = Self.stateURL
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try state.jsonData().write(to: url, options: .atomic)
        } catch {
            NSLog("Margin: could not write state.json: \(error)")
        }
    }

    func observeApp() {
        let nc = NotificationCenter.default
        for name in [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeMainNotification,
                     NSWindow.willCloseNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { StateWriter.shared.schedule() }
            }
        }
    }
}
