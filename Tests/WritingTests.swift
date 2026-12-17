import AppKit

enum WritingTests {
    static let check = SelfTests.check
    static func run(_ dir: URL) throws {
        let doc = try NSDocumentController.shared.openUntitledDocumentAndDisplay(false) as! Note
        if doc.windowControllers.isEmpty { doc.makeWindowControllers() }
        let desk = doc.windowControllers[0] as! Desk
        let c = desk.canvas
        let e = c.editor
        let window = desk.window!
        window.makeFirstResponder(e)
        c.selectPanel(.outline)
        let selector = NSMenuItem(title: "文章", action: #selector(Desk.panelChoice(_:)), keyEquivalent: "2")
        selector.tag = PanelTab.articles.rawValue
        check(
            e.tryToPerform(#selector(Desk.panelChoice(_:)), with: selector) && c.tab == .articles,
            "article menu responder")
        check(
            Exchange.menu().items.compactMap { $0.representedObject as? String }.count == 10,
            "all ten export commands present")
        c.selectPanel(.outline)
        let body = """
            # 山海之间

            ## 行前准备

            周末打算沿着海边走一段，留一点时间拍照。

            ### 随身物品

            - [x] 相机与备用电池
            - [ ] 饮用水与轻便外套

            ## 沿途记录

            | 路段 | 记录 |
            | --- | --- |
            | 海滨栈道 | 逆光下的浪花 |
            | 山顶观景台 | 日落前的海岸线 |

            > 今天不用赶路，慢慢看海。

            ## 回家之后

            整理照片，挑出最喜欢的三张。
            """
        c.load(body, url: nil)
        c.layoutSubtreeIfNeeded()
        check(c.outline.entries.count == 5, "nested outline")
        c.outline.fold(1)
        check(c.outline.showing == [0, 1, 3, 4], "collapse subheadings")
        c.outline.fold(1)
        check(c.outline.showing.count == 5, "expand outline")
        c.outline.jump?(c.outline.entries[2])
        check(
            e.selectedRange().location == (body as NSString).range(of: "### 随身物品").location, "outline goes to section"
        )
        let focus = (body as NSString).range(of: "留一点")
        e.setSelectedRange(NSRange(location: focus.location, length: 0))
        check(c.outline.highlighted == 1, "outline follows caret")
        WritingOption.focus.enabled = true
        check(e.focusMode, "focus switch")
        try snapshot(window.contentView!.superview!, "focus")
        WritingOption.typewriter.enabled = true
        c.centerCaret()
        func error() -> CGFloat { abs(c.writeScroll.contentView.bounds.midY - e.lineForCaret.midY) }
        print("centering", e.frame, e.textContainerOrigin, e.lineForCaret, c.writeScroll.contentView.bounds, error())
        check(error() < 2, "typewriter centers current line")
        try snapshot(window.contentView!.superview!, "typewriter", dark: true)
        e.setSelectedRange(NSRange(location: 0, length: 0))
        c.centerCaret()
        check(error() < 2, "first line centers")
        e.setSelectedRange(NSRange(location: (e.string as NSString).length, length: 0))
        c.centerCaret()
        check(error() < 2, "last line centers")
        WritingOption.focus.enabled = false
        WritingOption.typewriter.enabled = false
        check(e.string == body && !doc.isDocumentEdited, "focus and centering preserve source")
        let metrics = TextMetrics("中英 Hello world\n一二三")
        check(
            metrics.lines == 2 && metrics.words == 7 && metrics.characters == 18 && metrics.compact == 15,
            "mixed-language line, word and character counts")
        check(
            TextMetrics("").minutes == 0 && TextMetrics("🏔️\n").lines == 2 && TextMetrics("🏔️").characters == 1,
            "empty file, line endings and emoji")
        c.metrics.refresh(body, "慢慢看海")
        check(c.metrics.selection[1].stringValue == "4", "selection statistics")
        try snapshot(c.metrics.view, "statistics")
        func type(_ value: String) { e.insertText(value, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        c.load("", url: nil)
        type("（")
        check(e.string == "（）" && e.selectedRange().location == 1, "pair Chinese parentheses")
        type("中文")
        type("）")
        check(e.string == "（中文）" && e.selectedRange().location == 4, "skip closing punctuation")
        type("[")
        e.deleteBackward(nil)
        check(e.string == "（中文）", "backspace removes empty pairs")
        e.setSelectedRange(NSRange(location: 1, length: 2))
        type("“")
        check(
            e.string == "（“中文”）" && e.selectedRange() == NSRange(location: 2, length: 2),
            "wrap selection in Chinese quotes")
        c.load("", url: nil)
        type("I")
        type("'")
        type("m")
        check(e.string == "I'm", "apostrophe in a word")
        type("*")
        check(e.string == "I'm*", "Markdown pairing off by default")
        WritingOption.markdown.enabled = true
        c.load("", url: nil)
        type("*")
        type("*")
        type("加粗")
        check(e.string == "**加粗**", "pair bold syntax")
        type("*")
        type("*")
        check(e.string == "**加粗**" && e.selectedRange().location == 6, "skip both closing Markdown markers")
        c.load("", url: nil)
        type("*")
        type(" ")
        check(e.string == "* ", "asterisk list prefix")
        c.load("", url: nil)
        type("`")
        type("`")
        type("`")
        check(e.string == "```\n\n```" && e.selectedRange().location == 4, "paired code fence")
        c.load("", url: nil)
        type("`")
        type("正文")
        type("`")
        check(e.string == "`正文`" && e.selectedRange().location == 4, "skip closing inline code marker")
        c.load("", url: nil)
        type("*")
        type("*")
        type("开头")
        type("*")
        type("*")
        type("结尾")
        type("*")
        type("*")
        type("加粗")
        check(e.string == "**开头**结尾**加粗**", "multiple pairs in a Chinese sentence")
        WritingOption.markdown.enabled = false
        WritingOption.punctuation.enabled = false
        c.load("", url: nil)
        type("{")
        check(e.string == "{", "pairing can be disabled")
        WritingOption.punctuation.enabled = true
        c.load(body, url: nil)
        let parent = dir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let root = parent.appendingPathComponent("我的文稿", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let branch = try FolderIndex.create("行走笔记", in: root, folder: true)
        let first = try FolderIndex.create("山海之间", in: branch, folder: false)
        try Data(body.utf8).write(to: first)
        for pair in [("海边的光", "落日把海面染成金色，长椅上坐着几位散步回来的人。"), ("阅读札记", "几条关于记忆和时间的思考。"), ("周末清单", "整理书架、冲洗照片和挑一条新的路线。")]
        {
            let url = try FolderIndex.create(pair.0, in: root, folder: false)
            try Data(pair.1.utf8).write(to: url)
        }
        let dup = try? FolderIndex.create("山海之间.md", in: branch, folder: false)
        check(
            dup == nil && (try? String(contentsOf: first, encoding: .utf8)) == body, "duplicate name never overwrites"
        )
        try Data("no".utf8).write(to: branch.appendingPathComponent("file.rtf"))
        try FileManager.default.createSymbolicLink(
            at: branch.appendingPathComponent("loop"), withDestinationURL: root)
        var catalog = FolderIndex()
        try catalog.load(root, expanded: nil)
        let all = catalog.tree!
        check(
            all.count == 5 && all[0].folder && all[1].url == first,
            "recursive Markdown tree ignores unrelated files and symlinks")
        check(catalog.rows(root, expanded: [])?.count == 4, "folder collapse")
        check(catalog.rows(root, expanded: [branch.path])?.count == 5, "folder expansion")
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(1)], ofItemAtPath: first.path)
        catalog = FolderIndex()
        try catalog.load(root, expanded: nil)
        let messages = catalog.articles!
        check(
            messages.count == 4 && messages[0].url == first
                && FolderIndex.matches(messages, query: "拍照", includeText: true).count == 1, "article list")
        check(FolderIndex.matches(messages, query: "落日", includeText: true).count == 1, "search in previews")
        func waitForRows(_ n: Int) {
            let limit = Date().addingTimeInterval(2.0)
            while c.browser.visible.count != n && Date() < limit {
                _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
            }
        }
        c.file = first
        window.title = first.lastPathComponent
        e.setSelectedRange(NSRange(location: focus.location, length: 0))
        c.go(line: 0, moveCaret: false)
        c.selectPanel(.files, root: root)
        c.layoutSubtreeIfNeeded()
        waitForRows(5)
        check(c.browser.visible.count == 5, "asynchronous folder panel")
        try snapshot(window.contentView!.superview!, "files")
        c.selectPanel(.articles, root: root)
        c.layoutSubtreeIfNeeded()
        waitForRows(4)
        check(c.browser.visible.count == 4, "article panel")
        try snapshot(window.contentView!.superview!, "articles")
        c.selectPanel(.outline)
        c.layoutSubtreeIfNeeded()
        try snapshot(window.contentView!.superview!, "outline")
        let dest = branch.appendingPathComponent("重命名.md")
        try c.browser.relocate(first, to: dest)
        check((try? String(contentsOf: dest, encoding: .utf8)) == body, "move and rename preserve bytes")
        type("未保存的输入")
        let draft = e.string
        let other = try NSDocumentController.shared.openUntitledDocumentAndDisplay(false) as! Note
        try other.read(from: Data("第二份文档".utf8), ofType: "net.daringfireball.markdown")
        if other.windowControllers.isEmpty { other.makeWindowControllers() }
        check(
            doc.isDocumentEdited && draft.contains("未保存的输入") && e.string == draft
                && (other.windowControllers[0] as! Desk).canvas.editor.string == "第二份文档",
            "opening a separate document preserves unsaved edits")
    }
}
