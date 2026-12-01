import Foundation

/// A small, dependency-free Markdown → HTML renderer. Covers the common
/// Markdown a README or note uses: ATX headings, fenced and inline code,
/// emphasis (bold / italic / strikethrough), links, images, block quotes,
/// ordered and unordered lists (with nesting by indentation), horizontal
/// rules and paragraphs. Tables and reference-style links are not supported
/// and render as plain paragraphs.
enum MarkdownRenderer {

    /// Render a Markdown document as an HTML body fragment.
    static func html(from markdown: String) -> String {
        var out: [String] = []
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var index = 0
        while index < lines.count {
            let line = lines[index]

            // Fenced code block: ``` … ```
            if line.hasPrefix("```") {
                let language = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                index += 1
                while index < lines.count, !lines[index].hasPrefix("```") {
                    code.append(lines[index])
                    index += 1
                }
                index += 1 // closing fence (or end of input)
                let cls = language.isEmpty ? "" : " class=\"language-\(escape(language))\""
                out.append("<pre><code\(cls)>\(escape(code.joined(separator: "\n")))</code></pre>")
                continue
            }

            // Blank line: block separator.
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                index += 1
                continue
            }

            // ATX heading: # … ######
            if let heading = headingLevel(of: line) {
                let text = inline(String(line.dropFirst(heading)).trimmingCharacters(in: .whitespaces))
                out.append("<h\(heading)>\(text)</h\(heading)>")
                index += 1
                continue
            }

            // Horizontal rule: ---, ***, ___ (3+ of one character).
            if isHorizontalRule(line) {
                out.append("<hr>")
                index += 1
                continue
            }

            // Block quote: consecutive lines starting with ">".
            if line.hasPrefix(">") {
                var quoted: [String] = []
                while index < lines.count, lines[index].hasPrefix(">") {
                    quoted.append(String(lines[index].dropFirst()).trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                out.append("<blockquote>\n\(html(from: quoted.joined(separator: "\n")))\n</blockquote>")
                continue
            }

            // Lists: consecutive list items, nesting by leading indentation
            // (2 spaces per level).
            if listItemMarker(of: line) != nil {
                var items: [(indent: Int, text: String, ordered: Bool)] = []
                while index < lines.count {
                    guard let marker = listItemMarker(of: lines[index]) else { break }
                    let indent = leadingSpaces(of: lines[index])
                    items.append((indent / 2, marker.text, marker.ordered))
                    index += 1
                }
                if let first = items.first {
                    out.append(renderList(items, ordered: first.ordered))
                }
                continue
            }

            // Paragraph: consecutive lines until a blank line or block start.
            var paragraph: [String] = []
            while index < lines.count {
                let current = lines[index]
                if current.trimmingCharacters(in: .whitespaces).isEmpty
                    || current.hasPrefix("```") || current.hasPrefix(">")
                    || headingLevel(of: current) != nil
                    || isHorizontalRule(current)
                    || listItemMarker(of: current) != nil { break }
                paragraph.append(current)
                index += 1
            }
            out.append("<p>\(inline(paragraph.joined(separator: "\n")))</p>")
        }
        return out.joined(separator: "\n")
    }

    private static func headingLevel(of line: String) -> Int? {
        var count = 0
        for char in line {
            if char == "#" { count += 1 } else { break }
        }
        guard (1...6).contains(count) else { return nil }
        let rest = line.dropFirst(count)
        guard rest.first == " " || rest.first == "\t" || rest.isEmpty else { return nil }
        return count
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 3 else { return false }
        let chars = Set(trimmed)
        return chars == Set("-") || chars == Set("*") || chars == Set("_")
    }

    /// The marker of a list line, or nil: "1. text", "- text", "* text", "+ text".
    private static func listItemMarker(of line: String) -> (text: String, ordered: Bool)? {
        let indent = leadingSpaces(of: line)
        let content = String(line.dropFirst(indent))
        if content.hasPrefix("- ") || content.hasPrefix("* ") || content.hasPrefix("+ ") {
            return (String(content.dropFirst(2)), false)
        }
        // Ordered: digits followed by ". " or ") ".
        let digits = content.prefix { $0.isNumber }
        if !digits.isEmpty {
            let after = content.dropFirst(digits.count)
            if after.hasPrefix(". ") || after.hasPrefix(") ") {
                return (String(after.dropFirst(2)), true)
            }
        }
        return nil
    }

    private static func leadingSpaces(of line: String) -> Int {
        line.prefix { $0 == " " }.count
    }

    /// Render list items as nested <ul>/<ol>, two spaces of indentation per
    /// nesting level.
    private static func renderList(_ items: [(indent: Int, text: String, ordered: Bool)],
                                   ordered: Bool) -> String {
        var out = ordered ? "<ol>" : "<ul>"
        var index = 0
        while index < items.count {
            let item = items[index]
            // Collect the run of items strictly deeper than this one.
            var nested: [(indent: Int, text: String, ordered: Bool)] = []
            var scan = index + 1
            while scan < items.count, items[scan].indent > item.indent {
                nested.append(items[scan])
                scan += 1
            }
            let nestedHTML = nested.isEmpty ? "" : "\n" + renderList(nested, ordered: nested[0].ordered)
            out += "\n<li>\(inline(item.text))\(nestedHTML)</li>"
            index = scan
        }
        out += "\n\(ordered ? "</ol>" : "</ul>")"
        return out
    }

    // MARK: - Inline

    /// Inline markup: escape HTML first, then code spans, images, links and
    /// emphasis. Code spans are protected from further processing. In each
    /// `groups`, index 0 is the full match and 1… are the capture groups.
    private static func inline(_ raw: String) -> String {
        var text = escape(raw)
        var codeSpans: [String] = []

        // `code` — pull out before emphasis so its contents stay literal.
        text = replace(pattern: "`([^`\\n]+)`", in: text) { groups in
            codeSpans.append("<code>\(groups[1])</code>")
            return "\u{0}\(codeSpans.count - 1)\u{0}"
        }

        // Images before links: ![alt](src)
        text = replace(pattern: "!\\[([^\\]]*)\\]\\(([^)\\s]+)(?:\\s+\"[^\"]*\")?\\)", in: text) { groups in
            "<img src=\"\(groups[2])\" alt=\"\(groups[1])\" title=\"\(groups[1])\">"
        }
        // Links: [text](url)
        text = replace(pattern: "\\[([^\\]]+)\\]\\(([^)\\s]+)(?:\\s+\"[^\"]*\")?\\)", in: text) { groups in
            "<a href=\"\(groups[2])\">\(groups[1])</a>"
        }

        // Emphasis (order matters: bold before italic, both before strike).
        text = replace(pattern: "\\*\\*([^*\\n]+)\\*\\*", in: text) { "<strong>\($0[1])</strong>" }
        text = replace(pattern: "__([^_\\n]+)__", in: text) { "<strong>\($0[1])</strong>" }
        text = replace(pattern: "\\*([^*\\n]+)\\*", in: text) { "<em>\($0[1])</em>" }
        text = replace(pattern: "_([^_\\n]+)_", in: text) { "<em>\($0[1])</em>" }
        text = replace(pattern: "~~([^~\\n]+)~~", in: text) { "<del>\($0[1])</del>" }

        // Restore the code spans.
        for (index, span) in codeSpans.enumerated() {
            text = text.replacingOccurrences(of: "\u{0}\(index)\u{0}", with: span)
        }
        return text
    }

    /// Escape the five HTML-significant characters.
    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    /// Replace each regex match (and its capture groups, run through the
    /// transform) in a string.
    private static func replace(pattern: String, in text: String,
                                using transform: ([String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        var result = ""
        var location = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard match.range.location >= location else { continue }
            let groups = (0..<match.numberOfRanges).map { ns.substring(with: match.range(at: $0)) }
            result += ns.substring(with: NSRange(location: location,
                                                 length: match.range.location - location))
            result += transform(groups)
            location = match.range.location + match.range.length
        }
        result += ns.substring(from: location)
        return result
    }
}
