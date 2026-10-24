import AppKit

/// Slim bar above the editor for "file changed on disk" and "file deleted" (no modal dialogs).
final class ChangeBarView: NSView {
    private let label = NSTextField(labelWithString: "")
    private let primary = NSButton(title: "", target: nil, action: nil)
    private let secondary = NSButton(title: "", target: nil, action: nil)
    private var onPrimary: (() -> Void)?
    private var onSecondary: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        label.font = .systemFont(ofSize: 12, weight: .medium)
        for b in [primary, secondary] {
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.target = self
        }
        primary.action = #selector(tapPrimary)
        secondary.action = #selector(tapSecondary)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [label, spacer, primary, secondary])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 12, bottom: 4, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 32),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.22).cgColor
    }

    override var wantsUpdateLayer: Bool { true }

    func configure(message: String, primaryTitle: String, secondaryTitle: String,
                   onPrimary: @escaping () -> Void, onSecondary: @escaping () -> Void) {
        label.stringValue = message
        primary.title = primaryTitle
        secondary.title = secondaryTitle
        self.onPrimary = onPrimary
        self.onSecondary = onSecondary
    }

    @objc private func tapPrimary() { onPrimary?() }
    @objc private func tapSecondary() { onSecondary?() }
}
