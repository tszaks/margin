import AppKit

final class StatusBarView: NSView {
    private let statsLabel = StatusBarView.makeLabel()
    private let messageLabel = StatusBarView.makeLabel()
    private let encodingLabel = StatusBarView.makeLabel()
    private var messageTimer: Timer?

    private static func makeLabel() -> NSTextField {
        let l = NSTextField(labelWithString: "")
        l.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        l.textColor = .secondaryLabelColor
        l.lineBreakMode = .byTruncatingTail
        return l
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        messageLabel.textColor = .controlAccentColor
        messageLabel.alignment = .center
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statsLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        encodingLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let separator = NSBox()
        separator.boxType = .separator
        let stack = NSStackView(views: [statsLabel, messageLabel, encodingLabel])
        stack.orientation = .horizontal
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        for v in [separator, stack] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func set(stats: String, encoding: String) {
        statsLabel.stringValue = stats
        encodingLabel.stringValue = encoding
    }

    func showMessage(_ text: String) {
        messageLabel.stringValue = text
        messageTimer?.invalidate()
        messageTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.messageLabel.stringValue = "" }
        }
    }

    var currentMessage: String { messageLabel.stringValue }
}
