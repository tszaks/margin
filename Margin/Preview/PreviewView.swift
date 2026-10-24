import AppKit
import WebKit
import UniformTypeIdentifiers

final class PreviewView: NSView, WKNavigationDelegate {
    private let webView: WKWebView
    private let imageHandler = LocalImageSchemeHandler()
    private let templateURL: URL
    private var loaded = false
    private var pending: (html: String, base: String)?
    private var pendingFraction: Double?
    private(set) var lastHTML: String?

    override init(frame frameRect: NSRect) {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(imageHandler, forURLScheme: HTMLRenderer.localScheme)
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
        webView.loadFileURL(templateURL, allowingReadAccessTo: templateURL.deletingLastPathComponent())
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func tearDown() {
        webView.navigationDelegate = nil
        try? FileManager.default.removeItem(at: templateURL)
    }

    func show(html: String, baseURL: URL?) {
        imageHandler.root = baseURL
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
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        // The only page the web view may show is our own template. Everything else is routed, never loaded.
        if url.standardizedFileURL == templateURL.standardizedFileURL, navigationAction.navigationType != .linkActivated {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        guard navigationAction.navigationType == .linkActivated else { return }
        switch LinkRouter.route(url) {
        case .openExternal(let u): NSWorkspace.shared.open(u)
        case .openInMargin(let u): NSDocumentController.shared.openDocument(withContentsOf: u, display: true) { _, _, _ in }
        case .reveal(let u): NSWorkspace.shared.activateFileViewerSelecting([u])
        case .ignore: break
        }
    }
}

/// Serves local images for the preview, only from inside the document's folder and only image files.
final class LocalImageSchemeHandler: NSObject, WKURLSchemeHandler {
    var root: URL?

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, let root,
              let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let file = URL(fileURLWithPath: url.path).resolvingSymlinksInPath()
        let base = root.resolvingSymlinksInPath().path
        guard file.path.hasPrefix(base.hasSuffix("/") ? base : base + "/"), let data = try? Data(contentsOf: file) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let response = URLResponse(url: url, mimeType: type.preferredMIMEType ?? "application/octet-stream",
                                   expectedContentLength: data.count, textEncodingName: nil)
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
}
