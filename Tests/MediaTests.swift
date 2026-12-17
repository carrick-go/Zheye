import AppKit

enum MediaTests {
    static let check = SelfTests.check
    static func run(_ dir: URL) throws {
        let note = try NSDocumentController.shared.openUntitledDocumentAndDisplay(false) as! Note
        if note.windowControllers.isEmpty { note.makeWindowControllers() }
        let desk = note.desk!
        let c = desk.canvas
        let e = c.editor
        desk.window?.makeFirstResponder(e)
        let table = "| 姓名 | 地点 |\n| :--- | ---: |\n| 小李 | 深圳\\|上海 |\n"
        let t = GridData.parse(table as NSString, at: 10)!
        check(t.output == table && t.cells[1][1] == "深圳|上海", "table round trip preserves alignments and escaped pipes")
        let g = GridSheet(t)
        g.mutate(0)
        g.mutate(2)
        check(
            g.grid.cells.count == 3 && g.grid.columns == 3 && g.grid.cells[1][2] == "深圳|上海",
            "insert row and column after target")
        g.mutate(3)
        g.mutate(1)
        check(g.grid.output == table, "remove row and column without touching neighbors")
        let text = "# 测试复制\n\n今天**散步**，下午去海边。\n\n" + table
        let payload = try ClipForm.rich.payload(text, file: nil)
        check(
            payload[.rtf] != nil && payload[.string] != nil && payload[.html] != nil,
            "rich clipboard supplies RTF, HTML and plain fallback")
        let plain = try ClipForm.plain.payload(text, file: nil)
        let normal = String(decoding: plain[.string]!, as: UTF8.self)
        check(!normal.contains("**") && normal.contains("散步"), "plain copy strips formatting")
        let data = try ClipForm.image.payload(text, file: nil)[.png]!
        try data.write(to: dir.appendingPathComponent("copy.png"))
        check(NSImage(data: data) != nil && data.count > 3800, "image copy yields a readable PNG")
        let file = dir.appendingPathComponent("随笔 （带空格）.md")
        let path = try Pictures.store(data, near: file)
        check(
            !path.contains(" ") && Article.picture(path, file, 240) != nil,
            "image relative link resolves with non-ASCII and spaces")
        let md = Pictures.markdown(path, width: 265)
        c.load(md + "\n\n正文", url: file)
        e.setSelectedRange(NSRange(location: e.string.utf16.count, length: 0))
        let pic = e.textStorage?.attribute(.illustration, at: 0, effectiveRange: nil) as? Illustration
        check(
            pic != nil && pic!.image.size.width <= 265 && e.string.hasPrefix(md),
            "write preview leaves markdown untouched")
        try snapshot(c, "inline-image")
        check(
            Markdown.shared.parse(md)?.first?.runs.first?.displayWidth == 265, "image width survives markdown parsing")
        let code = "~~~swift\nlet key = 42\n~~~"
        check(Syntax.block(code as NSString, at: 13)?.0 == "let key = 42\n", "copy only code without fences")
        let l = InlineLink("[文字](https://example.com)" as NSString, NSRange(location: 2, length: 0))
        check(l.label == "文字" && l.target == "https://example.com", "edit existing link by caret")
        c.load("# 上文\n\n## 一\n\n正文甲\n\n# 下文\n\n正文乙", url: nil)
        c.selectPanel(.outline)
        c.switchMode(.read)
        c.outline.fold(0)
        check(
            !c.reader.string.contains("正文甲") && c.reader.string.contains("正文乙") && e.string.contains("正文甲"),
            "heading collapse in reading view is non-destructive")
        c.outline.fold(0)
        check(c.reader.string.contains("正文甲"), "expand restores folded section")
        c.switchMode(.write)
        desk.immerse(nil)
        check(c.zen && c.side.isHidden && c.counter.isHidden, "immersive mode hides chrome")
        desk.immerse(nil)
        check(!c.zen && c.outlineVisible, "exiting restores sidebar")
    }
}
