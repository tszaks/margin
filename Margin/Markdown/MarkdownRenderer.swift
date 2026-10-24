import Foundation
import Markdown

nonisolated enum MarkdownRenderer {
    static func html(from markdown: String, baseDirectory: URL? = nil) -> String {
        let document = Document(parsing: markdown)
        var renderer = HTMLRenderer(baseDirectory: baseDirectory)
        return renderer.visit(document)
    }

    static let css = """
    :root { color-scheme: light dark; }
    body { font: 15px/1.6 -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif; color: #1f2328; background: #ffffff; margin: 0; }
    #content { max-width: 820px; margin: 0 auto; padding: 24px 28px 64px; word-wrap: break-word; }
    h1, h2, h3, h4, h5, h6 { margin: 1.4em 0 0.6em; line-height: 1.25; font-weight: 600; }
    h1 { font-size: 2em; padding-bottom: .3em; border-bottom: 1px solid #d1d9e0; }
    h2 { font-size: 1.5em; padding-bottom: .3em; border-bottom: 1px solid #d1d9e0; }
    h3 { font-size: 1.25em; } h4 { font-size: 1em; } h5 { font-size: .875em; } h6 { font-size: .85em; color: #59636e; }
    p, ul, ol, blockquote, pre, table { margin: 0 0 16px; }
    a { color: #0969da; text-decoration: none; } a:hover { text-decoration: underline; }
    code { font: 85% ui-monospace, SFMono-Regular, Menlo, monospace; background: rgba(129,139,152,.18); padding: .2em .4em; border-radius: 6px; }
    pre { background: #f6f8fa; padding: 16px; border-radius: 6px; overflow: auto; line-height: 1.45; }
    pre code { background: none; padding: 0; font-size: 85%; }
    blockquote { color: #59636e; border-left: 4px solid #d1d9e0; padding: 0 1em; margin-left: 0; }
    table { border-collapse: collapse; display: block; overflow: auto; }
    th, td { border: 1px solid #d1d9e0; padding: 6px 13px; }
    tr:nth-child(2n) { background: #f6f8fa; }
    img { max-width: 100%; }
    hr { border: 0; border-top: 1px solid #d1d9e0; margin: 24px 0; }
    ul, ol { padding-left: 2em; }
    li input[type=checkbox] { margin: 0 .4em .2em -1.4em; vertical-align: middle; }
    li > p { margin: 0 0 8px; }
    li > ul, li > ol { margin: 4px 0; }
    li { margin: 2px 0; }
    @media (prefers-color-scheme: dark) {
      body { color: #f0f6fc; background: #0d1117; }
      h1, h2 { border-bottom-color: #3d444d; } h6 { color: #9198a1; }
      a { color: #4493f8; }
      code { background: rgba(101,108,118,.3); }
      pre { background: #151b23; }
      blockquote { color: #9198a1; border-left-color: #3d444d; }
      th, td { border-color: #3d444d; } tr:nth-child(2n) { background: #151b23; }
      hr { border-top-color: #3d444d; }
    }
    """

    /// The page is loaded once; content is swapped by `setContent` (defined by a user script) so scroll stays.
    static var template: String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src margin-file: https: data:; script-src 'none'; object-src 'none'; frame-src 'none'">
        <base id="base" href="">
        <style>\(css)</style></head><body><div id="content"></div></body></html>
        """
    }

    static let userScript = """
    window.setContent = function (html, base) {
      var b = document.getElementById('base'); if (b) { b.href = base || ''; }
      var y = window.scrollY;
      document.getElementById('content').innerHTML = html;
      window.scrollTo(0, y);
    };
    window.setScrollFraction = function (f) {
      var max = document.documentElement.scrollHeight - window.innerHeight;
      window.scrollTo(0, Math.max(0, max) * f);
    };
    """
}
