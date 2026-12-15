import AppKit

final class EditorViewController: NSViewController, NSTextViewDelegate, NSSplitViewDelegate {
    unowned let document: TextDocument

    let scrollView = NSScrollView()
    private(set) var textView: MarginTextView!
    private let layoutManager = NSLayoutManager()
    private let textContainer = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    private let ruler: LineNumberRuler
    private let splitView = NSSplitView()
    private let previewView = PreviewView()
    private let bar = ChangeBarView()
    private let statusBar = StatusBarView()

    private var statsWork: DispatchWorkItem?
    private var previewWork: DispatchWorkItem?
    private var previewGeneration = 0
    private var words = 0
    private var characters = 0
    private var observers = [NSObjectProtocol]()
    private var tornDown = false
    private var needsDividerPosition = false

    init(document: TextDocument) {
        self.document = document
        ruler = LineNumberRuler(scrollView: scrollView, orientation: .verticalRuler)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var scrollOrigin: NSPoint { scrollView.contentView.bounds.origin }

    // MARK: - View setup

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 680))
        view = root

        layoutManager.allowsNonContiguousLayout = true
        layoutManager.addTextContainer(textContainer)
        document.textStorage.addLayoutManager(layoutManager)
        textView = MarginTextView(frame: NSRect(x: 0, y: 0, width: 860, height: 680), textContainer: textContainer)
        textView.delegate = self
        textView.isRichText = false
        textView.importsGraphics = false
        textView.usesFontPanel = false
        textView.usesRuler = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticDataDetectionEnabled = false
        textView.textContainerInset = NSSize(width: 16, height: 14)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        Prefs.apply(to: textView)

        scrollView.contentView = HorizontalLockClipView() // must be set before the document view
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.contentView.postsBoundsChangedNotifications = true
        ruler.document = document
        ruler.clientView = textView
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = Prefs.showLineNumbers

        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.addArrangedSubview(scrollView)
        splitView.addArrangedSubview(previewView)
        splitView.setHoldingPriority(NSLayoutConstraint.Priority(260), forSubviewAt: 0)
        splitView.setHoldingPriority(NSLayoutConstraint.Priority(250), forSubviewAt: 1)
        previewView.isHidden = true

        let stack = NSStackView(views: [bar, splitView, statusBar])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.distribution = .fill
        stack.alignment = .width
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        splitView.setContentHuggingPriority(.defaultLow, for: .vertical)
        bar.isHidden = true

        applyWrap()
        applyTypingAttributes()
        observe()
        refreshBar()
        updatePreviewVisibility(initial: true)
        documentTextChanged()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(textView)
        applyWrap()
    }

    private func observe() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didScroll() }
        })
        scrollView.contentView.postsFrameChangedNotifications = true
        observers.append(nc.addObserver(forName: NSView.frameDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncTextWidth() }
        })
        textView.postsFrameChangedNotifications = true
        observers.append(nc.addObserver(forName: NSView.frameDidChangeNotification, object: textView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.ruler.needsDisplay = true }
        })
        observers.append(nc.addObserver(forName: .marginPrefsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.prefsChanged() }
        })
    }

    func tearDown() {
        guard !tornDown else { return }
        tornDown = true
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        statsWork?.cancel()
        previewWork?.cancel()
        previewView.tearDown()
        document.textStorage.removeLayoutManager(layoutManager)
        textView.delegate = nil
    }

    // MARK: - Preferences

    private func prefsChanged() {
        Prefs.apply(to: textView)
        applyWrap()
        scrollView.rulersVisible = Prefs.showLineNumbers
        document.refreshStyling()
        ruler.needsDisplay = true
        updatePreviewVisibility(initial: false)
    }

    func applyTypingAttributes() {
        textView.typingAttributes = [.font: Prefs.baseFont, .foregroundColor: NSColor.labelColor]
    }

    /// Text always wraps to the window width; there is never a horizontal scroller.
    private func applyWrap() {
        scrollView.hasHorizontalScroller = false
        scrollView.horizontalScrollElasticity = .none
        textContainer.widthTracksTextView = true
        textContainer.lineBreakMode = .byWordWrapping // a word wider than the line is still broken by character
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        ruler.updateThickness()
        syncTextWidth()
    }

    // MARK: - Document callbacks

    func documentTextChanged() {
        guard isViewLoaded else { return }
        ruler.updateThickness()
        ruler.needsDisplay = true
        scheduleStats()
        schedulePreview()
        StateWriter.shared.schedule()
    }

    func documentKindChanged() {
        guard isViewLoaded else { return }
        updatePreviewVisibility(initial: false)
    }

    private func scheduleStats() {
        statsWork?.cancel()
        let big = document.textStorage.length > 200_000
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let result = TextStats.count(self.document.nsText)
            self.words = result.words
            self.characters = result.characters
            self.refreshStatus()
        }
        statsWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (big ? 0.5 : 0.12), execute: work)
        refreshStatus()
    }

    func refreshStatus() {
        guard isViewLoaded else { return }
        let sel = min(NSMaxRange(textView.selectedRange()), document.textStorage.length)
        let cursor = TextPosition.cursor(table: document.lineTable, text: document.nsText, offset: sel)
        let stats = "\(words) words · \(characters) characters · Ln \(cursor.line), Col \(cursor.column)"
        var enc = document.encoding.displayName
        if document.hasBOM { enc += " (BOM)" }
        statusBar.set(stats: stats, encoding: "\(enc) · \(document.lineEnding.label)")
    }

    func showMessage(_ text: String) {
        guard isViewLoaded else { return }
        statusBar.showMessage(text)
    }

    func refreshBar() {
        guard isViewLoaded else { return }
        switch document.conflict {
        case .none:
            bar.isHidden = true
        case .changed:
            bar.configure(message: "This file changed on disk.", primaryTitle: "Keep Mine", secondaryTitle: "Load Theirs",
                          onPrimary: { [weak self] in self?.document.keepMine() },
                          onSecondary: { [weak self] in self?.document.loadTheirs() })
            bar.isHidden = false
        case .deleted:
            bar.configure(message: "This file was deleted or moved on disk.", primaryTitle: "Save Again", secondaryTitle: "Close",
                          onPrimary: { [weak self] in self?.document.saveAgain() },
                          onSecondary: { [weak self] in self?.view.window?.performClose(nil) })
            bar.isHidden = false
        }
    }

    // MARK: - Selection, scroll, goto

    func currentLineSelection() -> LineSelection? {
        let range = textView.selectedRange()
        guard range.length > 0, NSMaxRange(range) <= document.nsText.length else { return nil }
        let (start, end) = TextPosition.lineRange(table: document.lineTable, range: range)
        return LineSelection(startLine: start, endLine: end, text: document.nsText.substring(with: range))
    }

    func restore(selection: NSRange, scrollOrigin: NSPoint?) {
        let length = document.nsText.length
        let loc = min(selection.location, length)
        textView.setSelectedRange(NSRange(location: loc, length: min(selection.length, length - loc)))
        if let origin = scrollOrigin {
            let clip = scrollView.contentView
            let maxY = max(0, textView.frame.height - clip.bounds.height)
            clip.scroll(to: NSPoint(x: origin.x, y: min(origin.y, maxY)))
            scrollView.reflectScrolledClipView(clip)
        }
    }

    func goTo(line: Int, column: Int?) {
        let table = document.lineTable
        let l = max(0, min(line - 1, table.lineCount - 1))
        let start = table.lineStart(l)
        let ns = document.nsText
        var lineLength = 0
        if start < ns.length {
            let lr = ns.lineRange(for: NSRange(location: start, length: 0))
            lineLength = lr.length
            if lineLength > 0, ns.character(at: NSMaxRange(lr) - 1) == 0x0A { lineLength -= 1 }
        }
        let lineText = lineLength > 0 ? ns.substring(with: NSRange(location: start, length: lineLength)) : ""
        let col = TextPosition.utf16Offset(inLine: lineText, column: column ?? 1)
        textView.setSelectedRange(NSRange(location: start + col, length: 0))
        view.window?.makeFirstResponder(textView)
        centerSelection(at: start)
        // The window may not have its final size or layout yet; repeat once the run loop has caught up.
        for delay in [0.0, 0.15, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, !self.tornDown, self.textView.selectedRange().location == start + col else { return }
                self.centerSelection(at: start)
            }
        }
    }

    /// Scrolls so the line containing `offset` sits in the middle of the visible area.
    private func centerSelection(at offset: Int) {
        let ns = document.nsText
        guard ns.length > 0 else { return }
        let char = min(offset, ns.length - 1)
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: char, length: 1))
        textView.sizeToFit()
        let glyph = layoutManager.glyphIndexForCharacter(at: char)
        let rect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let clip = scrollView.contentView
        let targetY = rect.midY + textView.textContainerOrigin.y - clip.bounds.height / 2
        let wanted = NSRect(x: clip.bounds.origin.x, y: max(0, targetY), width: clip.bounds.width, height: clip.bounds.height)
        clip.scroll(to: clip.constrainBoundsRect(wanted).origin)
        scrollView.reflectScrolledClipView(clip)
    }

    // MARK: - Text view delegate

    func undoManager(for view: NSTextView) -> UndoManager? {
        document.undoManager
    }

    /// The buffer only ever contains "\n": pasted or typed CR / CRLF is turned into "\n" before it goes in.
    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard let text = replacementString, text.utf8.contains(0x0D) else { return true }
        textView.insertText(TextFileCodec.collapseToLF(text), replacementRange: affectedCharRange)
        return false
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard isViewLoaded else { return }
        refreshStatus()
        ruler.needsDisplay = true
        StateWriter.shared.schedule()
    }

    private func didScroll() {
        ruler.needsDisplay = true
        guard !previewView.isHidden else { return }
        let clip = scrollView.contentView
        let range = textView.frame.height - clip.bounds.height
        previewView.setScrollFraction(range > 0 ? Double(clip.bounds.origin.y / range) : 0)
    }

    // MARK: - Preview

    var previewAvailable: Bool { document.kind == .markdown }

    private func updatePreviewVisibility(initial: Bool) {
        let want = Prefs.showPreview && previewAvailable
        guard previewView.isHidden == want else { return }
        previewView.isHidden = !want
        splitView.adjustSubviews()
        if want {
            needsDividerPosition = true
            positionDividerIfReady()
            renderPreview()
        }
    }

    /// The divider can only be placed once the split view has a real width (not during loadView).
    private func positionDividerIfReady() {
        guard needsDividerPosition, splitView.bounds.width > 520, !previewView.isHidden else { return }
        needsDividerPosition = false
        splitView.setPosition(splitView.bounds.width / 2, ofDividerAt: 0)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        positionDividerIfReady()
        syncTextWidth()
    }

    /// On current macOS the line-number ruler overlays the clip view and is accounted for with a content inset,
    /// so the text view must be narrower than the clip view by that inset or wrapped text runs under the edge.
    /// Always taken from the clip view's current bounds, never from a cached size.
    func syncTextWidth() {
        let clip = scrollView.contentView
        let width = clip.bounds.width - clip.contentInsets.left - clip.contentInsets.right
        guard width > 1, abs(textView.frame.width - width) > 0.5 else { return }
        textView.setFrameSize(NSSize(width: width, height: textView.frame.height))
    }

    private func schedulePreview() {
        guard !previewView.isHidden else { return }
        previewWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.renderPreview() }
        previewWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    private func renderPreview() {
        guard !previewView.isHidden else { return }
        previewGeneration += 1
        let generation = previewGeneration
        let text = document.textStorage.string
        let base = document.fileURL?.deletingLastPathComponent()
        Task.detached(priority: .userInitiated) {
            let html = MarkdownRenderer.html(from: text, baseDirectory: base)
            await MainActor.run { [weak self] in
                guard let self, self.previewGeneration == generation else { return }
                self.previewView.show(html: html, baseURL: base)
                self.didScroll()
            }
        }
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        splitView.bounds.width > 520 ? max(proposedMinimumPosition, 240) : proposedMinimumPosition
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        splitView.bounds.width > 520 ? min(proposedMaximumPosition, splitView.bounds.width - 240) : proposedMaximumPosition
    }
}

/// Keeps the text from ever sliding sideways (two-finger swipe, find jumps, scrollRangeToVisible).
final class HorizontalLockClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        rect.origin.x = -contentInsets.left
        return rect
    }

    override func setBoundsOrigin(_ newOrigin: NSPoint) {
        super.setBoundsOrigin(NSPoint(x: -contentInsets.left, y: newOrigin.y))
    }

    override func scroll(to newOrigin: NSPoint) {
        super.scroll(to: NSPoint(x: -contentInsets.left, y: newOrigin.y))
    }
}
