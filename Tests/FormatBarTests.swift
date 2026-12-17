import AppKit

enum FormatBarTests {
    static let check = SelfTests.check
    static func run() throws {
        let doc = try NSDocumentController.shared.openUntitledDocumentAndDisplay(false) as! Note
        if doc.windowControllers.isEmpty { doc.makeWindowControllers() }
        let desk = doc.desk!
        let c = desk.canvas
        let window = desk.window!
        let e = c.editor
        let bar = c.formatBar
        let saved = (
            WritingOption.typewriter.enabled, WritingOption.focus.enabled, Prefs.get("floating", true),
            Prefs.showsFormatBar
        )
        defer {
            WritingOption.typewriter.enabled = saved.0
            WritingOption.focus.enabled = saved.1
            Prefs.set("floating", saved.2)
            if Prefs.showsFormatBar != saved.3 { Prefs.toggleFormatBar() }
        }
        WritingOption.typewriter.enabled = false
        WritingOption.focus.enabled = false
        Prefs.set("floating", false)
        if !Prefs.showsFormatBar { Prefs.toggleFormatBar() }
        window.makeFirstResponder(e)
        c.outlineVisible = false
        window.setContentSize(NSSize(width: 934, height: 492))
        c.layoutSubtreeIfNeeded()
        func select(_ s: String) {
            let r = (e.string as NSString).range(of: s)
            precondition(r.location != NSNotFound)
            e.setSelectedRange(r)
        }
        func settle() {
            var done = false
            DispatchQueue.main.async { done = true }
            RoadTests.wait { done }
            c.layoutSubtreeIfNeeded()
        }
        func click(_ id: String) {
            bar.buttons[id]!.performClick(nil)
            settle()
        }
        func menu(_ target: String, _ id: String) {
            let popup = bar.menuFor(target)
            guard let index = popup.items.firstIndex(where: { $0.representedObject as? String == id }) else {
                check(false, "menu contains \(id)")
                return
            }
            popup.performActionForItem(at: index)
            settle()
        }
        let sample = "# 海边散步手记\n\n傍晚，沿着深圳湾慢慢往西走。落日把海面染成了橘色。\n\n## 随身清单\n\n- [x] 给相机充电\n- [ ] 带上长焦镜头\n- [ ] 装一瓶水"
        c.load(sample, url: nil)
        settle()
        check(
            !bar.isHidden && bar.frame.minY == 0 && bar.frame.maxY == c.writeScroll.frame.minY && bar.overflow.isEmpty,
            "formatting row sits above the editor with no overlay")
        check(
            bar.buttons["paragraph"]?.level == 1 && !bar.buttons["assist"]!.isEnabled,
            "current heading is visible and AI requires a selection")
        select("深圳湾")
        check(
            bar.buttons["assist"]!.isEnabled && bar.buttons["paragraph"]?.level == 0, "selecting prose updates controls"
        )
        click("bold")
        check(
            e.string.contains("**深圳湾**") && window.firstResponder === e && bar.buttons["bold"]!.state == .on,
            "clicking bold retains keyboard focus and lights the active style")
        try snapshot(c, "format-preview", scale: 2)
        try snapshot(c, "format-dark", dark: true)
        c.appearance = NSAppearance(named: .aqua)
        click("italic")
        check(
            e.string.contains("***深圳湾***") && bar.context.active.isSuperset(of: ["bold", "italic"]),
            "italic adds to bold without cancelling it")
        click("bold")
        check(
            e.string.contains("*深圳湾*") && !e.string.contains("**") && bar.buttons["italic"]!.state == .on,
            "removing bold keeps italics")
        click("italic")
        check(
            e.string == sample && e.selectedRange() == (sample as NSString).range(of: "深圳湾"),
            "round-trip selection with both toggles")
        menu("paragraph", "h2")
        check(
            e.string.contains("## 傍晚") && bar.context.level == 2
                && bar.menuFor("paragraph").items.filter { $0.state == .on }.count == 1,
            "heading menu formats current paragraph and checks its level")
        click("bold")
        check(
            e.string.contains("## 傍晚，沿着**深圳湾**"), "inline formatting after heading preserves marker and selected word")
        click("bold")
        menu("paragraph", "body")
        check(e.string == sample, "paragraph command removes heading markers")
        c.load("前文\n\n带相机 📷\n带上水", url: nil)
        select("带相机 📷\n带上水")
        click("ol")
        check(
            e.string == "前文\n\n1. 带相机 📷\n2. 带上水" && bar.context.active.contains("ol"),
            "toolbar handles multi-line numbered lists and emoji")
        click("task")
        check(
            e.string == "前文\n\n- [ ] 带相机 📷\n- [ ] 带上水" && bar.context.active.contains("task"),
            "task conversion preserves list text")
        c.load("一段 **已有的粗体**。", url: nil)
        let middle = (e.string as NSString).range(of: "的粗体").location
        e.setSelectedRange(NSRange(location: middle, length: 0))
        click("bold")
        check(
            e.string == "一段 已有的粗体。" && e.selectedRange().location == middle - 2,
            "caret inside an existing style can remove it without a placeholder")
        c.load("正文\n\n", url: nil)
        e.setSelectedRange(NSRange(location: e.string.utf16.count, length: 0))
        click("strike")
        check(
            e.string == "正文\n\n~~删除线~~" && e.selectedRange().length == 3,
            "no-selection action selects an editable placeholder")
        e.insertText("旧版", replacementRange: NSRange(location: NSNotFound, length: 0))
        check(e.string == "正文\n\n~~旧版~~", "typing overwrites only the placeholder")
        c.load("**北京上海深圳**", url: nil)
        select("上海")
        click("bold")
        check(e.string == "**北京**上海**深圳**", "partial selection preserves surrounding bold phrases")
        c.load("会议纪要", url: nil)
        select("会议纪要")
        click("rule")
        check(e.string == "会议纪要\n\n---\n\n", "inserting a divider keeps the selected words")
        c.load("第一段\n\nlet count = 5\n末段", url: nil)
        select("let count = 5")
        click("code")
        check(
            e.string.contains("```\nlet count = 5\n```") && bar.context.active.contains("code"),
            "code block tool wraps selection")
        select("count")
        click("code")
        check(
            e.string == "第一段\n\nlet count = 5\n末段" && e.selectedRange() == (e.string as NSString).range(of: "count"),
            "code block tool can unwrap a fenced paragraph")
        c.load("可撤销样式", url: nil)
        doc.undoManager?.removeAllActions()
        select("可撤销")
        click("bold")
        doc.undoManager?.undo()
        check(e.string == "可撤销样式", "toolbar formatting undoes in one step")
        c.switchMode(.read)
        check(bar.isHidden && c.readScroll.frame.minY == 0, "reading reclaims the full toolbar height")
        let old = e.string
        c.runTool("bold")
        check(e.string == old && c.mode == .read, "hidden tools cannot modify read-only view")
        c.switchMode(.source)
        select("样式")
        click("inline")
        check(!bar.isHidden && e.string.contains("`样式`"), "source editor shares the same toolbar")
        desk.immerse(nil)
        settle()
        check(bar.isHidden && c.writeScroll.frame.minY == 0, "immersive mode hides the formatting row")
        desk.immerse(nil)
        settle()
        check(!bar.isHidden && c.writeScroll.frame.minY == FormatBar.height, "leaving immersive mode restores toolbar")
        c.switchMode(.write)
        c.outlineVisible = true
        window.setContentSize(NSSize(width: 540, height: 490))
        settle()
        check(
            bar.frame.minX == c.side.frame.maxX && !bar.overflow.isEmpty,
            "toolbar is confined to the narrow pane beside sidebar")
        try snapshot(c, "format-narrow")
        c.load("窄窗口", url: nil)
        select("窄窗口")
        menu("more", "inline")
        check(e.string == "`窄窗口`", "overflow formatting remains usable")
        let sampleBar = FormatBar(frame: .zero)
        var consistent = true
        var visibleCount = 0
        for i in 330...1080 {
            sampleBar.arrange(NSRect(x: 0, y: 0, width: i, height: 44))
            let shown = sampleBar.buttons.values.filter { !$0.isHidden }.sorted { $0.frame.minX < $1.frame.minX }
            let ids = Set(shown.map { $0.tool.id } + sampleBar.overflow.map(\.id))
            if shown.count < visibleCount {
                consistent = false
                break
            }
            visibleCount = shown.count
            if ids.count != FormatBar.tools.count || ids.count != shown.count + sampleBar.overflow.count
                || shown.contains(where: { !sampleBar.bounds.contains($0.frame) })
                || zip(shown, shown.dropFirst()).contains(where: { $0.frame.intersects($1.frame) })
            {
                consistent = false
                break
            }
        }
        check(consistent, "all toolbar widths from 330 to 1080 pt have non-overlapping controls and no lost commands")
        menu("more", "hide")
        let next = Canvas(frame: NSRect(x: 0, y: 0, width: 960, height: 520))
        check(
            bar.isHidden && next.formatBar.isHidden && c.writeScroll.frame.minY == 0,
            "visibility preference applies to current and new windows")
        desk.toggleFormatBar(nil)
        check(!bar.isHidden && !next.formatBar.isHidden, "view command restores all formatting rows")
        window.setContentSize(NSSize(width: 940, height: 620))
        c.outlineVisible = false
        c.load(String(repeating: "一行中文，准备写字。\n", count: 120), url: nil)
        WritingOption.typewriter.enabled = true
        WritingOption.focus.enabled = true
        e.setSelectedRange(NSRange(location: 176, length: 0))
        settle()
        let replace = NSRange(location: NSNotFound, length: 0)
        e.setMarkedText("pin'yin", selectedRange: NSRange(location: 7, length: 0), replacementRange: replace)
        let uncommitted = e.string
        let location = e.selectedRange()
        c.runTool("italic")
        check(
            e.hasMarkedText() && e.string == uncommitted && !bar.buttons["italic"]!.isEnabled,
            "active composition blocks toolbar edits")
        func centered() -> Bool {
            let p = e.firstRect(
                forCharacterRange: NSRange(location: e.selectedRange().end, length: 0), actualRange: nil)
            let caret = e.convert(window.convertFromScreen(p), from: nil)
            return abs(caret.midY - c.writeScroll.contentView.bounds.midY) < 1.5
        }
        desk.toggleFormatBar(nil)
        settle()
        check(
            e.hasMarkedText() && e.selectedRange() == location && e.focusBand != nil && centered(),
            "toggling the row during pinyin keeps focus and centered candidate position")
        desk.toggleFormatBar(nil)
        e.insertText("拼音", replacementRange: replace)
        e.insertNewline(nil)
        settle()
        check(
            !e.hasMarkedText() && e.string.contains("拼音\n") && bar.buttons["italic"]!.isEnabled && centered(),
            "toolbar re-enabled after commit and return remains centered")
        for id in ["h1", "task", "body"] {
            c.runTool(id)
            settle()
            check(
                centered() && e.focusBand != nil && window.firstResponder === e,
                "caret tracks paragraph format \(id) with both modes active")
        }
    }
}
