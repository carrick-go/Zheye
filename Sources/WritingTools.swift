import AppKit

enum WritingOption: String, CaseIterable {
    case focus, typewriter, punctuation, markdown
    var title: String {
        switch self {
        case .focus: return "专注模式"
        case .typewriter: return "打字机模式"
        case .punctuation: return "括号和引号自动配对"
        case .markdown: return "Markdown 符号自动配对"
        }
    }
    var enabled: Bool {
        get {
            #if SELFTEST
                return Self.testValues[self] ?? (self == .punctuation)
            #else
                return UserDefaults.standard.object(forKey: "writing." + rawValue) as? Bool ?? (self == .punctuation)
            #endif
        }
        nonmutating set {
            #if SELFTEST
                Self.testValues[self] = newValue
            #else
                UserDefaults.standard.set(newValue, forKey: "writing." + rawValue)
            #endif
            NotificationCenter.default.post(name: .writingChanged, object: nil)
        }
    }
    #if SELFTEST
        private static var testValues = [WritingOption: Bool]()
    #endif
}
extension Notification.Name {
    static let writingChanged = Notification.Name("local.chale.Zheye.writing-options")
    static let libraryFolderChanged = Notification.Name("local.chale.Zheye.folder-change")
}

enum Pairing {
    static let punctuation: [String: String] = [
        "(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'", "（": "）", "【": "】", "〔": "〕", "「": "」", "『": "』",
        "《": "》", "〈": "〉", "“": "”", "‘": "’", "〖": "〗",
    ]
    static let markdown: Set<String> = ["*", "_", "`", "~"]
    static func match(_ key: String) -> String? {
        if WritingOption.punctuation.enabled, let closing = punctuation[key] { return closing }
        if WritingOption.markdown.enabled, markdown.contains(key) { return key }
        return nil
    }
    static func isEnd(_ key: String) -> Bool {
        (WritingOption.punctuation.enabled && punctuation.values.contains(key))
            || (WritingOption.markdown.enabled && markdown.contains(key))
    }
    static func letter(_ c: unichar) -> Bool {
        (65...90).contains(c) || (97...122).contains(c) || (48...57).contains(c)
    }
}

extension Writer {
    // Use TextKit's visual fragments, including the empty line after a final Return.
    private func lineRect(at offset: Int) -> NSRect {
        let pos = min(offset, (string as NSString).length)
        let origin = textContainerOrigin
        let fallback = NSRect(x: origin.x, y: origin.y, width: bounds.width, height: pointSize * 1.5)
        guard let lm = layoutManager, let tc = textContainer else { return fallback }
        lm.ensureLayout(forCharacterRange: NSRange(location: pos, length: 0))
        if pos == (string as NSString).length {
            lm.ensureLayout(for: tc)
            if lm.extraLineFragmentRect.height > 0 {
                return lm.extraLineFragmentRect.offsetBy(dx: origin.x, dy: origin.y)
            }
        }
        guard lm.numberOfGlyphs > 0 else { return fallback }
        let glyph = lm.glyphIndexForCharacter(at: min(pos, max(0, (string as NSString).length - 1)))
        guard glyph < lm.numberOfGlyphs else { return fallback }
        return lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).offsetBy(dx: origin.x, dy: origin.y)
    }
    var lineForCaret: NSRect {
        let selection = selectedRange()
        if hasMarkedText() {
            let mark = markedRange()
            if mark.location != NSNotFound {
                // Some input methods select their candidate instead of leaving a
                // zero-length insertion point. Follow its active end.
                let location = selection.location == NSNotFound ? mark.end : selection.end
                return lineRect(at: max(mark.location, min(location, mark.end)))
            }
        }
        return lineRect(at: selection.location)
    }
    var focusBand: NSRect? {
        guard focusMode, !string.isEmpty else { return nil }
        if Prefs.get("paragraph", false), selectedRange().length == 0 || hasMarkedText() {
            let raw = string as NSString
            let r = raw.paragraphRange(for: NSRange(location: min(raw.length, selectedRange().location), length: 0))
            return lineForCaret.union(lineRect(at: r.location)).union(lineRect(at: max(r.location, r.end - 1)))
        }
        if hasMarkedText() {
            let mark = markedRange()
            var band = lineForCaret
            if mark.location != NSNotFound && mark.length > 0 {
                // The entire provisional word stays legible across a soft wrap.
                band = band.union(lineRect(at: mark.location)).union(lineRect(at: mark.end - 1))
            }
            return band
        }
        return selectedRange().length == 0 ? lineForCaret : nil
    }
    func drawFocus(_ dirty: NSRect) {
        guard let r = focusBand else { return }
        Ink.page.withAlphaComponent([0.4, 0.6, 0.74, 0.86][Prefs.get("dim", 2)]).setFill()
        if dirty.minY < r.minY {
            NSRect(x: dirty.minX, y: dirty.minY, width: dirty.width, height: min(dirty.maxY, r.minY) - dirty.minY)
                .fill()
        }
        if dirty.maxY > r.maxY {
            NSRect(
                x: dirty.minX, y: max(dirty.minY, r.maxY), width: dirty.width,
                height: dirty.maxY - max(r.maxY, dirty.minY)
            ).fill()
        }
    }
    func pair(_ key: String, replacement: NSRange) -> Bool {
        guard !hasMarkedText(), !pasting, isEditable, selectedRanges.count == 1, key.utf16.count == 1 else {
            return false
        }
        let raw = string as NSString
        let sel = selectedRange()
        if replacement.location != NSNotFound && replacement != sel { return false }
        guard sel.end <= raw.length else { return false }
        let before = sel.location > 0 ? raw.character(at: sel.location - 1) : 0
        let after = sel.end < raw.length ? raw.character(at: sel.end) : 0
        let sameLeft = key.utf16.first == before
        let sameRight = key.utf16.first == after
        if sel.length == 0 && before == 92 { return false }
        if sel.length == 0 && key == " " && before == 42 && after == 42 && WritingOption.markdown.enabled {
            let line = raw.lineRange(for: sel)
            let prefix = raw.substring(with: NSRange(location: line.location, length: sel.location - line.location))
            if prefix.trimmingCharacters(in: .whitespaces) == "*" {
                performEdit(Edit(NSRange(location: sel.location, length: 1), " "))
                return true
            }
        }
        let sym = Pairing.markdown.contains(key)
        // In **|** a second opener grows the pair. After **word*|* the next key skips the closing marker.
        var insideEmptyPair = false
        if sym && sameLeft && sameRight && sel.length == 0 {
            var start = sel.location
            while start > 0 && raw.character(at: start - 1) == before { start -= 1 }
            let line = raw.lineRange(for: sel)
            let prefix = raw.substring(with: NSRange(location: line.location, length: start - line.location))
            // Earlier matched spans on this line should not affect the new pair.
            let runs = prefix.components(separatedBy: key + key).count - 1
            insideEmptyPair = runs.isMultiple(of: 2) || prefix.last?.isWhitespace == true
        }
        if sel.length == 0 && sameRight && Pairing.isEnd(key) && !insideEmptyPair {
            setSelectedRange(NSRange(location: sel.end + 1, length: 0))
            return true
        }
        guard let close = Pairing.match(key) else { return false }
        if sel.length == 0 {
            if (key == "'" || key == "_" || key == "’") && Pairing.letter(before) { return false }
            if key == close && !sameRight && (Pairing.letter(after) || (key == "'" && before == 39)) { return false }
            if key == "`" && sameLeft && sameRight && sel.location >= 2 && raw.character(at: sel.location - 2) == 96
                && sel.end + 1 < raw.length && raw.character(at: sel.end + 1) == 96
            {
                performEdit(
                    Edit(
                        NSRange(location: sel.location - 2, length: 4), "```\n\n```",
                        NSRange(location: sel.location + 2, length: 0)))
                return true
            }
        }
        breakUndoCoalescing()
        performEdit(Edit(sel, key + raw.substring(with: sel) + close, sel.shifted(1)))
        breakUndoCoalescing()
        return true
    }
    func erasePair() -> Bool {
        let sel = selectedRange()
        let raw = string as NSString
        guard !hasMarkedText(), isEditable, selectedRanges.count == 1, sel.length == 0, sel.location > 0,
            sel.location < raw.length,
            let close = Pairing.match(raw.substring(with: NSRange(location: sel.location - 1, length: 1))),
            close == raw.substring(with: NSRange(location: sel.location, length: 1))
        else { return false }
        performEdit(Edit(NSRange(location: sel.location - 1, length: 2), ""))
        return true
    }
}

struct TextMetrics {
    let words: Int, lines: Int, characters: Int, compact: Int, minutes: Int
    init(_ text: String) {
        words = Format.bodyCount(text)
        let s = text as NSString
        var index = 0
        var lineCount = text.isEmpty ? 0 : 1
        while index < s.length {
            var end = 0
            var stop = 0
            s.getLineStart(nil, end: &end, contentsEnd: &stop, for: NSRange(location: index, length: 0))
            if end > stop { lineCount += 1 }
            if end <= index { break }
            index = end
        }
        lines = lineCount
        characters = text.count
        compact = text.lazy.filter { !$0.isWhitespace }.count
        minutes = (words + 399) / 400
    }
    var values: [Int] { [minutes, words, lines, characters, compact] }
}

final class MetricLabel: NSTextField {
    var pressed: (() -> Void)?
    override func mouseDown(with event: NSEvent) { pressed?() }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
    override func accessibilityPerformPress() -> Bool {
        pressed?()
        return true
    }
}

final class StatisticsPanel: NSViewController, NSPopoverDelegate {
    let popover = NSPopover()
    var documents = [NSTextField](), selection = [NSTextField]()
    override func loadView() {
        let area = FlatView(frame: NSRect(x: 0, y: 0, width: 307, height: 248))
        area.fill = Ink.page
        view = area
        func label(
            _ text: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ font: NSFont, _ color: NSColor,
            _ right: Bool = false
        ) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.frame = NSRect(x: x, y: y, width: w, height: 23)
            field.font = font
            field.textColor = color
            field.alignment = right ? .right : .left
            area.addSubview(field)
            return field
        }
        _ = label("文档统计", 18, 17, 106, Ink.font(15, .semibold), Ink.title)
        _ = label("全文", 110, 19, 83, Ink.font(12), Ink.muted, true)
        _ = label("选中内容", 197, 19, 92, Ink.font(12), Ink.accent, true)
        for (idx, title) in ["阅读时间", "字数", "行数", "字符数", "不含空白"].enumerated() {
            let y = CGFloat(idx) * 31 + 54
            _ = label(title, 18, y, 95, Ink.font(13), Ink.muted)
            let f = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            documents.append(label("0", 112, y, 81, f, Ink.text, true))
            selection.append(label("—", 197, y, 92, f, Ink.accent, true))
        }
        _ = label("中日韩文字按字、英文按词，约 400 字／分钟", 18, 214, 279, Ink.font(11), Ink.dim)
    }
    func refresh(_ full: String, _ selected: String?) {
        _ = view
        let a = TextMetrics(full).values
        let b = selected.map { TextMetrics($0).values }
        for i in documents.indices {
            let suffix = i == 0 ? " 分钟" : ""
            documents[i].stringValue = a[i].formatted() + suffix
            selection[i].stringValue = b.map { $0[i].formatted() + suffix } ?? "—"
        }
    }
    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }
    func toggle(from anchor: NSView) {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        popover.delegate = self
        popover.contentViewController = self
        popover.behavior = .transient
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
    }
}
