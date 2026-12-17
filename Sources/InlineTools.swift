import AppKit

enum Syntax {
    static let rules: [(NSRegularExpression, NSColor)] = [
        (
            NSRegularExpression(
                #"(?i)\b(if|else|var|let|func|class|enum|struct|return|import|from|def|for|in|async|await|function|const|while|switch|case|break|print|true|false|null|nil|select|where|as|order|by|and|or|join|try|except|throw|public|private|export|type|new|guard|do|catch)\b"#
            ), Ink.color(0x7e3fba, 0xd5abff)
        ),
        (NSRegularExpression(#"\b\d+(\.\d+)?\b"#), Ink.accent),
        (NSRegularExpression(#""(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'"#), Ink.mono),
        (NSRegularExpression(#"(?m)(?:^|\s)(?://|#|--)[^\n\u2028]*"#), Ink.dim),
    ]
    static func color(_ text: String, in output: NSMutableAttributedString, start: Int) {
        guard text.utf16.count < 80000 else { return }
        for (re, ink) in rules {
            for m in re.all(text) { output.addAttribute(.foregroundColor, value: ink, range: m.range.shifted(start)) }
        }
    }
    static let fences = NSRegularExpression(#"(?m)^ {0,3}(\x60{3,}|~{3,})([^\n]*)"#)
    static func block(_ text: NSString, at pos: Int) -> (String, NSRange)? {
        guard let span = fencedRanges(text, at: pos) else { return nil }
        return (text.substring(with: span.content), span.language)
    }
    static func fencedRanges(_ text: NSString, at pos: Int) -> (outer: NSRange, content: NSRange, language: NSRange)? {
        var begin: (NSRange, String, NSRange)?
        for m in fences.all(text as String) {
            let delimiter = text.substring(with: m.range(at: 1))
            if let (r, open, language) = begin {
                guard delimiter.hasPrefix(open), text.substring(with: m.range(at: 2)).trimmed.isEmpty else { continue }
                if pos >= r.location && pos <= m.range.end {
                    return (
                        NSRange(location: r.location, length: m.range.end - r.location),
                        NSRange(location: r.end, length: max(0, m.range.location - r.end)), language
                    )
                }
                begin = nil
            } else {
                begin = (text.lineRange(for: m.range), delimiter, m.range(at: 2))
            }
        }
        return nil
    }
}

struct InlineLink {
    static let pattern = NSRegularExpression(#"(?<!!)\[([^\]\n]*)\]\(([^)\n]+)\)"#)
    let range: NSRange, label: String, target: String
    init(_ raw: NSString, _ selection: NSRange) {
        let line = raw.lineRange(for: selection)
        let relative = selection.location - line.location
        if let m = Self.pattern.all(raw.substring(with: line)).first(where: {
            $0.range.location <= relative && relative + selection.length <= $0.range.end
        }) {
            range = m.range.shifted(line.location)
            label = raw.substring(with: m.range(at: 1).shifted(line.location))
            target = raw.substring(with: m.range(at: 2).shifted(line.location))
        } else {
            range = selection
            label = raw.substring(with: selection)
            target = "https://"
        }
    }
}
extension Desk {
    func linkPanel() {
        guard let window = window, canvas.mode != .read, !canvas.editor.hasMarkedText() else { return }
        let e = canvas.editor
        let original = e.string
        let link = InlineLink(original as NSString, e.selectedRange())
        let s = Sheet("编辑链接", 466, 220)
        s.caption("文字", 24, 64, 60)
        s.caption("地址", 24, 109, 60)
        let title = s.put(NSTextField(string: link.label), 85, 59, 353)
        let url = s.put(NSTextField(string: link.target), 85, 104, 353)
        url.placeholderString = "https:// 或 #章节标题"
        s.first = title.stringValue.isEmpty ? title : url
        s.cancel()
        s.button("应用", 355, key: "\r") { [weak s, weak e] in
            guard let e = e, e.string == original, !e.hasMarkedText() else { return }
            let target = url.stringValue.trimmed.replacingOccurrences(of: " ", with: "%20").replacingOccurrences(
                of: ")", with: "%29"
            ).replacingOccurrences(of: "(", with: "%28")
            let label = title.stringValue.isEmpty ? target : title.stringValue
            if label.contains("]") || label.contains("\n") || target.contains("\n") {
                NSSound.beep()
                return
            }
            s?.close()
            e.performEdit(Edit(link.range, target.isEmpty ? label : "[\(label)](\(target))"))
        }
        s.show(window)
    }
    @objc func copyCode(_ sender: Any?) {
        let e = canvas.editor
        if let (text, _) = Syntax.block(e.string as NSString, at: e.selectedRange().location) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        } else {
            Manuscript.info("请将光标放在代码块中", "支持以三个反引号或波浪号包围的代码块。")
        }
    }
    @objc func codeLanguage(_ sender: NSMenuItem) {
        let e = canvas.editor
        guard let lang = sender.representedObject as? String,
            let (_, r) = Syntax.block(e.string as NSString, at: e.selectedRange().location),
            !e.hasMarkedText()
        else {
            NSSound.beep()
            return
        }
        e.performEdit(Edit(r, lang))
    }
    func installBar() {
        let v = canvas.selectionBar
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(srgbRed: 0.16, green: 0.18, blue: 0.22, alpha: 0.98).cgColor
        v.layer?.cornerRadius = 8
        v.isHidden = true
        canvas.addSubview(v)
        let buttons = [
            ("bold", "bold", "加粗"), ("italic", "italic", "斜体"), ("link", "link", "链接"), ("checklist", "task", "任务"),
            ("doc.on.doc", "copy", "复制富文本"), ("sparkles", "assist", "写作助手"),
        ]
        for (i, info) in buttons.enumerated() {
            let b = Action("") { [weak self] in
                guard let self = self else { return }
                switch info.1 {
                case "link": self.linkPanel()
                case "copy":
                    let m = NSMenuItem()
                    m.tag = ClipForm.rich.rawValue
                    self.copyAs(m)
                case "assist": self.canvas.presentAssistant?()
                default: self.canvas.format(info.1)
                }
            }
            b.image = NSImage(systemSymbolName: info.0, accessibilityDescription: info.2)
            b.imagePosition = .imageOnly
            b.toolTip = info.2
            b.isBordered = false
            b.contentTintColor = .white
            b.frame = NSRect(x: 5 + 33 * i, y: 3, width: 32, height: 28)
            v.addSubview(b)
        }
    }
}
extension Canvas {
    func updateBar() {
        let r = editor.selectedRange()
        selectionBar.isHidden = true
        guard mode != .read, Prefs.get("floating", true), !zen, !editor.hasMarkedText(), r.length > 0,
            let win = window, win.attachedSheet == nil, win.firstResponder === editor
        else { return }
        let rect = convert(win.convertFromScreen(editor.firstRect(forCharacterRange: r, actualRange: nil)), from: nil)
        let space = writeScroll.frame
        guard space.intersects(rect) else { return }
        let x = max(space.minX + 6, min(space.maxX - 214, rect.midX - 104))
        let y = rect.minY - 42 > space.minY ? rect.minY - 42 : rect.maxY + 6
        if y + 34 > space.maxY { return }
        selectionBar.frame = NSRect(x: x, y: y, width: 208, height: 34)
        selectionBar.isHidden = false
    }
}
extension Menus {
    static func codeOptions(_ menu: NSMenu) {
        menu.add("复制当前代码块", #selector(Desk.copyCode(_:)))
        let sub = menu.sub("代码块语言")
        for name in [
            "纯文本", "Swift", "Python", "JavaScript", "TypeScript", "JSON", "SQL", "HTML", "CSS", "Bash", "Go", "Rust",
            "Java", "C++",
        ] {
            sub.add(name, #selector(Desk.codeLanguage(_:))).representedObject = name == "纯文本" ? "" : name.lowercased()
        }
    }
}
