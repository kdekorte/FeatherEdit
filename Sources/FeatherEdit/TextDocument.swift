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

    /// True when the text differs from the last saved (or opened) text.
    /// Edits set the flag directly (no text copy per keystroke). After an undo
    /// or redo the exact text is compared once, so undoing back to the saved
    /// text correctly shows the document as clean.
    private(set) var isDirty = false

    /// Called after every edit (see CodeEditorViewController).
    func markEdited() {
        isDirty = true
    }

    /// Called after an undo or redo. Compares the text to the saved copy, so a
    /// return to the saved state clears the modified flag.
    func checkDirtyAfterUndo() {
        isDirty = editor.text != savedText
    }

    init(url: URL?, text: String, syntax: SyntaxProfile?) {
        self.url = url
        self.savedText = text
        self.isDirty = false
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

    /// Reads the file's text on a background queue, then calls `completion` on
    /// the main queue. AppKit objects (the editor) are created only on main, so
    /// a large file does not block the window while it is read.
    static func readTextInBackground(from url: URL, completion: @escaping (Result<String, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try String(contentsOf: url, encoding: .utf8) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Builds a document from text already read from `url` (main thread only).
    static func make(url: URL, text: String) -> TextDocument {
        TextDocument(url: url, text: text, syntax: SyntaxProfile.forExtension(of: url))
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
        isDirty = false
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
            isDirty = false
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
