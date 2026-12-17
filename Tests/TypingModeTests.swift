import AppKit

enum TypingModeTests {
    static let check = SelfTests.check
    static func run() throws {
        let doc = try NSDocumentController.shared.openUntitledDocumentAndDisplay(false) as! Note
        if doc.windowControllers.isEmpty { doc.makeWindowControllers() }
        let desk = doc.windowControllers[0] as! Desk
        let c = desk.canvas
        let e = c.editor
        let window = desk.window!
        window.makeFirstResponder(e)
        let clip = c.writeScroll.contentView
        let automatic = NSRange(location: NSNotFound, length: 0)
        let intro = "## 写作练习\n\n窗外的天色渐渐暗了，路灯一盏一盏亮起来。\n\n沿着海岸线慢慢走。\n\n"
        let ending = "\n\n不远处停着几艘渔船，风吹过海面。\n\n今天是个适合散步的日子。"
        let savedFocus = WritingOption.focus.enabled
        let savedTypewriter = WritingOption.typewriter.enabled
        defer {
            WritingOption.focus.enabled = savedFocus
            WritingOption.typewriter.enabled = savedTypewriter
        }
        func settle() {
            var flushed = false
            DispatchQueue.main.async { flushed = true }
            let end = Date(timeIntervalSinceNow: 1)
            while !flushed && Date() < end {
                _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            }
            c.layoutSubtreeIfNeeded()
        }
        func place(_ prefix: String, _ suffix: String = "") {
            c.load(prefix + suffix, url: nil)
            c.layoutSubtreeIfNeeded()
            e.setSelectedRange(NSRange(location: prefix.utf16.count, length: 0))
            settle()
        }
        // Use the position AppKit reports to the input method, independently of
        // the editor's centering calculation. No explicit centerCaret() calls here.
        func caret(at index: Int? = nil) -> NSRect {
            let pos = NSRange(location: index ?? e.selectedRange().end, length: 0)
            let screen = e.firstRect(forCharacterRange: pos, actualRange: nil)
            return e.convert(window.convertFromScreen(screen), from: nil)
        }
        func centered() -> Bool {
            let r = caret()
            return r.height > 0 && abs(r.midY - clip.bounds.midY) < 1.5
        }
        func mark(_ text: String, _ selection: NSRange? = nil) {
            e.setMarkedText(
                text, selectedRange: selection ?? NSRange(location: text.utf16.count, length: 0),
                replacementRange: automatic)
        }
        func focused() -> Bool {
            guard let band = e.focusBand else { return false }
            let line = caret().midY
            return band.minY <= line && line <= band.maxY && band.maxY < e.frame.height
        }
        WritingOption.focus.enabled = true
        WritingOption.typewriter.enabled = false
        place(intro, ending)
        mark("p")
        settle()
        check(focused() && e.hasMarkedText(), "focus on the first pinyin keystroke without typewriter")
        mark("pin'yin", NSRange(location: 0, length: 7))
        settle()
        check(
            focused() && e.hasMarkedText() && e.selectedRange().length > 0,
            "IME-selected syllables stay in the focus band")
        e.insertText("拼音", replacementRange: automatic)
        settle()
        check(
            focused() && !e.hasMarkedText() && e.string == intro + "拼音" + ending,
            "focus survives commit without leaking pinyin")

        WritingOption.typewriter.enabled = true
        place(intro, ending)
        check(centered(), "first selection after layout is centered")
        mark("pinyin")
        settle()
        try snapshot(c, "pinyin-focus")
        check(focused() && centered(), "both modes stay active during preedit")
        e.insertText("拼音", replacementRange: automatic)
        settle()
        check(focused() && centered(), "both modes stay active after confirmation")
        try snapshot(c, "pinyin-confirmed")
        let long = String(repeating: "wang ", count: 25) + "shang"
        mark(long)
        settle()
        let first = caret(at: e.markedRange().location)
        let last = caret()
        check(
            first.midY < last.midY && (e.focusBand?.minY ?? .infinity) <= first.midY && focused() && centered(),
            "wrapped pinyin stays legible while caret stays centered")
        e.insertText("网上", replacementRange: e.markedRange())
        settle()
        check(
            centered() && focused() && e.string == intro + "拼音网上" + ending,
            "a long preedit can collapse onto one line")
        mark("tui")
        e.insertText("", replacementRange: e.markedRange())
        settle()
        check(
            centered() && focused() && !e.hasMarkedText() && e.string == intro + "拼音网上" + ending,
            "cancelling a composition preserves the surrounding text")
        var immediate = true
        var during = true
        var after = true
        for _ in 0..<10 {
            e.insertNewline(nil)
            immediate = centered() && immediate
            mark("z")
            mark("zhong'wen")
            settle()
            during = focused() && centered() && during
            e.insertText("中文", replacementRange: automatic)
            settle()
            after = focused() && centered() && after
        }
        check(immediate, "Return centers before the very next event")
        check(during && after, "ten fast newline / preedit / commit cycles stay centered")
        check(
            e.string == intro + "拼音网上" + String(repeating: "\n中文", count: 10) + ending,
            "rapid returns do not duplicate or lose text")
        place(intro + "文末")
        var empty = true
        for _ in 0..<8 {
            e.insertNewline(nil)
            settle()
            empty = centered() && empty
        }
        check(
            empty && e.string.hasSuffix(String(repeating: "\n", count: 8)),
            "consecutive trailing blank lines remain centered")
        for line in ["# 标题", "- [ ] 任务", "1. 清单", "- ", "> 引用", "```\n正文", String(repeating: "测试 📷 中文", count: 16)] {
            place(intro + line)
            e.insertNewline(nil)
            mark("hao")
            settle()
            let tracked = focused() && centered()
            e.insertText("好", replacementRange: automatic)
            settle()
            check(tracked && centered() && focused(), "newline and pinyin after \(line.prefix(8))")
        }
        WritingOption.focus.enabled = false
        c.switchMode(.source)
        place(intro + "源码")
        e.insertNewline(nil)
        mark("shu")
        settle()
        check(centered() && e.focusBand == nil, "source mode centers marked text with focus off")
        e.insertText("书", replacementRange: automatic)
        c.setSize(22)
        settle()
        check(centered(), "font size change retains centering")
        c.switchMode(.write)
        WritingOption.typewriter.enabled = false
        settle()
        check(
            e.textContainerInset.height < clip.bounds.height * 0.5 && !e.focusMode,
            "turning off both modes restores ordinary writing")

        // Compare the insertion point reported to macOS before and after a
        // round trip. Looking at just the inset misses stale scroll extents.
        func screenY() -> CGFloat { caret().midY - clip.bounds.minY }
        let row = "风从海上吹来。\n"
        let article = String(repeating: row, count: 80)
        let menu = NSMenuItem()
        menu.representedObject = WritingOption.typewriter.rawValue
        c.setSize(17)
        for (name, prefix, suffix) in [
            ("empty page", "", ""), ("first line", "首", article), ("short text", "第一行\n第二行", "后"),
            ("end of article", article + "最后", ""), ("final blank line", article, ""),
        ] {
            place(prefix, suffix)
            e.scrollRangeToVisible(e.selectedRange())
            settle()
            let originalY = screenY()
            let height = e.frame.height
            let selection = e.selectedRange()
            c.typePressed()
            settle()
            let wasCentered = centered()
            desk.toggleOption(menu)
            let immediateY = screenY()
            settle()
            check(
                wasCentered && abs(immediateY - originalY) < 1.5 && abs(screenY() - originalY) < 1.5
                    && abs(e.frame.height - height) < 1.5 && e.selectedRange() == selection
                    && window.firstResponder === e && e.string == prefix + suffix,
                "standard caret returns with text immediately · \(name)")
            e.insertText("好", replacementRange: automatic)
            settle()
            check(
                abs(screenY() - originalY) < 4 && e.string == prefix + "好" + suffix,
                "first key after leaving typewriter does not jump · \(name)")
        }
        WritingOption.focus.enabled = true
        c.typePressed()
        place(article + "这里", article)
        let middle = screenY()
        c.typePressed()
        settle()
        check(abs(screenY() - middle) < 1.5 && focused(), "middle paragraph stays in view on exit")
        e.insertNewline(nil)
        settle()
        check(screenY() > middle + 10 && focused(), "ordinary Return moves down after leaving typewriter")
        c.typePressed()
        place("短文\n正在")
        mark("xie")
        let composition = e.markedRange()
        c.typePressed()
        settle()
        check(
            e.hasMarkedText() && e.markedRange() == composition && screenY() < clip.bounds.height / 2
                && focused() && clip.bounds.minY == 0,
            "exiting during pinyin moves the provisional text with the insertion point")
        e.insertText("写", replacementRange: automatic)
        settle()
        check(e.string == "短文\n正在写" && focused(), "pinyin commits at the same position after exit")
        c.switchMode(.source)
        place("选中这几个字")
        let selected = NSRange(location: 2, length: 3)
        e.setSelectedRange(selected)
        for _ in 0..<5 {
            c.typePressed()
            c.typePressed()
        }
        settle()
        check(
            e.selectedRange() == selected && clip.bounds.minY == 0 && e.string == "选中这几个字",
            "rapid toggles keep the selection and cancel pending centering in source mode")
    }
}
