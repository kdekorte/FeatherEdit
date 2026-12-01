import AppKit
import WebKit

/// A read-only Markdown preview: renders the document's text as styled HTML
/// in a WKWebView. The tab hosting it is not editable; links to other pages
/// are handed to the default web browser instead of navigating the preview.
final class MarkdownPreviewViewController: NSViewController, WKNavigationDelegate {

    /// The file the preview was opened from (nil for an untitled buffer);
    /// used to reuse an existing preview tab instead of stacking duplicates.
    let sourceURL: URL?

    private let markdown: String
    private let webView = WKWebView()

    init(markdown: String, title: String, sourceURL: URL?) {
        self.markdown = markdown
        self.sourceURL = sourceURL
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not supported")
    }

    override func loadView() {
        view = webView
        webView.navigationDelegate = self
        render()
    }

    /// Re-render the preview from (potentially new) Markdown text.
    func update(markdown: String) {
        guard isViewLoaded else { return }
        webView.loadHTMLString(Self.page(html: MarkdownRenderer.html(from: markdown)),
                               baseURL: nil)
    }

    private func render() {
        webView.loadHTMLString(Self.page(html: MarkdownRenderer.html(from: markdown)),
                               baseURL: nil)
    }

    // MARK: - WKNavigationDelegate

    /// The initial HTML string load has no URL (about:blank); anything else
    /// is a clicked link — open it in the user's browser, never in place.
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // MARK: - Page

    /// The full HTML page: rendered body plus typography, in light and dark
    /// (the web view follows the system appearance).
    static func page(html body: String) -> String {
        """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          :root { color-scheme: light dark; }
          body {
            font: 14px/1.6 -apple-system, system-ui, sans-serif;
            max-width: 780px;
            margin: 24px auto 48px;
            padding: 0 32px;
            color: #1d1d1f;
            background: #ffffff;
            -webkit-text-size-adjust: 100%;
          }
          h1, h2, h3, h4, h5, h6 { line-height: 1.25; margin: 1.4em 0 0.5em; }
          h1 { font-size: 1.9em; border-bottom: 1px solid #d2d2d7; padding-bottom: 0.3em; }
          h2 { font-size: 1.45em; border-bottom: 1px solid #d2d2d7; padding-bottom: 0.25em; }
          h3 { font-size: 1.2em; }
          h4, h5, h6 { font-size: 1em; }
          p { margin: 0.6em 0; }
          a { color: #0066cc; }
          img { max-width: 100%; }
          code {
            font-family: ui-monospace, "SF Mono", Menlo, monospace;
            font-size: 0.88em;
            background: rgba(128, 128, 128, 0.14);
            border-radius: 4px;
            padding: 0.15em 0.35em;
          }
          pre {
            background: rgba(128, 128, 128, 0.14);
            border-radius: 8px;
            padding: 12px 14px;
            overflow-x: auto;
            line-height: 1.45;
          }
          pre code { background: none; padding: 0; }
          blockquote {
            margin: 0.8em 0;
            padding: 0.1em 14px;
            border-left: 4px solid #d2d2d7;
            color: #6e6e73;
          }
          ul, ol { padding-left: 1.6em; }
          li { margin: 0.25em 0; }
          hr { border: none; border-top: 1px solid #d2d2d7; margin: 1.6em 0; }
          table { border-collapse: collapse; }
          del { color: #6e6e73; }
          @media (prefers-color-scheme: dark) {
            body { color: #f5f5f7; background: #1e1e20; }
            h1, h2 { border-bottom-color: #3a3a3e; }
            a { color: #4da3ff; }
            blockquote { border-left-color: #3a3a3e; }
            hr { border-top-color: #3a3a3e; }
            blockquote, del { color: #98989d; }
          }
        </style>
        </head>
        <body>
        \(body)
        </body>
        </html>
        """
    }
}
