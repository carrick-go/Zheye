import AppKit

/// Inspect only the current line when moving the caret. All ranges in the
/// editor, including those returned by the input method, are UTF-16 ranges.
struct FormatContext {
    private(set) var level = 0
    private(set) var active = Set<String>()
    private var spans = [String: NSRange]()

    init() {}
    init(_ editor: Writer, _ selection: NSRange) {
        guard let storage = editor.textStorage else { return }
        if editor.inFencedCode(at: selection.location) {
            active.insert("code")
            return
        }
        self = FormatContext(storage.mutableString, selection: selection)
    }

    init(_ text: NSString, selection: NSRange) {
        guard selection.location != NSNotFound, selection.end <= text.length else { return }
        let range = text.lineRange(for: NSRange(location: selection.location, length: 0))
        guard range.length > 0 else { return }
        // Do not scan huge unwrapped lines (e.g. embedded images) on every key.
        let long = range.length > 8192
        let line = text.substring(with: long ? NSRange(location: range.location, length: 128) : range)
            .trimmingCharacters(in: .newlines)
        if let h = Writer.headingRE.first(line) {
            level = h.range(at: 1).length
        } else if let m = Format.marker.first(line) {
            if m.range(at: 5).location != NSNotFound {
                active.insert("task")
            } else if m.range(at: 2).location != NSNotFound {
                active.insert("ol")
            } else if m.range(at: 4).location != NSNotFound {
                active.insert("ul")
            } else if m.range(at: 6).location != NSNotFound {
                active.insert("quote")
            }
        }
        guard !long, selection.end <= range.end else { return }
        let local = selection.shifted(-range.location)
        func owns(_ span: NSRange) -> Bool {
            span.location <= local.location && local.end <= span.end
        }
        if line.contains("]("), let match = InlineLink.pattern.all(line).first(where: { owns($0.range) }) {
            active.insert("link")
            if owns(match.range(at: 2)) { return }
        }
        for (token, expression) in Writer.marks where line.contains(token) {
            guard let match = expression.all(line).first(where: { owns($0.range(at: 1)) || local == $0.range }) else {
                continue
            }
            let ids: [String]
            switch token {
            case "`": ids = ["inline"]
            case "***", "___": ids = ["bold", "italic"]
            case "**", "__": ids = ["bold"]
            case "~~": ids = ["strike"]
            default: ids = ["italic"]
            }
            for id in ids where spans[id] == nil {
                active.insert(id)
                spans[id] = match.range.shifted(range.location)
            }
            if token == "`" { break }
        }
    }

    /// Remove just the requested pair of delimiters, including when the text
    /// has both bold and italic. Keep the caret or selection on the same text.
    func removing(_ tag: String, in text: NSString, selection: NSRange) -> Edit? {
        guard let span = spans[tag] else { return nil }
        let width = tag == "bold" || tag == "strike" ? 2 : 1
        let inner = NSRange(location: span.location + width, length: span.length - 2 * width)
        // Keep adjacent words styled when only a portion of a marked phrase was selected.
        let token = text.substring(with: NSRange(location: span.location, length: width))
        let body = text.substring(with: inner)
        if selection.length > 0, selection.location >= inner.location, selection.end <= inner.end,
            selection != inner, !body.hasPrefix("*"), !body.hasPrefix("_")
        {
            func wrap(_ range: NSRange) -> String {
                if range.length == 0 { return "" }
                let raw = text.substring(with: range)
                let word = raw.trimmingCharacters(in: .whitespaces)
                if word.isEmpty { return raw }
                return (raw as NSString).replacingCharacters(
                    in: (raw as NSString).range(of: word), with: token + word + token)
            }
            let left = wrap(NSRange(location: inner.location, length: selection.location - inner.location))
            let right = wrap(NSRange(location: selection.end, length: inner.end - selection.end))
            return Edit(
                span, left + text.substring(with: selection) + right,
                NSRange(location: span.location + left.utf16.count, length: selection.length))
        }
        let restored = NSIntersectionRange(inner, selection)
        let result =
            selection.length == 0
            ? NSRange(location: max(span.location, selection.location - width), length: 0)
            : restored.shifted(-width)
        return Edit(span, body, result)
    }
}
