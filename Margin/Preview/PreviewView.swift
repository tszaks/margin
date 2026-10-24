import AppKit
import WebKit

final class PreviewView: NSView, WKNavigationDelegate {
    private let webView: WKWebView
    private let templateURL: URL
    private var loaded = false
    private var pending: (html: String, base: String)?
    private var pendingFraction: Double?
    private(set) var lastHTML: String?

    override init(frame frameRect: NSRect) {
        let config = WKWebViewConfiguration()
        config.userContentController.addUserScript(
            WKUserScript(source: MarkdownRenderer.userScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webView = WKWebView(frame: .zero, configuration: config)
        templateURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("margin-preview-\(UUID().uuidString).html")
        super.init(frame: frameRect)
        webView.navigationDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        try? MarkdownRenderer.template.write(to: templateURL, atomically: true, encoding: .utf8)
        webView.loadFileURL(templateURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func tearDown() {
        webView.navigationDelegate = nil
        try? FileManager.default.removeItem(at: templateURL)
    }

    func show(html: String, baseURL: URL?) {
        var base = baseURL?.absoluteString ?? ""
        if !base.isEmpty, !base.hasSuffix("/") { base += "/" }
        lastHTML = html
        guard loaded else { pending = (html, base); return }
        push(html, base)
    }

    private func push(_ html: String, _ base: String) {
        guard let data = try? JSONEncoder().encode([html, base]),
              let json = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript("(function(a){ window.setContent(a[0], a[1]); })(\(json))", completionHandler: nil)
    }

    func setScrollFraction(_ fraction: Double) {
        guard loaded else { pendingFraction = fraction; return }
        webView.evaluateJavaScript("window.setScrollFraction(\(max(0, min(1, fraction))))", completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        if let p = pending { push(p.html, p.base); pending = nil }
        if let f = pendingFraction { setScrollFraction(f); pendingFraction = nil }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url else {
            decisionHandler(navigationAction.navigationType == .other ? .allow : .cancel)
            return
        }
        decisionHandler(.cancel)
        if url.isFileURL {
            let ext = url.pathExtension.lowercased()
            if ["md", "markdown", "mdown", "mkd", "mkdn", "txt", "text"].contains(ext) {
                NSDocumentController.shared.openDocument(withContentsOf: url.standardizedFileURL, display: true) { _, _, _ in }
            } else if url.fragment == nil {
                NSWorkspace.shared.open(url)
            }
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}
