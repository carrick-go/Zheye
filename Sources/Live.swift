import AppKit

extension NSAttributedString.Key {
    fileprivate static let cols = Self("cn.zheye.cols")
    fileprivate static let decoration = Self("cn.zheye.decoration")
    fileprivate static let fence = Self("cn.zheye.fence")
    fileprivate static let target = Self("cn.zheye.target")
}

// Keep the original UTF-16 buffer as the single source of truth. Only attributes change.
final class Writer: NSTextView, NSTextStorageDelegate {
    var pointSize: CGFloat = 17
    var sourceMode = false
    var focusMode = false
    var pasting = false
    enum InputLayoutChange { case composition, lineBreak }
    var onInputLayout: ((InputLayoutChange) -> Void)?
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        onInputLayout?(.composition)
    }
    override func unmarkText() {
        let composing = hasMarkedText()
        super.unmarkText()
        if composing { onInputLayout?(.composition) }
    }
    override func insertText(_ string: Any, replacementRange: NSRange) {
        if let key = (string as? String) ?? (string as? NSAttributedString)?.string,
            pair(key, replacement: replacementRange)
        {
            return
        }
        super.insertText(string, replacementRange: replacementRange)
    }
    override func cancelOperation(_ sender: Any?) {
        if !hasMarkedText(), let desk = window?.windowController as? Desk, desk.canvas.zen {
            desk.immerse(nil)
        } else {
            super.cancelOperation(sender)
        }
    }
    override func deleteBackward(_ sender: Any?) {
        if !erasePair() { super.deleteBackward(sender) }
    }
    var onLink: ((String) -> Void)?
    var mediaFile: URL?
    var pastePicture: ((Data) -> Void)?
    private var painting = false
    private var previous: NSRange?
    private var changed: NSRange?
    private(set) var replacedCharacter: Int?
    private var mustRefresh = false
    static let headingRE = NSRegularExpression(#"^ {0,3}(#{1,6})[ \t]+"#)
    private static let fenceRE = NSRegularExpression(#"^ {0,3}(`{3,}|~{3,})"#)
    private static let ruleRE = NSRegularExpression(#"^ {0,3}(?:(?:\*[ \t]*){3,}|(?:-[ \t]*){3,}|(?:_[ \t]*){3,})$"#)
    private static let linkRE = NSRegularExpression(#"(!?\[)([^\]]+)(\]\([^\n)]*\))"#)
    static let marks: [(String, NSRegularExpression)] = [
        ("`", NSRegularExpression(#"(?<![\\`])`([^`\n]+)`"#)),
        ("***", NSRegularExpression(#"(?<![\\*])\*\*\*([^*\n]+)\*\*\*(?!\*)"#)),
        ("___", NSRegularExpression(#"(?<![\\\w])___([^_\n]+)___(?!\w)"#)),
        ("**", NSRegularExpression(#"(?<!\\)\*\*([^*\n]+)\*\*"#)),
        ("__", NSRegularExpression(#"(?<![\\\w])__([^_\n]+)__(?!\w)"#)),
        ("~~", NSRegularExpression(#"(?<!\\)~~([^~\n]+)~~"#)),
        ("*", NSRegularExpression(#"(?<![\\*])\*([^* \t\n][^*\n]*?)\*(?!\*)"#)),
        ("_", NSRegularExpression(#"(?<![\w\\])_([^_ \n][^_\n]*?)_(?!\w)"#)),
    ]
    private var base: Attributes {
        [
            .font: sourceMode
                ? NSFont.monospacedSystemFont(ofSize: pointSize * 0.91, weight: .regular) : Ink.bodyFont(pointSize),
            .foregroundColor: Ink.text, .paragraphStyle: Ink.para(pointSize),
        ]
    }
    private var active: NSRange {
        let text = string as NSString
        let sel = selectedRange()
        return text.lineRange(for: NSRange(location: min(sel.location, text.length), length: 0))
    }
    func inFencedCode(at i: Int) -> Bool {
        guard !sourceMode, let storage = textStorage, i >= 0, i <= storage.length, storage.length > 0 else {
            return false
        }
        return storage.attribute(.fence, at: min(storage.length - 1, i), effectiveRange: nil) != nil
    }
    func configure() {
        isRichText = false
        importsGraphics = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isAutomaticTextCompletionEnabled = false
        isGrammarCheckingEnabled = false
        allowsUndo = true
        insertionPointColor = Ink.accent
        textStorage?.delegate = self
        typingAttributes = base
    }
    func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange, changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters), !painting else { return }
        replacedCharacter = delta == 0 && editedRange.length == 1 ? editedRange.location : nil
        // The input method may replace the same provisional syllable several times
        // before committing it. Keep pending edits in the latest UTF-16 coordinates.
        if let pending = changed {
            let start = min(pending.location, editedRange.location)
            let end = max(editedRange.end, pending.end + delta)
            changed = NSRange(location: start, length: end - start)
        } else {
            changed = editedRange
        }
    }
    func updateStyles(all: Bool = false) {
        guard !painting, let storage = textStorage else { return }
        if hasMarkedText() {
            // Defer formatting until the IME releases the marked text. An ordinary
            // composition does not require resetting the fonts of unrelated lines.
            mustRefresh = mustRefresh || all
            return
        }
        let s = storage.mutableString
        let current = active
        let full = all || mustRefresh || previous == nil
        if !full && changed == nil && (previous == current || sourceMode) { return }
        painting = true
        defer { painting = false }
        let old = previous
        let edit = changed
        previous = current
        changed = nil
        mustRefresh = false
        if s.length == 0 {
            typingAttributes = base
            needsDisplay = true
            return
        }
        var repainted = [NSRange]()
        storage.beginEditing()
        if sourceMode {
            if full {
                repainted.append(NSRange(location: 0, length: s.length))
            } else if let edited = edit, edited.end <= s.length {
                repainted.append(s.lineRange(for: edited))
            }
            for range in repainted { storage.setAttributes(base, range: range) }
        } else {
            let gapStyle = Ink.para(pointSize)
            gapStyle.minimumLineHeight = pointSize * [0.4, 0.74, 1][Prefs.get("spacing", 1)]
            gapStyle.lineSpacing = 1
            let gap: Attributes = [
                .font: Ink.font(pointSize * 0.48), .paragraphStyle: gapStyle, .foregroundColor: Ink.text,
            ]
            func repaint(_ range: NSRange, propagate: Bool) {
                guard range.location < s.length else { return }
                var i = range.location
                var fence = i > 0 ? storage.attribute(.fence, at: i - 1, effectiveRange: nil) as? String : nil
                while i < s.length {
                    var end = 0
                    var contentEnd = 0
                    s.getLineStart(nil, end: &end, contentsEnd: &contentEnd, for: NSRange(location: i, length: 0))
                    if end <= i { break }
                    let r = NSRange(location: i, length: end - i)
                    let oldFence =
                        propagate ? storage.attribute(.fence, at: end - 1, effectiveRange: nil) as? String : nil
                    if contentEnd == i && i != current.location && fence == nil {
                        storage.setAttributes(gap, range: r)
                    } else {
                        let line = s.substring(with: NSRange(location: i, length: contentEnd - i))
                        paintLine(line, range: r, active: i == current.location, storage: storage, fence: &fence)
                    }
                    i = end
                    if i >= range.end && (!propagate || oldFence == fence) { break }
                }
                repainted.append(NSRange(location: range.location, length: i - range.location))
            }
            if full {
                repaint(NSRange(location: 0, length: s.length), propagate: false)
            } else {
                var dirty = current
                if let edit = edit, edit.end <= s.length {
                    dirty = NSUnionRange(dirty, s.lineRange(for: edit))
                    if edit.location > 0 {
                        let left = s.lineRange(for: NSRange(location: edit.location - 1, length: 0))
                        dirty = NSUnionRange(dirty, left)
                    }
                    if dirty.end < s.length {
                        dirty = NSUnionRange(dirty, s.lineRange(for: NSRange(location: dirty.end, length: 0)))
                    }
                }
                if let old = old, old.location < s.length, old.location != current.location {
                    repaint(s.lineRange(for: NSRange(location: old.location, length: 0)), propagate: false)
                }
                repaint(dirty, propagate: edit != nil)
            }
        }
        // During IME commits AppKit may defer font substitution. Resolve *every*
        // restyled range in the same transaction before TextKit requests any glyphs.
        for range in repainted where range.length > 0 { storage.fixFontAttribute(in: range) }
        storage.endEditing()
        typingAttributes = base
        needsDisplay = true
    }
    private static let separatorRE = NSRegularExpression(#"^:?-+:?$"#)
    // Use the original separators as spacing. Clicking a row reveals its exact Markdown.
    private func alignRow(_ line: String, _ range: NSRange, _ storage: NSTextStorage) -> Bool {
        guard let width = textContainer?.containerSize.width, width >= 300,
            line.hasPrefix("|"), line.hasSuffix("|"), !line.contains("\\|"),
            !line.contains("`"), !line.contains("**"), !line.contains("](")
        else { return false }
        let cells = line.dropFirst().dropLast().components(separatedBy: "|")
        guard cells.count >= 2, cells.count <= 8 else { return false }
        let size = pointSize * 0.93
        let step = floor((width - 4) / CGFloat(cells.count))
        let p = Ink.para(size)
        p.minimumLineHeight = pointSize * 1.8
        p.firstLineHeadIndent = 9
        let isRule = cells.allSatisfy { Self.separatorRE.first($0.trimmingCharacters(in: .whitespaces)) != nil }
        if isRule {
            p.minimumLineHeight = 2
            p.lineSpacing = 0
            storage.setAttributes(
                [.font: Ink.font(1), .foregroundColor: NSColor.clear, .paragraphStyle: p, .decoration: "tableRule"],
                range: range)
            return true
        }
        let raw = storage.mutableString
        var header = false
        if range.end < raw.length {
            let next = raw.lineRange(for: NSRange(location: range.end, length: 0))
            let value = raw.substring(with: next).trimmingCharacters(in: .whitespacesAndNewlines)
            header =
                value.hasPrefix("|") && value.hasSuffix("|")
                && value.dropFirst().dropLast().components(separatedBy: "|").allSatisfy {
                    Self.separatorRE.first($0.trimmingCharacters(in: .whitespaces)) != nil
                }
        }
        let f = Ink.font(size, header ? .semibold : .regular)
        let widths = cells.map { ($0 as NSString).size(withAttributes: [.font: f]).width }
        guard widths.allSatisfy({ $0 <= step - 24 }) else { return false }
        storage.setAttributes(
            [
                .font: f, .foregroundColor: Ink.text, .paragraphStyle: p,
                .decoration: header ? "tableHead" : "tableRow", .cols: cells.count,
            ], range: range)
        var i = range.location
        storage.addAttributes(
            [.font: Ink.font(1), .foregroundColor: NSColor.clear], range: NSRange(location: i, length: 1))
        for (index, part) in cells.enumerated() {
            i += (part as NSString).length + 1
            let kern = index == cells.count - 1 ? 0 : step - widths[index] - 0.25
            storage.addAttributes(
                [.font: Ink.font(1), .foregroundColor: NSColor.clear, .kern: kern],
                range: NSRange(location: i, length: 1))
        }
        return true
    }
    private func paintLine(
        _ line: String, range r: NSRange, active: Bool, storage: NSTextStorage, fence: inout String?
    ) {
        let raw = line as NSString
        let p = Ink.para(pointSize)
        var font = Ink.bodyFont(pointSize)
        var color = Ink.text
        var deco: String?
        var hide: NSRange?
        var code = false
        var done = false
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if line.contains("```") || line.contains("~~~"), let m = Self.fenceRE.first(line) {
            let delimiter = raw.substring(with: m.range(at: 1))
            if let f = fence {
                if delimiter.hasPrefix(f) && trimmed == delimiter { fence = nil }
            } else {
                fence = delimiter
            }
            code = true
            color = Ink.dim
        }
        if fence != nil || code {
            code = true
            deco = "code"
            font = .monospacedSystemFont(ofSize: pointSize * 0.88, weight: .regular)
            p.firstLineHeadIndent = 14
            p.headIndent = 14
            p.tailIndent = -10
        } else if !active && line.hasPrefix("![") && paintPicture(line, r, storage) {
            return
        } else if let m = Self.headingRE.first(line) {
            font = Ink.heading(m.range(at: 1).length, pointSize)
            color = Ink.title
            p.minimumLineHeight = font.pointSize * 1.36
            p.paragraphSpacingBefore = r.location == 0 ? 0 : 4
            p.paragraphSpacing = 3
            hide = m.range
        } else if raw.length > 2, Self.ruleRE.first(line) != nil {
            if !active {
                deco = "hr"
                hide = NSRange(location: 0, length: raw.length)
            }
            color = Ink.dim
        } else if let m = Format.marker.first(line) {
            let marker = NSRange(location: m.range(at: 1).end, length: m.range(at: 8).location - m.range(at: 1).end)
            let indent = CGFloat(m.range(at: 1).length) * pointSize * 0.31
            if m.range(at: 6).location != NSNotFound {
                deco = "quote"
                color = Ink.muted
                hide = marker
                p.firstLineHeadIndent = 16
                p.headIndent = 16
            } else if m.range(at: 5).location != NSNotFound {
                done = raw.substring(with: m.range(at: 5)) != " "
                deco = done ? "done" : "task"
                hide = marker
                p.firstLineHeadIndent = 25
                p.headIndent = 25 + indent
                if done { color = Ink.dim }
            } else if m.range(at: 4).location != NSNotFound {
                if !active {
                    deco = "bullet"
                    p.firstLineHeadIndent = 21
                }
                hide = marker
                p.headIndent = 21 + indent
            } else {
                p.headIndent = pointSize * 1.35 + indent
            }
        } else if trimmed.hasPrefix("|") && trimmed.dropFirst().contains("|") {
            font = .monospacedSystemFont(ofSize: pointSize * 0.9, weight: .regular)
            if !active && alignRow(line, r, storage) { return }
            deco = "table"
        } else if line.isEmpty && !active {
            font = Ink.font(pointSize * 0.48)
            p.minimumLineHeight = pointSize * 0.74
            p.lineSpacing = 1
        }
        var attrs: Attributes = [.font: font, .foregroundColor: color, .paragraphStyle: p]
        if let deco = deco { attrs[.decoration] = deco }
        if let f = fence { attrs[.fence] = f }
        storage.setAttributes(attrs, range: r)
        if code && !line.hasPrefix("~~~") && line.utf8.first != 96 {
            Syntax.color(line, in: storage, start: r.location)
        }
        guard raw.length > 0 && !code else { return }
        let ghost: Attributes =
            active ? [.foregroundColor: Ink.dim] : [.foregroundColor: NSColor.clear, .font: Ink.font(0.1)]
        func conceal(_ local: NSRange) { storage.addAttributes(ghost, range: local.shifted(r.location)) }
        if let hide = hide { conceal(hide) }
        if done, let h = hide, h.end < raw.length {
            storage.addAttribute(
                .strikethroughStyle, value: NSUnderlineStyle.single.rawValue,
                range: NSRange(location: h.end, length: raw.length - h.end).shifted(r.location))
        }
        var protected = [NSRange]()
        if !line.contains("](") && !line.contains("*") && !line.contains("_") && !line.contains("~")
            && !line.utf8.contains(96)
        {
            return
        }
        if line.contains("](") {
            for m in Self.linkRE.all(line) {
                let suffix = raw.substring(with: m.range(at: 3))
                let target = String(suffix.dropFirst(2).dropLast())
                storage.addAttributes(
                    [.foregroundColor: Ink.accent, .target: target], range: m.range(at: 2).shifted(r.location))
                conceal(m.range(at: 1))
                conceal(m.range(at: 3))
                protected.append(m.range(at: 3))
            }
        }
        for (token, re) in Self.marks where line.contains(token) {
            for m in re.all(line) {
                if protected.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) { continue }
                let content = m.range(at: 1).shifted(r.location)
                let n = token.count
                conceal(NSRange(location: m.range.location, length: n))
                conceal(NSRange(location: m.range.end - n, length: n))
                switch token {
                case "`":
                    protected.append(m.range)
                    storage.addAttributes(
                        [
                            .foregroundColor: Ink.mono, .backgroundColor: Ink.block,
                            .font: NSFont.monospacedSystemFont(ofSize: font.pointSize * 0.87, weight: .regular),
                        ], range: content)
                case "~~":
                    storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: content)
                case "***", "___":
                    protected.append(m.range)
                    storage.addAttributes(
                        [.font: Ink.font(font.pointSize, .bold), .foregroundColor: Ink.title, .obliqueness: 0.19],
                        range: content)
                case "**", "__":
                    storage.addAttributes(
                        [.font: Ink.font(font.pointSize, .bold), .foregroundColor: Ink.title], range: content)
                default: storage.addAttribute(.obliqueness, value: 0.19, range: content)
                }
            }
        }
    }
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard !sourceMode, let lm = layoutManager, let tc = textContainer, let store = textStorage else { return }
        let origin = textContainerOrigin
        let glyphs = lm.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: tc)
        lm.enumerateLineFragments(forGlyphRange: glyphs) { box, used, _, glyphRange, _ in
            guard glyphRange.length > 0 else { return }
            let i = lm.characterIndexForGlyph(at: glyphRange.location)
            guard i < store.length, let kind = store.attribute(.decoration, at: i, effectiveRange: nil) as? String
            else { return }
            let raw = store.mutableString
            let first = i == 0 || raw.character(at: i - 1) == 10
            let row = box.offsetBy(dx: origin.x, dy: origin.y)
            let y = round(row.midY)
            var x = row.minX
            if ["bullet", "task", "done"].contains(kind) && first {
                var k = i
                while k < raw.length && (raw.character(at: k) == 32 || raw.character(at: k) == 9) { k += 1 }
                x += CGFloat(k - i) * self.pointSize * 0.31
            }
            switch kind {
            case "picture" where first:
                (store.attribute(.illustration, at: i, effectiveRange: nil) as? Illustration)?.draw(row)
            case "quote":
                Ink.quote.setFill()
                NSBezierPath(
                    roundedRect: NSRect(x: x, y: row.minY, width: 3, height: row.height), xRadius: 1.5, yRadius: 1.5
                ).fill()
            case "tableRule":
                Ink.hairline.setFill()
                row.fill()
            case "tableHead", "tableRow":
                if kind == "tableHead" {
                    Ink.block.setFill()
                    row.fill()
                }
                Ink.hairline.setFill()
                if let cols = store.attribute(.cols, at: i, effectiveRange: nil) as? Int {
                    for column in 0...cols {
                        let start =
                            column == cols ? row.width - 1 : floor((row.width - 4) / CGFloat(cols)) * CGFloat(column)
                        NSRect(x: row.minX + start, y: row.minY, width: 0.8, height: row.height).fill()
                    }
                }
                NSRect(x: row.minX, y: row.maxY - 0.8, width: row.width, height: 0.8).fill()
                if kind == "tableHead" { NSRect(x: row.minX, y: row.minY, width: row.width, height: 0.8).fill() }
            case "code", "table":
                Ink.block.setFill()
                row.fill()
            case "hr":
                Ink.hairline.setFill()
                NSRect(x: x, y: y, width: row.width, height: 1).fill()
            case "bullet" where first:
                Ink.accent.setFill()
                NSBezierPath(ovalIn: NSRect(x: x + 5, y: y - 2.5, width: 5, height: 5)).fill()
            case "done" where first, "task" where first:
                let mark = NSBezierPath(
                    roundedRect: NSRect(x: x + 1, y: y - 7, width: 14, height: 14), xRadius: 4, yRadius: 4)
                mark.lineWidth = 1.2
                if kind == "done" {
                    Ink.accent.setFill()
                    mark.fill()
                    let check = NSBezierPath()
                    check.move(to: NSPoint(x: x + 4.5, y: y))
                    check.line(to: NSPoint(x: x + 7, y: y + 2.5))
                    check.line(to: NSPoint(x: x + 11.5, y: y - 2.5))
                    check.lineWidth = 1.65
                    check.lineCapStyle = .round
                    check.lineJoinStyle = .round
                    NSColor.white.setStroke()
                    check.stroke()
                } else {
                    Ink.dim.setStroke()
                    mark.stroke()
                }
            default: break
            }
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawFocus(dirtyRect)
        if string.isEmpty && !hasMarkedText() {
            ("开始写作…" as NSString).draw(
                at: NSPoint(x: textContainerOrigin.x + 2, y: textContainerOrigin.y + 2),
                withAttributes: [.font: Ink.font(pointSize), .foregroundColor: Ink.dim])
        }
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        if beginResize(event, local) { return }
        if event.clickCount == 2 && !sourceMode && !event.modifierFlags.contains(.option) && !hasMarkedText() {
            let pos = characterIndexForInsertion(at: point)
            let link = InlineLink(string as NSString, NSRange(location: pos, length: 0))
            if link.range.length > 0, let desk = window?.windowController as? Desk {
                setSelectedRange(NSRange(location: pos, length: 0))
                desk.linkPanel()
                return
            }
        }
        if event.clickCount == 2 && !sourceMode && !event.modifierFlags.contains(.option) && !hasMarkedText() {
            let pos = characterIndexForInsertion(at: point)
            if GridData.parse(string as NSString, at: pos) != nil, let desk = window?.windowController as? Desk {
                desk.openTable(at: pos)
                return
            }
        }
        if !act(at: local, openLink: event.modifierFlags.contains(.command)) { super.mouseDown(with: event) }
    }
    func act(at local: NSPoint, openLink: Bool) -> Bool {
        if !sourceMode, let lm = layoutManager, let tc = textContainer, let storage = textStorage, storage.length > 0 {
            let glyph = lm.glyphIndex(for: local, in: tc)
            if glyph < lm.numberOfGlyphs {
                let index = lm.characterIndexForGlyph(at: glyph)
                if index < storage.length,
                    let target = storage.attribute(.target, at: index, effectiveRange: nil) as? String, openLink
                {
                    onLink?(target)
                    return true
                }
                let raw = storage.mutableString
                let line = raw.lineRange(for: NSRange(location: min(index, raw.length), length: 0))
                if line.length > 0,
                    let type = storage.attribute(.decoration, at: line.location, effectiveRange: nil) as? String,
                    type == "task" || type == "done",
                    let m = Format.marker.first(raw.substring(with: line).trimmingCharacters(in: .newlines)),
                    m.range(at: 5).location != NSNotFound
                {
                    let top = lm.lineFragmentRect(
                        forGlyphAt: lm.glyphIndexForCharacter(at: line.location), effectiveRange: nil)
                    let x = CGFloat(m.range(at: 1).length) * pointSize * 0.31
                    if abs(local.y - top.midY) < 11 && local.x >= x - 3 && local.x <= x + 20 {
                        performEdit(
                            Edit(m.range(at: 5).shifted(line.location), type == "done" ? " " : "x", selectedRange()),
                            scroll: false)
                        return true
                    }
                }
            }
        }
        return false
    }
    func performEdit(_ op: Edit, scroll: Bool = true) {
        guard isEditable, op.range.end <= (string as NSString).length,
            shouldChangeText(in: op.range, replacementString: op.value)
        else { return }
        textStorage?.replaceCharacters(in: op.range, with: op.value)
        setSelectedRange(op.selection)
        didChangeText()
        if scroll { scrollRangeToVisible(op.selection) }
    }
    override func insertNewline(_ sender: Any?) {
        defer { onInputLayout?(.lineBreak) }
        let sel = selectedRange()
        if !hasMarkedText(), let storage = textStorage,
            sel.location == 0 || storage.attribute(.fence, at: sel.location - 1, effectiveRange: nil) == nil,
            let op = Format.newline(storage.mutableString, sel)
        {
            performEdit(op)
            return
        }
        super.insertNewline(sender)
    }
    override func paste(_ sender: Any?) {
        pasting = true
        defer { pasting = false }
        if let insert = pastePicture, !hasMarkedText(), let data = Pictures.from(.general) {
            insert(data)
        } else if let s = NSPasteboard.general.string(forType: .string) {
            insertText(
                s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"),
                replacementRange: selectedRange())
        } else {
            super.paste(sender)
        }
    }
}
