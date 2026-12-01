import AppKit

/// One open file: text, its on-disk path, undo/scroll state (kept alive by
/// the editor view controller) and the syntax profile for highlighting.
final class TextDocument {

    private(set) var url: URL?
    let editor: CodeEditorViewController
    private(set) var savedText: String
    private(set) var syntax: SyntaxProfile?

    var displayName: String {
        previewTitle ?? url?.lastPathComponent ?? "untitled"
    }

    /// The rendered Markdown preview shown instead of the editor, when this
    /// tab is a read-only preview (View ▸ Markdown Preview). Nil for normal,
    /// editable tabs.
    private(set) var previewViewController: MarkdownPreviewViewController?
    /// Tab title for a preview tab ("Preview README.md").
    private(set) var previewTitle: String?

    /// True when this tab shows the read-only Markdown preview.
    var isPreview: Bool {
        previewViewController != nil
    }

    var text: String {
        editor.text
    }

    var isDirty: Bool {
        editor.text != savedText
    }

    init(url: URL?, text: String, syntax: SyntaxProfile?) {
        self.url = url
        self.savedText = text
        self.syntax = syntax
        self.editor = CodeEditorViewController(text: text, syntax: syntax)
        editor.textView.offersMarkdownPreview = Self.isMarkdownFile(url)
    }

    /// True for Markdown files (by extension) — they get the "Markdown
    /// Preview" context-menu item and "Markdown" in the status bar.
    static func isMarkdownFile(_ url: URL?) -> Bool {
        guard let url else { return false }
        return ["md", "markdown", "mdown", "mkd"].contains(url.pathExtension.lowercased())
    }

    /// True when this document is a Markdown file on disk.
    var isMarkdownFile: Bool {
        Self.isMarkdownFile(url)
    }

    static func load(from url: URL) -> Result<TextDocument, Error> {
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            return .success(TextDocument(url: url, text: text, syntax: SyntaxProfile.forExtension(of: url)))
        } catch {
            return .failure(error)
        }
    }

    static func scratch() -> TextDocument {
        TextDocument(url: nil, text: "", syntax: nil)
    }

    /// A read-only preview tab for a Markdown document. The preview renders a
    /// snapshot of the source text; the tab rides the normal tab machinery
    /// (its hidden editor buffer stays empty, so it is never dirty).
    static func markdownPreview(of source: TextDocument) -> TextDocument {
        let document = TextDocument(url: nil, text: "", syntax: nil)
        document.previewTitle = "Preview \(source.displayName)"
        document.previewViewController = MarkdownPreviewViewController(
            markdown: source.text,
            title: source.displayName,
            sourceURL: source.url)
        return document
    }

    /// Update state after an explicit Save As to a new path.
    func savedAfterSaveAs(to url: URL) {
        self.url = url
        savedText = editor.text
        if syntax == nil {
            syntax = SyntaxProfile.forExtension(of: url)
            editor.syntax = syntax
        }
        editor.textView.offersMarkdownPreview = isMarkdownFile
    }

    /// Saves the document. When `interactive` is true a save panel may be
    /// shown for files without a path (and the user may cancel).
    enum SaveResult {
        case saved
        case cancelled
        case failed(String)
    }

    @discardableResult
    func save(interactive: Bool, in window: NSWindow?) -> SaveResult {
        var targetURL = url
        if targetURL == nil {
            guard interactive else { return .failed("No file path") }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "untitled.txt"
            guard panel.runModal() == .OK, let chosen = panel.url else { return .cancelled }
            targetURL = chosen
        }
        guard let target = targetURL else { return .cancelled }
        do {
            try editor.text.write(to: target, atomically: true, encoding: .utf8)
            savedText = editor.text
            url = target
            if syntax == nil {
                syntax = SyntaxProfile.forExtension(of: target)
                editor.syntax = syntax
            }
            editor.textView.offersMarkdownPreview = isMarkdownFile
            return .saved
        } catch {
            return .failed("\(target.lastPathComponent): \(error.localizedDescription)")
        }
    }
}
