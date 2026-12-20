import AppKit
import UniformTypeIdentifiers

enum DiskConflict: Equatable {
    case changed
    case deleted
}

final class TextDocument: NSDocument, NSTextStorageDelegate {
    static let markdownTypeID = "net.daringfireball.markdown"

    let textStorage = NSTextStorage()
    private(set) var lineTable = LineTable()
    lazy var styler = MarkdownStyler(storage: textStorage)

    private(set) var encoding: TextEncodingKind = .utf8
    private(set) var hasBOM = false
    private(set) var lineEnding: LineEnding = .lf

    /// Bytes we last wrote to, or read from, the file. Compared in full (a hash is not enough to prove "no change").
    private var lastKnownData: Data?
    /// The text has changes that are not on disk yet.
    private(set) var dirtyVsDisk = false
    private var isApplyingExternalText = false
    private var quickSaveWork: DispatchWorkItem?
    private var diskCheckWork: DispatchWorkItem?
    private var watcher: FileWatcher?
    private var watchedPath: String?
    private var pollTimer: Timer?
    private var lastSignature: FileSignature?
    private var isClosed = false

    /// Unsaved typing that disagrees with what is on disk. Such a document must not close or save silently.
    var hasUnresolvedConflict: Bool { conflict != nil && dirtyVsDisk }

    var conflict: DiskConflict? {
        didSet {
            guard conflict != oldValue else { return }
            editor?.refreshBar()
            StateWriter.shared.schedule()
        }
    }

    // MARK: - Setup

    override init() {
        super.init()
        textStorage.delegate = self
        fileType = Self.markdownTypeID
        hasUndoManager = true
        styler.enabled = true
    }

    nonisolated override class var autosavesInPlace: Bool { true }
    override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool { false }

    var editor: EditorViewController? {
        windowControllers.first?.contentViewController as? EditorViewController
    }

    var nsText: NSString { textStorage.mutableString }

    var kind: DocumentKind {
        var conforms = false
        if let markdown = UTType(Self.markdownTypeID), let type = fileType.flatMap({ UTType($0) }) {
            conforms = type.conforms(to: markdown)
        }
        return DocumentKind.detect(typeIdentifierConformsToMarkdown: conforms, pathExtension: fileURL?.pathExtension)
    }

    var displayPath: String? { fileURL?.path }

    override func makeWindowControllers() {
        let vc = EditorViewController(document: self)
        let window = NSWindow(contentViewController: vc)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 860, height: 680))
        window.minSize = NSSize(width: 420, height: 300)
        window.tabbingMode = .automatic
        window.tabbingIdentifier = "MarginDocument"
        let wc = MarginWindowController(window: window)
        wc.shouldCascadeWindows = true
        addWindowController(wc)
        refreshStyling()
        restartWatcher()
        StateWriter.shared.schedule()
    }

    private var styledAsMarkdown: Bool?
    private var styledFont: NSFont?

    /// Restyles the whole text. Skipped when neither the type nor the font changed since the last restyle,
    /// unless `force` (the text itself was replaced).
    func refreshStyling(force: Bool = false) {
        let markdown = kind == .markdown
        let font = Prefs.baseFont
        if !force, styledAsMarkdown == markdown, styledFont == font { return }
        styledAsMarkdown = markdown
        styledFont = font
        styler.enabled = markdown
        styler.baseFont = font
        styler.restyleAll()
        editor?.applyTypingAttributes()
        editor?.documentKindChanged()
    }

    // MARK: - Reading and writing

    nonisolated override func read(from data: Data, ofType typeName: String) throws {
        try runOnMain { try readOnMain(data) }
    }

    private func readOnMain(_ data: Data) throws {
        let decoded: DecodedText
        do { decoded = try TextFileCodec.decode(data) } catch {
            throw NSError(domain: "Margin", code: 1, userInfo: [
                NSLocalizedDescriptionKey: error.localizedDescription,
                NSLocalizedFailureReasonErrorKey: (error as? LocalizedError)?.failureReason ?? "",
            ])
        }
        encoding = decoded.encoding
        hasBOM = decoded.hasBOM
        lineEnding = decoded.lineEnding
        lastKnownData = data
        conflict = nil
        dirtyVsDisk = false

        isApplyingExternalText = true
        textStorage.beginEditing()
        textStorage.replaceCharacters(in: NSRange(location: 0, length: textStorage.length),
                                      with: NSAttributedString(string: decoded.text))
        textStorage.endEditing()
        isApplyingExternalText = false
        lineTable = LineTable(nsText)
        refreshStyling(force: true)
        undoManager?.removeAllActions()
        editor?.documentTextChanged()
    }

    private func encodeForSave() -> EncodedText {
        let result = TextFileCodec.encode(textStorage.string, encoding: encoding, hasBOM: hasBOM, lineEnding: lineEnding)
        if result.fellBackToUTF8 {
            let old = encoding.displayName
            encoding = .utf8
            hasBOM = result.hasBOM
            editor?.showMessage("Saved as UTF-8: the text no longer fits \(old)")
            editor?.refreshStatus()
        }
        return result
    }

    override func data(ofType typeName: String) throws -> Data {
        encodeForSave().data
    }

    nonisolated override func write(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                                    originalContentsURL absoluteOriginalContentsURL: URL?) throws {
        try runOnMain { try writeOnMain(to: url, saveOperation: saveOperation, originalURL: absoluteOriginalContentsURL) }
    }

    /// Set while Keep Mine / Save Again deliberately overwrite the file.
    private var forceOverwrite = false

    private func writeOnMain(to url: URL, saveOperation: NSDocument.SaveOperationType, originalURL: URL?) throws {
        if saveOperation == .saveToOperation {
            try encodeForSave().data.write(to: url)
            return
        }
        // Never overwrite an outside write we have not looked at yet (the disk check runs ~0.12 s after the event).
        let target = originalURL ?? url
        if !forceOverwrite, saveOperation == .saveOperation || saveOperation == .autosaveInPlaceOperation,
           let current = fileURL, target.standardizedFileURL.path == current.standardizedFileURL.path,
           let onDisk = try? Data(contentsOf: target), onDisk != lastKnownData {
            conflict = .changed
            throw CocoaError(.userCancelled)
        }
        let encoded = encodeForSave() // after the check, so a refused save never announces "Saved as UTF-8"
        let previous = lastKnownData
        lastKnownData = encoded.data
        do {
            try encoded.data.write(to: url)
        } catch {
            lastKnownData = previous
            throw error
        }
        dirtyVsDisk = false
    }

    private var suggestedName: String? {
        fileURL == nil ? SuggestedFileName.from(textStorage.string) : nil
    }

    override func runModalSavePanel(for operation: NSDocument.SaveOperationType, delegate: Any?,
                                    didSave selector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        let name = fileURL?.lastPathComponent ?? suggestedName ?? displayName ?? "Untitled"
        let request = FilePanel.Request.save(name: name, directory: fileURL?.deletingLastPathComponent(),
                                             type: fileType ?? Self.markdownTypeID)
        FilePanel.present(request, on: windowForSheet) { [self] selection in
            if !isClosed, let url = selection?.urls.first, let type = selection?.type {
                // Cmd-S already owns an NSDocument activity. Starting another synchronous
                // activity here would wait for the very delegate callback we owe AppKit.
                continueActivity {
                    save(to: url, ofType: type, for: operation, delegate: delegate,
                         didSave: selector, contextInfo: contextInfo)
                }
            } else if let target = delegate as? NSObject, let selector {
                typealias Callback = @convention(c) (AnyObject, Selector, AnyObject, Bool, UnsafeMutableRawPointer?) -> Void
                let callback = unsafeBitCast(target.method(for: selector), to: Callback.self)
                callback(target, selector, self, false, contextInfo)
            }
        }
    }

    override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        guard super.prepareSavePanel(savePanel) else { return false }
        if let name = suggestedName {
            savePanel.nameFieldStringValue = name
        }
        return true
    }

    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping @MainActor @Sendable (Error?) -> Void) {
        super.save(to: url, ofType: typeName, for: saveOperation) { [weak self] error in
            if let self {
                if error == nil && saveOperation != .saveToOperation {
                    self.afterSuccessfulSave()
                }
            }
            completionHandler(error)
        }
    }

    private func afterSuccessfulSave() {
        if !dirtyVsDisk { updateChangeCount(.changeCleared) }
        // Only a change of type (Save As .md <-> .txt) needs a restyle; restyling a big file on every save would stall typing.
        refreshStyling()
        restartWatcher()
        if let url = fileURL { lastSignature = FileSignature(url: url) }
        editor?.refreshStatus()
        StateWriter.shared.schedule()
    }

    override func autosave(withImplicitCancellability flag: Bool,
                           completionHandler: @escaping @MainActor @Sendable (Error?) -> Void) {
        if hasUnresolvedConflict {
            // An explicit autosave means quit or close asked for it: say why nothing happened by showing the choice.
            if !flag { showConflictSheet() }
            completionHandler(CocoaError(.userCancelled))
            return
        }
        super.autosave(withImplicitCancellability: flag, completionHandler: completionHandler)
    }

    /// NSDocument pops a modal "file cannot be found / Duplicate" alert on the first edit after the file vanished
    /// (rename-away saves, deleted files). Margin shows its own bar for that, and refuses to autosave into the gap.
    override func checkAutosavingSafety() throws {}

    override func updateChangeCount(_ change: NSDocument.ChangeType) {
        super.updateChangeCount(change)
        StateWriter.shared.schedule()
    }

    override func updateChangeCount(withToken changeCountToken: Any, for saveOperation: NSDocument.SaveOperationType) {
        super.updateChangeCount(withToken: changeCountToken, for: saveOperation)
        StateWriter.shared.schedule()
    }

    // MARK: - Text storage delegate

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        lineTable.edit(oldRange: NSRange(location: editedRange.location, length: editedRange.length - delta),
                       newLength: editedRange.length, in: nsText)
        styler.handleEdit(editedRange: editedRange, changeInLength: delta)
        if !isApplyingExternalText {
            dirtyVsDisk = true
            scheduleQuickSave()
        }
        editor?.documentTextChanged()
    }

    // MARK: - Quick save

    func scheduleQuickSave(after delay: TimeInterval = 1.0) {
        guard fileURL != nil else { return }
        quickSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.quickSaveNow() }
        quickSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func quickSaveNow() {
        if isSettlingMove { scheduleQuickSave(after: 0.3); return }
        guard dirtyVsDisk, conflict == nil, !isClosed, let url = fileURL, let type = fileType else { return }
        if editor?.textView.hasMarkedText() == true { scheduleQuickSave(after: 0.3); return } // dead key / IME in progress
        save(to: url, ofType: type, for: .autosaveInPlaceOperation) { [weak self] error in
            guard let self, let error else { return }
            self.dirtyVsDisk = true
            if (error as? CocoaError)?.code != .userCancelled {
                self.editor?.showMessage("Could not save: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Watching the file

    private(set) var trackedURL: URL?
    /// True for about a second after the file moved: we are deciding whether it was renamed or rewritten in place.
    private var isSettlingMove = false

    func restartWatcher() {
        guard let url = fileURL, !isClosed else { stopWatching(); return }
        if watchedPath == url.path, watcher != nil { return }
        stopWatching()
        watchedPath = url.path
        trackedURL = url
        watcher = FileWatcher(path: url.path) { [weak self] in
            self?.scheduleDiskCheck()
        }
        lastSignature = FileSignature(url: url)
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollTick() }
        }
    }

    func stopWatching() {
        watcher?.stop()
        watcher = nil
        watchedPath = nil
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func pollTick() {
        guard let url = fileURL else { return }
        let sig = FileSignature(url: url)
        if sig != lastSignature { scheduleDiskCheck() }
    }

    nonisolated override func presentedItemDidChange() {
        Task { @MainActor [weak self] in self?.scheduleDiskCheck() }
    }

    nonisolated override func presentedItemDidMove(to newURL: URL) {
        super.presentedItemDidMove(to: newURL)
        Task { @MainActor [weak self] in self?.handleMove(to: newURL) }
    }

    /// vim/Emacs-style saves rename the file away (`notes.md~`) and write a new file at the old path.
    /// If a regular file shows up again at the original path, keep following that path, not the backup.
    func handleMove(to newURL: URL, settleDelay: TimeInterval = 1.0) {
        guard let original = trackedURL, original.standardizedFileURL.path != newURL.standardizedFileURL.path else {
            restartWatcher(); scheduleDiskCheck(); return
        }
        isSettlingMove = true
        DispatchQueue.main.asyncAfter(deadline: .now() + settleDelay) { [weak self] in
            guard let self, !self.isClosed else { return }
            self.isSettlingMove = false
            let values = try? original.resourceValues(forKeys: [.isRegularFileKey])
            if values?.isRegularFile == true {
                self.fileURL = original
            }
            self.stopWatching()
            self.restartWatcher()
            self.scheduleDiskCheck()
        }
    }

    nonisolated override func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        completionHandler(nil)
        Task { @MainActor [weak self] in self?.scheduleDiskCheck() }
    }

    func scheduleDiskCheck(after delay: TimeInterval = 0.12) {
        guard !isClosed else { return }
        diskCheckWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.checkDiskForChanges() }
        diskCheckWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Idempotent. Reads the file, compares with the last known bytes, and reacts only to real changes.
    func checkDiskForChanges(attempt: Int = 0) {
        guard let url = fileURL, !isClosed else { return }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            if !FileManager.default.fileExists(atPath: url.path) {
                if attempt < 5 {
                    diskCheckWork?.cancel()
                    let work = DispatchWorkItem { [weak self] in self?.checkDiskForChanges(attempt: attempt + 1) }
                    diskCheckWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
                } else {
                    conflict = .deleted
                }
            }
            return
        }
        lastSignature = FileSignature(url: url)
        if data == lastKnownData {
            if conflict != nil { conflict = nil; if dirtyVsDisk { scheduleQuickSave() } }
            syncModificationDate(url)
            return
        }
        if dirtyVsDisk {
            conflict = .changed
            return
        }
        reload(from: data, url: url)
    }

    private func syncModificationDate(_ url: URL) {
        if let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
            fileModificationDate = date
        }
    }

    // MARK: - Reload (one undo step)

    private func commonPrefix(_ a: NSString, _ b: NSString) -> Int {
        let limit = min(a.length, b.length)
        let chunk = 8192
        var ba = [unichar](repeating: 0, count: chunk), bb = [unichar](repeating: 0, count: chunk)
        var offset = 0
        while offset < limit {
            let n = min(chunk, limit - offset)
            a.getCharacters(&ba, range: NSRange(location: offset, length: n))
            b.getCharacters(&bb, range: NSRange(location: offset, length: n))
            for i in 0..<n where ba[i] != bb[i] { return offset + i }
            offset += n
        }
        return limit
    }

    private func commonSuffix(_ a: NSString, _ b: NSString, maxLength: Int) -> Int {
        var count = 0
        while count < maxLength,
              a.character(at: a.length - 1 - count) == b.character(at: b.length - 1 - count) { count += 1 }
        return count
    }

    private func closeOpenUndoGroups() {
        guard let um = undoManager else { return }
        while um.groupingLevel > 0 { um.endUndoGrouping() }
    }

    /// Replaces the text with what is on disk, as a single undo step named "Reload from Disk".
    func reload(from data: Data, url: URL) {
        let decoded: DecodedText
        do { decoded = try TextFileCodec.decode(data) } catch {
            editor?.showMessage("The file on disk is no longer readable text: \(error.localizedDescription)")
            lastKnownData = data
            return
        }
        if editor?.textView.hasMarkedText() == true { scheduleDiskCheck(after: 0.3); return }
        let oldNS = nsText
        let newNS = decoded.text as NSString
        var prefix = commonPrefix(oldNS, newNS)
        // never split a surrogate pair
        if prefix > 0, prefix < newNS.length, UTF16.isLeadSurrogate(newNS.character(at: prefix - 1)) { prefix -= 1 }
        var suffix = commonSuffix(oldNS, newNS, maxLength: min(oldNS.length, newNS.length) - prefix)
        if suffix > 0, suffix < newNS.length, UTF16.isTrailSurrogate(newNS.character(at: newNS.length - suffix)) { suffix -= 1 }
        let oldRange = NSRange(location: prefix, length: oldNS.length - prefix - suffix)
        let replacement = newNS.substring(with: NSRange(location: prefix, length: newNS.length - prefix - suffix))

        let selection = editor?.textView.selectedRange() ?? NSRange(location: 0, length: 0)
        let scrollOrigin = editor?.scrollOrigin
        let delta = replacement.utf16.count - oldRange.length

        isApplyingExternalText = true
        if oldRange.length > 0 || !replacement.isEmpty {
            // Timer-driven edits get no "end of event", so an implicit undo group can stay open and swallow
            // several reloads. Close it first, and close ours after, so every reload is its own undo step.
            closeOpenUndoGroups()
            undoManager?.beginUndoGrouping()
            if let tv = editor?.textView {
                tv.breakUndoCoalescing()
                if tv.shouldChangeText(in: oldRange, replacementString: replacement) {
                    textStorage.beginEditing()
                    textStorage.replaceCharacters(in: oldRange, with: NSAttributedString(string: replacement))
                    textStorage.endEditing()
                    tv.didChangeText()
                    undoManager?.setActionName("Reload from Disk")
                } else {
                    // The text view refused the change: do not pretend we are in sync.
                    undoManager?.endUndoGrouping()
                    isApplyingExternalText = false
                    conflict = .changed
                    return
                }
                tv.breakUndoCoalescing()
            } else {
                textStorage.beginEditing()
                textStorage.replaceCharacters(in: oldRange, with: NSAttributedString(string: replacement))
                textStorage.endEditing()
            }
            undoManager?.endUndoGrouping()
            closeOpenUndoGroups()
        }
        isApplyingExternalText = false

        encoding = decoded.encoding
        hasBOM = decoded.hasBOM
        lineEnding = decoded.lineEnding
        lastKnownData = data
        dirtyVsDisk = false
        conflict = nil
        syncModificationDate(url)
        updateChangeCount(.changeCleared)
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.dirtyVsDisk else { return }
            self.updateChangeCount(.changeCleared)
        }

        // keep selection and scroll in place
        var newSelection = selection
        let oldEnd = NSMaxRange(oldRange)
        func map(_ p: Int) -> Int {
            if p <= oldRange.location { return p }
            if p >= oldEnd { return p + delta }
            return oldRange.location
        }
        let start = map(selection.location)
        let end = map(NSMaxRange(selection))
        newSelection = NSRange(location: min(start, newNS.length), length: max(0, min(end, newNS.length) - min(start, newNS.length)))
        editor?.restore(selection: newSelection, scrollOrigin: scrollOrigin)
        editor?.showMessage("Reloaded from disk")
        editor?.refreshStatus()
        StateWriter.shared.schedule()
    }

    // MARK: - Conflict bar actions

    func keepMine(completion: (@MainActor (Bool) -> Void)? = nil) {
        guard let url = fileURL, let type = fileType else { completion?(false); return }
        conflict = nil
        syncModificationDate(url)
        dirtyVsDisk = true
        forceOverwrite = true
        save(to: url, ofType: type, for: .saveOperation) { [weak self] error in
            self?.forceOverwrite = false
            if let error {
                self?.editor?.showMessage("Could not save: \(error.localizedDescription)")
                completion?(false)
            } else { completion?(true) }
        }
    }

    func loadTheirs() {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return }
        reload(from: data, url: url)
    }

    func saveAgain(completion: (@MainActor (Bool) -> Void)? = nil) {
        guard let url = fileURL, let type = fileType else { completion?(false); return }
        conflict = nil
        dirtyVsDisk = true
        forceOverwrite = true
        save(to: url, ofType: type, for: .saveAsOperation) { [weak self] error in
            self?.forceOverwrite = false
            if let error {
                self?.editor?.showMessage("Could not save: \(error.localizedDescription)")
                completion?(false)
            } else { completion?(true) }
        }
    }

    // MARK: - Closing

    /// With unsaved typing that disagrees with the file on disk, closing must ask instead of dropping the typing.
    override func canClose(withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        askBeforeClosing(delegate: delegate, selector: shouldCloseSelector, contextInfo: contextInfo, document: self) {
            super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
        }
    }

    override func shouldCloseWindowController(_ windowController: NSWindowController, delegate: Any?,
                                              shouldClose shouldCloseSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        guard let delegate else {
            super.shouldCloseWindowController(windowController, delegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
            return
        }
        askBeforeClosing(delegate: delegate, selector: shouldCloseSelector, contextInfo: contextInfo, document: nil) {
            super.shouldCloseWindowController(windowController, delegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
        }
    }

    /// Shows the Keep Mine / Load Theirs sheet for this document (used when quit or close was refused).
    func showConflictSheet() {
        guard let window = windowControllers.first?.window, window.attachedSheet == nil else { return }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        askBeforeClosing(delegate: NSNull(), selector: nil, contextInfo: nil, document: nil) {}
    }

    private func askBeforeClosing(delegate: Any, selector: Selector?, contextInfo: UnsafeMutableRawPointer?,
                                  document: NSDocument?, orElse proceed: () -> Void) {
        guard hasUnresolvedConflict, let window = windowControllers.first?.window else { proceed(); return }
        let target = delegate as AnyObject
        nonisolated(unsafe) let info = contextInfo
        func answer(_ close: Bool) {
            guard let sel = selector, let obj = target as? NSObject else { return }
            typealias Fn = @convention(c) (AnyObject, Selector, AnyObject, Bool, UnsafeMutableRawPointer?) -> Void
            let fn = unsafeBitCast(obj.method(for: sel), to: Fn.self)
            // canClose's callback receives the document; shouldCloseWindowController's receives the document too
            fn(obj, sel, document ?? self, close, info)
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        if conflict == .deleted {
            alert.messageText = "This file was deleted from disk while you had unsaved changes."
            alert.informativeText = "Save it again to keep your changes, or close and lose them."
            alert.addButton(withTitle: "Save Again")
            alert.addButton(withTitle: "Close Without Saving")
        } else {
            alert.messageText = "This file changed on disk while you had unsaved changes."
            alert.informativeText = "Keep Mine overwrites the disk copy with your text. Load Theirs replaces your text with the disk copy."
            alert.addButton(withTitle: "Keep Mine")
            alert.addButton(withTitle: "Load Theirs")
        }
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [self] response in
            switch response {
            case .alertFirstButtonReturn:
                if conflict == .deleted { saveAgain { ok in answer(ok) } } else { keepMine { ok in answer(ok) } }
            case .alertSecondButtonReturn:
                if conflict == .deleted { dirtyVsDisk = false; answer(true) } else { loadTheirs(); answer(!hasUnresolvedConflict) }
            default:
                answer(false)
            }
        }
    }

    override func close() {
        isClosed = true
        quickSaveWork?.cancel()
        diskCheckWork?.cancel()
        stopWatching()
        editor?.tearDown()
        super.close()
        StateWriter.shared.schedule()
    }

    // MARK: - LLM features

    @objc func copyForLLM(_ sender: Any?) {
        guard let editor else { return }
        let selection = editor.currentLineSelection()
        let text = CopyForLLM.format(path: displayPath, kind: kind, selection: selection)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        editor.showMessage(CopyForLLM.statusMessage(name: fileURL?.lastPathComponent ?? "Untitled", selection: selection))
    }

    func stateFront() -> StateFront {
        let range = editor?.textView.selectedRange() ?? NSRange(location: 0, length: 0)
        let safeLoc = min(NSMaxRange(range), nsText.length) // cursor = the end of the selection
        return StateFront(
            path: fileURL?.path, name: fileURL?.lastPathComponent ?? "Untitled", kind: kind.rawValue,
            unsaved: isDocumentEdited || dirtyVsDisk, lineCount: lineTable.lineCount,
            cursor: TextPosition.cursor(table: lineTable, text: nsText, offset: safeLoc),
            selection: TextPosition.selection(table: lineTable, text: nsText, range: range))
    }

    func stateEntry(isFront: Bool) -> StateOpenEntry {
        StateOpenEntry(path: fileURL?.path, name: fileURL?.lastPathComponent ?? "Untitled", kind: kind.rawValue,
                       unsaved: isDocumentEdited || dirtyVsDisk, front: isFront)
    }

    func goTo(line: Int, column: Int?) {
        editor?.goTo(line: line, column: column)
    }

    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        let info = printInfo.copy() as! NSPrintInfo
        info.dictionary().addEntries(from: printSettings)
        let view = editor?.textView ?? NSTextView()
        return NSPrintOperation(view: view, printInfo: info)
    }
}

struct FileSignature: Equatable {
    let inode: UInt64
    let size: Int64
    let mtimeSeconds: Int
    let mtimeNanos: Int

    init?(url: URL) {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        inode = UInt64(st.st_ino)
        size = Int64(st.st_size)
        mtimeSeconds = Int(st.st_mtimespec.tv_sec)
        mtimeNanos = Int(st.st_mtimespec.tv_nsec)
    }
}

final class MarginWindowController: NSWindowController {
    /// Cmd-T and the tab bar's "+": a new document as a tab next to this window.
    override func newWindowForTab(_ sender: Any?) {
        let host = window
        NSDocumentController.shared.newDocument(sender)
        if let host, let new = NSApp.keyWindow, new !== host {
            host.addTabbedWindow(new, ordered: .above)
            new.makeKeyAndOrderFront(nil)
        }
    }
}

/// Runs `body` on the main thread. NSDocument reads and writes normally happen there, but a coordinated
/// save (for example from iCloud Drive) may call from elsewhere, so do not assume.
nonisolated func runOnMain<T: Sendable>(_ body: @MainActor () throws -> T) throws -> T {
    if Thread.isMainThread { return try MainActor.assumeIsolated(body) }
    nonisolated(unsafe) var result: Result<T, Error>?
    DispatchQueue.main.sync { result = Result { try MainActor.assumeIsolated(body) } }
    return try result!.get()
}

