import AppKit

/// The editor's text view: the standard NSTextView context menu plus a
/// "Format JSON" item for JSON documents and a "Markdown Preview" item for
/// Markdown files.
final class EditorTextView: NSTextView {

    /// Whether the context menu offers "Format JSON".
    var offersFormatJSON = false
    /// Whether the context menu offers "Markdown Preview".
    var offersMarkdownPreview = false

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        if offersFormatJSON {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Format JSON",
                         action: #selector(MainViewController.formatJSON(_:)),
                         keyEquivalent: "")
        }
        if offersMarkdownPreview {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Markdown Preview",
                         action: #selector(MainViewController.openMarkdownPreview(_:)),
                         keyEquivalent: "")
        }
        return menu
    }
}

/// A monospaced NSTextView with a line-number gutter and optional syntax
/// highlighting. One instance per open document so undo history and scroll
/// position survive tab switches.
final class CodeEditorViewController: NSViewController, NSTextViewDelegate {

    let textView: EditorTextView
    private let scrollView: NSScrollView
    private let ruler: LineNumberRulerView

    /// Called with the 1-based (line, column) of the caret.
    var onSelectionChange: ((Int, Int) -> Void)?
    /// Called after every edit.
    var onTextChanged: (() -> Void)?
    /// Called after an undo or redo (the text may have returned to its saved state).
    var onUndoRedo: (() -> Void)?
    /// Called when the editor scrolls (find highlights repaint the visible area).
    var onScroll: (() -> Void)?

    var syntax: SyntaxProfile? {
        didSet {
            textView.offersFormatJSON = syntax?.name == "JSON"
            rehighlight()
        }
    }
    var highlightingEnabled = true {
        didSet {
            rehighlight()
        }
    }
    /// Word-wrap long lines (on by default). When off, the editor grows to
    /// the longest line and shows a horizontal scrollbar.
    var wrapsLines = true {
        didSet {
            guard isViewLoaded else { return }
            applyWrap()
        }
    }
    /// Editor-only dark theme: background, caret, gutter and syntax palette.
    /// Does not affect the rest of the app's chrome.
    var darkMode = false {
        didSet {
            applyTheme()
            rehighlight()
        }
    }
    /// Monospaced font for the text (from Settings ▸ Editor Font).
    var font: NSFont = SyntaxHighlighter.codeFont {
        didSet {
            guard isViewLoaded else { return }
            textView.font = font
            // Changing the font changes every line's metrics. Re-assert the
            // wrap geometry and invalidate the layout (as a re-embedded pane
            // does), then redraw, or the text can be laid out at a stale width
            // and left blank until the next edit.
            refreshViewSettings()
            rehighlight()
            textView.needsDisplay = true
            scrollView.needsDisplay = true
        }
    }
    var showsLineNumbers = false {
        didSet {
            guard isViewLoaded else { return }
            scrollView.hasVerticalRuler = showsLineNumbers
            scrollView.rulersVisible = showsLineNumbers
            scrollView.verticalRulerView?.isHidden = !showsLineNumbers
            scrollView.needsDisplay = true
        }
    }

    /// The geometry used by the last full layout invalidation (refreshViewSettings).
    private struct LayoutKey: Equatable {
        let width: CGFloat
        let wraps: Bool
        let font: NSFont
    }
    private var lastLayoutKey: LayoutKey?

    var text: String {
        textView.string
    }

    /// Create the primary editor for a document: owns a fresh text storage.
    convenience init(text: String, syntax: SyntaxProfile?) {
        self.init(storage: NSTextStorage(string: text), syntax: syntax)
    }

    /// Create an editor view onto a text storage. Editor splits pass the
    /// primary editor's storage so both panes show and edit the same buffer
    /// (shared text and attributes), while scrolling, selection, undo and the
    /// line-number gutter stay per view.
    init(storage: NSTextStorage, syntax: SyntaxProfile?) {
        self.syntax = syntax

        // One layout manager + text container per text view, all attached to
        // the shared storage.
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(containerSize: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)

        textView = EditorTextView(frame: .zero, textContainer: container)
        textView.isRichText = false
        textView.allowsUndo = true
        textView.offersFormatJSON = syntax?.name == "JSON"
        // A custom VS Code-style find bar (see FindBarView) handles ⌘F, so the
        // native NSTextView find bar is disabled to avoid conflicts.
        textView.usesFindBar = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.font = font
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.textContainer?.lineFragmentPadding = 4

        // Classic NSTextView-inside-NSScrollView setup: the text view tracks
        // the scroll view's width (word wrap) and grows vertically with text.
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]

        scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor.textBackgroundColor

        ruler = LineNumberRulerView(textView: textView)

        super.init(nibName: nil, bundle: nil)
        textView.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not supported")
    }

    override func loadView() {
        view = scrollView
        scrollView.hasVerticalRuler = true
        scrollView.verticalRulerView = ruler
        scrollView.hasHorizontalRuler = false
        scrollView.rulersVisible = showsLineNumbers
        applyTheme()
        applyWrap()
        rehighlight()

        // Keep the gutter in sync with text and scroll changes.
        // Undo and redo can return the text to its saved state; the document
        // re-checks its dirty flag then (see onUndoRedo).
        for name in [NSNotification.Name.NSUndoManagerDidUndoChange,
                     NSNotification.Name.NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(forName: name, object: textView.undoManager,
                                                   queue: .main) { [weak self] _ in
                self?.onUndoRedo?()
            }
        }
        NotificationCenter.default.addObserver(forName: NSText.didChangeNotification,
                                               object: textView, queue: .main) { [weak self] _ in
            self?.ruler.invalidateLineCache()
            // In no-wrap mode the text view must be re-fitted after layout.
            DispatchQueue.main.async { self?.fitTextViewToContent() }
        }
        NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification,
                                               object: textView, queue: .main) { [weak self] _ in
            self?.ruler.refresh()
        }
        // When the scroll view itself resizes (window resize), re-fit the
        // document view so no-wrap mode keeps covering the clip width.
        scrollView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification,
                                               object: scrollView, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.fitTextViewToContent() }
            self?.ruler.refresh()
        }
        // Scroll-wheel scrolling changes the clip view's bounds, not frames.
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                                               object: scrollView.contentView, queue: .main) { [weak self] _ in
            self?.ruler.refresh()
            self?.onScroll?()
        }
        NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification,
                                               object: textView, queue: .main) { [weak self] _ in
            self?.reportSelection()
        }
        NotificationCenter.default.addObserver(forName: NSScrollView.didLiveScrollNotification,
                                               object: scrollView, queue: .main) { [weak self] _ in
            self?.ruler.refresh()
            self?.onScroll?()
        }
        textView.postsBoundsChangedNotifications = true
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        reportSelection()
    }

    func focusEditor() {
        view.window?.makeFirstResponder(textView)
    }

    /// Force the view-level configuration to match the current settings.
    /// Moving a scroll view between superviews (editor splits, tab switches)
    /// can reset its ruler visibility, and the settings' didSet will not fire
    /// when the value is unchanged — so this re-applies it after a pane has
    /// been (re)embedded. Also repairs the text layout after a pane was
    /// detached (see the container-width note below).
    func refreshViewSettings() {
        guard isViewLoaded else { return }
        applyTheme()
        // A pane that was detached (inactive tab, or a tab moved between
        // windows) can carry a layout computed while its text view had no
        // window and zero size — an effectively unbounded line width, which
        // leaves the text laid out on one huge, invisible line. Make sure the
        // view tree has its real geometry first (the invalidation must not
        // re-cache another zero-size layout), then re-assert the wrap
        // geometry and invalidate so the layout recomputes at the real width.
        view.layoutSubtreeIfNeeded()
        textView.textContainer?.widthTracksTextView = wrapsLines
        if wrapsLines {
            // A container width of 0 means "no wrapping" to the layout
            // manager. The tracking normally syncs the width when the text
            // view resizes inside a window, but a pane that was detached and
            // re-embedded misses that sync — so set the width explicitly.
            let clipWidth = scrollView.contentView.bounds.width
            let width = clipWidth > 0 ? clipWidth : textView.frame.width
            if width > 0 {
                textView.textContainer?.containerSize = NSSize(width: width,
                                                                height: CGFloat.greatestFiniteMagnitude)
                textView.frame.size.width = width
            }
        } else {
            textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                                            height: CGFloat.greatestFiniteMagnitude)
        }
        // Re-laying out the whole document is expensive for large files, so
        // only do it when the geometry or font changed since the last layout.
        let width = textView.textContainer?.containerSize.width ?? 0
        let geometry = LayoutKey(width: width, wraps: wrapsLines, font: font)
        if geometry != lastLayoutKey || width <= 0 {
            let full = NSRange(location: 0, length: (textView.string as NSString).length)
            textView.layoutManager?.invalidateLayout(forCharacterRange: full,
                                                     actualCharacterRange: nil)
            lastLayoutKey = geometry
        }
        textView.needsLayout = true
        scrollView.hasVerticalRuler = true
        scrollView.verticalRulerView = ruler
        scrollView.verticalRulerView?.isHidden = !showsLineNumbers
        scrollView.rulersVisible = showsLineNumbers
        ruler.refresh()
        scrollView.needsDisplay = true
        rehighlight()
    }

    // MARK: - NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        ruler.invalidateLineCache()
        rehighlight()
        onTextChanged?()
        reportSelection()
    }

    // MARK: - Private

    /// Apply the editor's color theme (background, caret, gutter).
    private func applyTheme() {
        let background: NSColor = darkMode
            ? NSColor(calibratedWhite: 0.11, alpha: 1)  // #1C1C1C
            : .textBackgroundColor
        textView.backgroundColor = background
        textView.insertionPointColor = darkMode ? .white : .labelColor
        scrollView.backgroundColor = background
        ruler.darkMode = darkMode
    }

    /// Apply the wrap / no-wrap text-view configuration.
    private func applyWrap() {
        if wrapsLines {
            textView.isHorizontallyResizable = false
            textView.textContainer?.widthTracksTextView = true
            textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
            textView.autoresizingMask = [.width]
            scrollView.hasHorizontalScroller = false
            let clipWidth = scrollView.contentView.bounds.width
            if clipWidth > 0 {
                textView.frame.size.width = clipWidth
            }
        } else {
            textView.isHorizontallyResizable = true
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                                            height: CGFloat.greatestFiniteMagnitude)
            textView.autoresizingMask = []
            scrollView.hasHorizontalScroller = true
            fitTextViewToContent()
        }
        textView.needsLayout = true
        ruler.refresh()
    }

    /// In no-wrap mode, size the text view to its content (at least the clip
    /// view's width) so the horizontal scroller spans the longest line.
    func fitTextViewToContent() {
        guard !wrapsLines,
              let layoutManager = textView.layoutManager,
              let container = textView.textContainer else { return }
        let used = layoutManager.usedRect(for: container)
        let clip = scrollView.contentView.bounds
        let inset = textView.textContainerInset
        let width = max(clip.width, used.width + inset.width * 2 + 4)
        let height = max(clip.height, used.height + inset.height * 2)
        textView.frame.size = NSSize(width: width, height: height)
    }

    /// Above this size only the visible region (plus a margin) is colored, so
    /// typing and scrolling in large files stay responsive.
    private static let fullHighlightLimit = 200_000
    private static let highlightMargin = 20_000

    private func rehighlight() {
        guard isViewLoaded else { return }
        let selected = textView.selectedRange
        let restoring = textView.window?.firstResponder == textView
        let storage = textView.textStorage!
        var region: NSRange? = nil
        if storage.length > Self.fullHighlightLimit, let layoutManager = textView.layoutManager,
           let container = textView.textContainer {
            let visible = layoutManager.glyphRange(forBoundingRect: textView.visibleRect, in: container)
            let chars = layoutManager.characterRange(forGlyphRange: visible, actualGlyphRange: nil)
            let start = max(0, chars.location - Self.highlightMargin)
            let end = min(storage.length, NSMaxRange(chars) + Self.highlightMargin)
            region = NSRange(location: start, length: end - start)
        }
        SyntaxHighlighter.apply(to: storage,
                                profile: highlightingEnabled ? syntax : nil,
                                dark: darkMode,
                                font: font,
                                in: region)
        if restoring {
            textView.setSelectedRange(selected)
        }
    }

    private func reportSelection() {
        let range = textView.selectedRange
        let text = textView.string as NSString
        let clamp = Swift.min(range.location, text.length)
        // Count newlines before the caret in place (no substring copies), and
        // remember where the caret's line starts.
        var line = 1
        var lineStart = 0
        var scan = 0
        while scan < clamp {
            let found = text.range(of: "\n", options: [], range: NSRange(location: scan, length: clamp - scan))
            if found.location == NSNotFound { break }
            line += 1
            scan = NSMaxRange(found)
            lineStart = scan
        }
        onSelectionChange?(line, max(clamp - lineStart + 1, 1))
    }
}
