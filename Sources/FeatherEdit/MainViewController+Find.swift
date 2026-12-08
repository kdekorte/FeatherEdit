import AppKit

/// Find & Replace: a VS Code-style find bar (FindBarView) floating over the
/// editor. Every match is highlighted live in the text; the current match is
/// selected and scrolled into view. Supports case-sensitive, whole-word and
/// regular-expression matching, plus single and Replace All.
extension MainViewController {

    /// Non-current matches are tinted yellow, the current one orange.
    private static let matchColor = NSColor.systemYellow.withAlphaComponent(0.45)
    private static let currentMatchColor = NSColor.systemOrange

    // MARK: - Actions (menu bar / keyboard shortcuts)

    @IBAction func showFind(_ sender: Any?) {
        // Find works on the active editor; a read-only preview tab has none.
        guard activeDocument?.isPreview != true else { return }
        findBar.isHidden = false
        findBar.showReplaceRow(false)
        findBar.focusFindField()
        refreshFind()
    }

    @IBAction func showFindAndReplace(_ sender: Any?) {
        guard activeDocument?.isPreview != true else { return }
        findBar.isHidden = false
        findBar.showReplaceRow(true)
        findBar.focusFindField()
        refreshFind()
    }

    @IBAction func findNextMatch(_ sender: Any?) {
        // Like VS Code: ⌘G with the bar closed reopens it with the last query.
        if findBar.isHidden {
            showFind(sender)
            return
        }
        stepFind(forward: true)
    }

    @IBAction func findPreviousMatch(_ sender: Any?) {
        guard !findBar.isHidden else {
            showFind(sender)
            return
        }
        stepFind(forward: false)
    }

    // MARK: - Bar lifecycle

    /// Wire the find bar callbacks (called once from viewDidLoad).
    func setupFindBar() {
        findBar.onClose = { [weak self] in self?.closeFindBar() }
        findBar.onNext = { [weak self] in self?.stepFind(forward: true) }
        findBar.onPrevious = { [weak self] in self?.stepFind(forward: false) }
        findBar.onQueryOrOptionsChanged = { [weak self] in
            self?.scheduleFindRefresh()
        }
        findBar.onReplace = { [weak self] in self?.replaceCurrentMatch() }
        findBar.onReplaceAll = { [weak self] in self?.replaceAllMatches() }
    }

    func closeFindBar() {
        findDebounceTimer?.invalidate()
        findDebounceTimer = nil
        findBar.isHidden = true
        clearFindHighlights()
        findMatches = []
        findCurrent = -1
        findRegex = nil
        findBar.setResult(current: nil, total: 0)
        activePane?.focusEditor()
    }

    // MARK: - Matching

    /// Run the find refresh shortly after typing stops. Each keystroke restarts
    /// the timer, so a large file is searched once per pause, not per key.
    /// `stepToMatch` also selects the first match (used by the find field);
    /// edits pass false so the caret is not moved.
    func scheduleFindRefresh(stepToMatch: Bool = true) {
        findDebounceTimer?.invalidate()
        findDebounceTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.refreshFind()
            if stepToMatch {
                self.stepFind(forward: true)
            }
        }
    }

    /// Recompute the matches in the active editor and repaint the highlights.
    /// Called on every query/options change, text edit and tab switch.
    func refreshFind() {
        clearFindHighlights()
        findMatches = []
        findCurrent = -1
        findRegex = buildFindRegex()

        guard !findBar.isHidden,
              let editor = activePane,
              let regex = findRegex else {
            findBar.setResult(current: nil, total: 0)
            return
        }

        let text = editor.textView.string
        let full = NSRange(location: 0, length: (text as NSString).length)
        findMatches = regex.matches(in: text, range: full)
            .map(\.range)
            .filter { $0.length > 0 }
        applyHighlights(to: editor)
        findBar.setResult(current: nil, total: findMatches.count)
    }

    /// Build the regex for the current query and toggle options. The query is
    /// escaped unless regex mode is on; whole-word wraps it in \b…\b.
    private func buildFindRegex() -> NSRegularExpression? {
        let query = findBar.query
        guard !query.isEmpty else { return nil }
        var pattern = findBar.options.regex
            ? query
            : NSRegularExpression.escapedPattern(for: query)
        if findBar.options.wholeWord {
            pattern = "\\b(?:" + pattern + ")\\b"
        }
        var options: NSRegularExpression.Options = []
        if !findBar.options.caseSensitive {
            options.insert(.caseInsensitive)
        }
        return try? NSRegularExpression(pattern: pattern, options: options)
    }

    /// Repaint the highlights for the current match list (used on scroll).
    /// Unlike refreshFind this does not recompute the matches.
    func refreshFindHighlights() {
        guard let editor = activePane, !findMatches.isEmpty else { return }
        applyHighlights(to: editor)
    }

    /// Paint the match highlights. They are drawn as layout-manager temporary
    /// attributes (not text-storage attributes), so they never touch the text,
    /// the undo history or the syntax colors. Only matches in the visible area
    /// are painted, which keeps large files responsive; the current match is
    /// always painted.
    private func applyHighlights(to editor: CodeEditorViewController) {
        guard let layoutManager = editor.textView.layoutManager else { return }
        let length = (editor.textView.string as NSString).length
        let visibleRange = visibleCharacterRange(of: editor.textView)
        let paintRange = NSRange(location: 0, length: length)
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: paintRange)

        for (index, range) in findMatches.enumerated() {
            let isCurrent = index == findCurrent
            guard isCurrent || NSIntersectionRange(range, visibleRange).length > 0 else { continue }
            layoutManager.addTemporaryAttribute(.backgroundColor,
                                                value: isCurrent ? Self.currentMatchColor : Self.matchColor,
                                                forCharacterRange: range)
        }
    }

    /// The characters currently on screen in an editor, for limiting highlights.
    private func visibleCharacterRange(of textView: NSTextView) -> NSRange {
        guard let layoutManager = textView.layoutManager,
              let container = textView.textContainer else {
            return NSRange(location: 0, length: (textView.string as NSString).length)
        }
        let glyphs = layoutManager.glyphRange(forBoundingRect: textView.visibleRect, in: container)
        return layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    }

    /// Remove find highlights from every open tab (temporary attributes only,
    /// so the text, undo history and syntax colors are never touched).
    private func clearFindHighlights() {
        for document in documents {
            guard let layoutManager = document.editor.textView.layoutManager else { continue }
            let length = (document.editor.textView.string as NSString).length
            layoutManager.removeTemporaryAttribute(.backgroundColor,
                                                   forCharacterRange: NSRange(location: 0, length: length))
        }
    }

    /// Move to the next/previous match, selecting and revealing it. With no
    /// current match, the search starts at the caret (or `from`, used after a
    /// replacement so the following match is picked up).
    func stepFind(forward: Bool, from anchor: Int? = nil) {
        guard let editor = activePane else { return }
        if findMatches.isEmpty { refreshFind() }
        guard !findMatches.isEmpty else { return }

        let selection = editor.textView.selectedRange
        let anchor = anchor ?? selection.location

        let index: Int
        if findCurrent >= 0 && findCurrent < findMatches.count {
            index = (findCurrent + (forward ? 1 : -1) + findMatches.count) % findMatches.count
        } else if forward {
            // First match at or after the caret (wrapping to the start).
            index = findMatches.firstIndex(where: {
                NSLocationInRange(anchor, $0) || $0.location >= anchor
            }) ?? 0
        } else {
            // Last match that ends before the caret (wrapping to the end).
            index = findMatches.lastIndex(where: { NSMaxRange($0) <= anchor })
                ?? findMatches.count - 1
        }

        findCurrent = index
        applyHighlights(to: editor)
        let range = findMatches[index]
        editor.textView.setSelectedRange(range)
        editor.textView.scrollRangeToVisible(range)
        findBar.setResult(current: index, total: findMatches.count)
    }

    // MARK: - Replacing

    /// Replace the current match and jump to the next one.
    func replaceCurrentMatch() {
        guard let editor = activePane,
              findCurrent >= 0, findCurrent < findMatches.count,
              let regex = findRegex else { return }
        let range = findMatches[findCurrent]
        guard let replacement = findReplacement(for: regex, in: range) else { return }
        editor.textView.replaceCharacters(in: range, with: replacement)
        // replaceCharacters does not fire the delegate's textDidChange;
        // without this the replacement is not re-highlighted and the dirty
        // dot does not refresh.
        editor.textView.didChangeText()

        // The edit above refreshed the matches; select the next one after the
        // text we just inserted.
        let anchor = range.location + (replacement as NSString).length
        findCurrent = -1
        refreshFind()
        stepFind(forward: true, from: anchor)
    }

    /// Replace every match in a single undo step.
    func replaceAllMatches() {
        guard let editor = activePane,
              let regex = findRegex,
              !findMatches.isEmpty else { return }
        let textView = editor.textView
        let undoManager = textView.undoManager
        undoManager?.beginUndoGrouping()
        // Snapshot the ranges and work back to front so they stay valid as
        // the text shifts under each replacement.
        let matches = findMatches
        for range in matches.reversed() {
            if let replacement = findReplacement(for: regex, in: range) {
                textView.replaceCharacters(in: range, with: replacement)
            }
        }
        undoManager?.endUndoGrouping()
        // Re-highlight the replaced text and refresh the dirty state (see
        // replaceCurrentMatch for why this is needed after replaceCharacters).
        textView.didChangeText()
        refreshFind()
    }

    /// Expand the replacement string for one match ($1-style group references
    /// in regex mode; a literal string otherwise).
    private func findReplacement(for regex: NSRegularExpression, in range: NSRange) -> String? {
        guard let textView = activePane?.textView else { return nil }
        let text = textView.string
        guard let result = regex.firstMatch(in: text, range: range) else { return nil }
        let template = findBar.options.regex
            ? findBar.replacement
            : NSRegularExpression.escapedTemplate(for: findBar.replacement)
        return regex.replacementString(for: result, in: text, offset: 0, template: template)
    }
}
