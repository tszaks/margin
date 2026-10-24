import AppKit
import UniformTypeIdentifiers

/// Fingerprint of file bytes, used to tell our own writes and no-op events from real outside changes.
struct ContentHash: Equatable {
    let count: Int
    let hash: Int
    init(_ data: Data) {
        count = data.count
        hash = data.hashValue
    }
}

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

    /// Bytes we last wrote to, or read from, the file.
    private var lastKnownHash: ContentHash?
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
        window.tabbingMode = .preferred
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
        try MainActor.assumeIsolated { try readOnMain(data) }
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
        lastKnownHash = ContentHash(data)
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
        try MainActor.assumeIsolated { try writeOnMain(to: url, saveOperation: saveOperation) }
    }

    private func writeOnMain(to url: URL, saveOperation: NSDocument.SaveOperationType) throws {
        let encoded = encodeForSave()
        if saveOperation == .saveToOperation {
            try encoded.data.write(to: url)
            return
        }
        let previous = lastKnownHash
        lastKnownHash = ContentHash(encoded.data)
        do {
            try encoded.data.write(to: url)
        } catch {
            lastKnownHash = previous
            throw error
        }
        dirtyVsDisk = false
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
        if conflict != nil { completionHandler(nil); return }
        super.autosave(withImplicitCancellability: flag, completionHandler: completionHandler)
    }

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

    func scheduleQuickSave() {
        guard fileURL != nil else { return }
        quickSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.quickSaveNow() }
        quickSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    private func quickSaveNow() {
        guard dirtyVsDisk, conflict == nil, !isClosed, let url = fileURL, let type = fileType else { return }
        save(to: url, ofType: type, for: .autosaveInPlaceOperation) { [weak self] error in
            guard let self, let error else { return }
            self.dirtyVsDisk = true
            self.editor?.showMessage("Could not save: \(error.localizedDescription)")
        }
    }

    // MARK: - Watching the file

    private func restartWatcher() {
        guard let url = fileURL, !isClosed else { stopWatching(); return }
        if watchedPath == url.path, watcher != nil { return }
        stopWatching()
        watchedPath = url.path
        watcher = FileWatcher(path: url.path) { [weak self] in
            self?.scheduleDiskCheck()
        }
        lastSignature = FileSignature(url: url)
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollTick() }
        }
    }

    private func stopWatching() {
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
        Task { @MainActor [weak self] in
            self?.restartWatcher()
            self?.scheduleDiskCheck()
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
        let hash = ContentHash(data)
        if hash == lastKnownHash {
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
            lastKnownHash = ContentHash(data)
            return
        }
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
        lastKnownHash = ContentHash(data)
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

    func keepMine() {
        guard let url = fileURL, let type = fileType else { return }
        conflict = nil
        syncModificationDate(url)
        dirtyVsDisk = true
        save(to: url, ofType: type, for: .saveOperation) { [weak self] error in
            if let error { self?.editor?.showMessage("Could not save: \(error.localizedDescription)") }
        }
    }

    func loadTheirs() {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return }
        reload(from: data, url: url)
    }

    func saveAgain() {
        guard let url = fileURL, let type = fileType else { return }
        conflict = nil
        dirtyVsDisk = true
        save(to: url, ofType: type, for: .saveAsOperation) { [weak self] error in
            if let error { self?.editor?.showMessage("Could not save: \(error.localizedDescription)") }
        }
    }

    // MARK: - Closing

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
        let safeLoc = min(range.location, nsText.length)
        return StateFront(
            path: fileURL?.path, name: fileURL?.lastPathComponent ?? "Untitled", kind: kind.rawValue,
            unsaved: isDocumentEdited || dirtyVsDisk, lineCount: lineTable.lineCount,
            cursor: TextPosition.cursor(table: lineTable, offset: safeLoc),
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

final class MarginWindowController: NSWindowController, NSToolbarDelegate {
    private static let copyItemID = NSToolbarItem.Identifier("CopyForLLM")

    override init(window: NSWindow?) {
        super.init(window: window)
        let toolbar = NSToolbar(identifier: "MarginToolbar")
        toolbar.delegate = self
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconOnly
        window?.toolbar = toolbar
    }

    required override init?(coder: NSCoder) { fatalError("not used") }

    override func newWindowForTab(_ sender: Any?) {
        NSDocumentController.shared.newDocument(sender)
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.copyItemID]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.copyItemID]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard itemIdentifier == Self.copyItemID else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = "Copy for LLM"
        item.paletteLabel = "Copy for LLM"
        item.toolTip = "Copy for LLM (Shift-Cmd-C): path, line numbers and selected text"
        item.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "Copy for LLM")
        item.target = nil
        item.action = #selector(TextDocument.copyForLLM(_:))
        return item
    }
}
