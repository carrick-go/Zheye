import AppKit

enum RoadTests {
    static let check = SelfTests.check
    static func wait(_ test: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !test() && Date() < deadline {
            _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.003))
        }
    }
    static func run(_ dir: URL) throws {
        let note = try NSDocumentController.shared.openUntitledDocumentAndDisplay(false) as! Note
        if note.windowControllers.isEmpty { note.makeWindowControllers() }
        let desk = note.windowControllers[0] as! Desk
        let c = desk.canvas
        let e = c.editor
        desk.window?.makeFirstResponder(e)
        let body = (1...160).map { "## 第\($0)节\n\n这是段落 \($0)，**下午开会**。\n\n" }.joined()
        c.load(body, url: nil)
        e.setSelectedRange((body as NSString).range(of: "第11节"))
        c.switchMode(.read)
        c.go(line: 360, moveCaret: false)
        c.switchMode(.write)
        check(
            e.selectedRange().length == 0 && e.lineForCaret.intersects(c.writeScroll.contentView.bounds),
            "return from reading clears hidden selection and keeps the insertion point visible")
        e.insertText("更新", replacementRange: NSRange(location: NSNotFound, length: 0))
        check(
            e.string.contains("第11节") && (e.string as NSString).range(of: "更新").location > body.utf16.count / 3,
            "text goes to the visible paragraph and preserves the previous selection's text")
        c.switchMode(.read)
        check(c.reader.string.contains("更新"), "read cache invalidated by edits")
        c.switchMode(.write)
        let tasks = "- [x] 讨论完成\n- [ ] 下次复核"
        c.load(tasks, url: nil)
        e.setSelectedRange(NSRange(location: 0, length: tasks.utf16.count))
        c.format("task")
        check(e.string == tasks, "batch task formatting never clears a completed item")
        check(
            Format.bodyCount(tasks + "\n[链接](https://example.com/docs)") == 10,
            "body count ignores task marks and link destinations")
        c.selectPanel(.outline)
        let many = String(repeating: "长文段落包含中文和 **重点**。\n\n", count: 1800)
        c.load("# 旧文稿\n\n" + many, url: nil)
        c.load("# 新文稿\n\n" + many, url: nil)
        wait { c.outline.entries.first?.title == "新文稿" }
        check(
            c.outline.entries.map(\.title) == ["新文稿"] && !c.counter.stringValue.contains("正在统计"),
            "stale long-document indexing cannot override a newer file")
        c.load("# 短文", url: nil)
        check(c.outline.entries.first?.title == "短文", "short outline follows a long file immediately")
        c.toggleOutline()
        try storage(dir, c)
        let list = "1. 一\n2. 二" as NSString
        check(
            Format.command("ol", list, NSRange(location: 0, length: list.length))?.value == "一\n二",
            "ordered list toggles")
    }
    static func storage(_ dir: URL, _ c: Canvas) throws {
        let url = dir.appendingPathComponent("记忆-\(UUID()).md")
        let long = String(repeating: "看看周末的计划\n\n", count: 80)
        try Data(long.utf8).write(to: url)
        c.load(long, url: url)
        c.go(line: 84, moveCaret: true)
        let pos = c.editor.selectedRange()
        let y = c.writeScroll.contentView.bounds.minY
        Workspace.remember(c)
        c.load("另一篇", url: nil)
        c.load(long, url: url)
        Workspace.restore(c, url, restoreMode: false)
        check(
            c.editor.selectedRange() == pos && abs(c.writeScroll.contentView.bounds.minY - y) < 1.5,
            "return to a file at the same viewport and caret")
        let note = try Note(contentsOf: url, ofType: "net.daringfireball.markdown")
        NSDocumentController.shared.addDocument(note)
        note.makeWindowControllers()
        note.testWriter = { file, data in
            guard file == url else { throw ZYError("unexpected destination") }
            try data.write(to: file, options: .atomic)
        }
        let e = note.desk!.canvas.editor
        note.desk!.window?.makeFirstResponder(e)
        e.insertText("上午", replacementRange: NSRange(location: 0, length: 0))
        wait { note.isDocumentEdited }
        note.checkpoint()
        Journal.queue.sync {}
        check(Journal.read(note.saving.draft)?.text == "上午" + long, "local draft preserves unsaved text")
        note.autoNow()
        wait { !note.saving.busy }
        Journal.queue.sync {}
        let saved = try String(contentsOf: url, encoding: .utf8)
        check(
            saved == "上午" + long && !note.isDocumentEdited,
            "autosave snapshot writes atomically and clears change count with fixture writer")
        check(!FileManager.default.fileExists(atPath: note.saving.draft.path), "successful save removes recovery draft")
        check(
            Journal.files(Journal.history(url)).first.flatMap { Journal.read($0) }?.text == long,
            "history snapshot precedes save")
        e.insertText("继续", replacementRange: e.selectedRange())
        try Data("磁盘新版本".utf8).write(to: url, options: .atomic)
        note.autoNow()
        Journal.queue.sync {}
        let external = try String(contentsOf: url, encoding: .utf8)
        check(
            external == "磁盘新版本" && note.saving.blocked && Journal.read(note.saving.draft)?.text == e.string,
            "external changes block autosave and preserve a separate recovery draft")
        note.updateChangeCount(.changeCleared)
        note.close()
        let prefs = Preferences(frame: NSRect(x: 0, y: 0, width: 530, height: 434))
        for i in 0..<4 {
            prefs.tabs.selectedSegment = i
            prefs.loadPage()
            try snapshot(prefs, "settings\(i)")
        }
        check(prefs.area.subviews.count >= 4, "preferences render all four categories")
        Prefs.set("paragraph", true)
        WritingOption.focus.enabled = true
        c.load(String(repeating: "一段很长的中文。", count: 30), url: nil)
        check((c.editor.focusBand?.height ?? 0) > c.editor.lineForCaret.height, "paragraph focus spans multiple lines")
        Prefs.set("paragraph", false)
        WritingOption.focus.enabled = false
        WritingOption.typewriter.enabled = true
        for ratio in [0.4, 0.6] {
            Prefs.set("center", ratio)
            c.appearanceChanged(Notification(name: Prefs.changes))
            c.centerCaret()
            let clip = c.writeScroll.contentView.bounds
            check(
                abs(c.editor.lineForCaret.midY - clip.minY - clip.height * ratio) < 1.5,
                "variable typewriter height \(ratio)")
        }
        Prefs.set("center", 0.5)
        WritingOption.typewriter.enabled = false
    }
}
