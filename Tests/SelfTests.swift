import AppKit

enum SelfTests {
    static var total = 0
    static func check(_ result: Bool, _ name: String) {
        guard result else {
            print("FAIL", name)
            exit(2)
        }
        total += 1
        print("✓", name)
    }
    static func run() throws {
        setbuf(stdout, nil)
        let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let source = try String(
            contentsOf: Bundle.main.url(forResource: "Guide", withExtension: "md")!, encoding: .utf8)
        let uti = "net.daringfireball.markdown"
        let dc = NSDocumentController.shared
        print("Document", dc.defaultType as Any, Note.readableTypes, Note.writableTypes, dc.documentClassNames)
        check(dc.defaultType == uti && dc.documentClass(forType: uti) === Note.self, "document type registration")
        check((NSApp.mainMenu?.items.count ?? 0) >= 7, "application menus")
        let doc = try dc.openUntitledDocumentAndDisplay(false) as! Note
        if doc.windowControllers.isEmpty { doc.makeWindowControllers() }
        check(doc.fileNameExtension(forType: uti, saveOperation: .saveAsOperation) == "md", "new documents use .md")
        let desk = doc.windowControllers.first as! Desk
        let page = desk.canvas
        let e = page.editor
        let win = desk.window!
        win.makeFirstResponder(e)
        print("Window", win.frame)
        print("Toolbar", win.toolbar?.items.map { $0.label } ?? [])
        check(e.undoManager === doc.undoManager && doc.undoManager != nil, "document-specific undo manager")
        let bytes = Data([239, 187, 191]) + Data("# 你好 👋\r\n\r\n二〇二六\r\n".utf8)
        try doc.read(from: bytes, ofType: uti)
        check(e.string == "# 你好 👋\n\n二〇二六\n", "Unicode and CRLF load")
        let raw = try doc.data(ofType: uti)
        check(raw == bytes, "BOM, CRLF and Unicode round trip")
        check((try? TextFile(bytes: Data([0, 255, 0]))) == nil, "refuse lossy reads")
        check(!doc.isDocumentEdited, "opening leaves document clean")
        e.setSelectedRange(NSRange(location: 0, length: 0))
        let original = e.string
        let um = doc.undoManager!
        um.groupsByEvent = false
        um.beginUndoGrouping()
        e.insertText("开头\n", replacementRange: e.selectedRange())
        e.breakUndoCoalescing()
        um.endUndoGrouping()
        check(e.string == "开头\n" + original, "native text input")
        check(doc.isDocumentEdited && um.canUndo, "unsaved change is tracked")
        um.undo()
        check(e.string == original, "undo")
        check(!doc.isDocumentEdited, "undo to the saved state")
        um.redo()
        check(e.string == "开头\n" + original, "redo")
        let temp = base.appendingPathComponent("roundtrip.md")
        let savedData = try doc.data(ofType: uti)
        try savedData.write(to: temp, options: .atomic)
        let reloaded = try Note(contentsOf: temp, ofType: uti)
        let stored = try reloaded.data(ofType: uti)
        check(stored == savedData, "file reopen")
        check(
            String(data: stored.dropFirst(3), encoding: .utf8)?.hasPrefix("开头\r\n") == true,
            "new lines match input file")
        um.removeAllActions()
        um.groupsByEvent = true
        doc.updateChangeCount(.changeCleared)
        doc.useGuide()
        check(
            page.outlineVisible && doc.fileURL == nil && !doc.isDocumentEdited,
            "first-launch guide is a clean, editable copy")
        page.layoutSubtreeIfNeeded()
        try snapshot(page, "doc")
        if let content = win.contentView?.superview { try snapshot(content, "fullwindow") }
        check((try? dc.typeForContents(of: temp)) == uti, "resolve Markdown type from extension")
        check(
            e.tryToPerform(#selector(Desk.read(_:)), with: nil) && page.mode == .read,
            "menu to window responder chain")
        check(
            page.reader.tryToPerform(#selector(Desk.writeMode(_:)), with: nil) && page.mode == .write,
            "return to editor by menu")
        let copy = base.appendingPathComponent("另存为.markdown")
        try reloaded.write(to: copy, ofType: uti)
        let copyBytes = try Data(contentsOf: copy)
        check(stored == copyBytes, "NSDocument writes saved document to disk")
        let copyDocument = try dc.makeDocument(withContentsOf: copy, ofType: uti) as! Note
        let reread = try copyDocument.data(ofType: uti)
        check(reread == copyBytes, "NSDocumentController opens saved document")
        check(
            page.outline.entries.count == 14 && !page.outline.entries.contains(where: { $0.title == "旅行计划" }),
            "heading outline excludes fenced Markdown")
        check(Markdown.shared.parse(source)?.filter { $0.type == "cell" }.count == 16, "Markdown table tokens")
        check(page.editor.string == source, "outline keeps original string")
        page.switchMode(.read)
        check(
            !page.reader.isEditable && page.reader.string.contains("折页") && !page.reader.string.contains("**粗体**"),
            "read mode")
        check(page.reader.string.contains("☑") && page.reader.string.contains("☐"), "task rendering")
        check(!doc.isDocumentEdited, "preview never changes file")
        page.go(line: 16, moveCaret: true)
        check(
            page.reader.selectedRange().location > 0 && page.readScroll.contentView.bounds.minY > 0,
            "outline scroll in read mode")
        page.switchMode(.source)
        check(e.string == source && e.isEditable && e.sourceMode, "source mode")
        page.switchMode(.write)
        let range = (e.string as NSString).range(of: "边写边看")
        e.setSelectedRange(range)
        page.format("bold")
        check(e.string.contains("## **边写边看**"), "format selection")
        page.format("bold")
        check(e.string == source, "remove formatting")
        check(Format.count("中文 Markdown 新日记 12") == 7, "mixed-language word count")
        func newline(_ line: String) -> String? {
            let s = line as NSString
            guard let op = Format.newline(s, NSRange(location: s.length, length: 0)) else { return nil }
            return s.replacingCharacters(in: op.range, with: op.value)
        }
        check(newline("- [x] 完成") == "- [x] 完成\n- [ ] ", "continue tasks")
        check(newline("9. 计划") == "9. 计划\n10. ", "numbered list")
        check(newline("- ") == "", "leave empty list")
        check(newline("正文") == nil, "ordinary line breaks")
        let md = Markdown.shared.parse(
            "### 标题\n\n1. a\n2. b\n\n> **好**\n\n---\n\n~~~txt\n# 字面量\n~~~\n\n<img src=x>\n\n[链接](https://example.org/a)\n"
        )!
        check(md.filter { $0.heading > 0 }.count == 1 && md.contains { $0.marker == "2." }, "structure")
        check(md.contains { $0.runs.first?.text == "<img src=x>" }, "HTML stays inert")
        let paper = Article.compose(md, size: 17, width: 650, file: nil)
        check(paper.value.string.contains("字面量") && paper.value.string.contains("好"), "code and quote rendering")
        check(Article.picture("https://example.org/image.png", temp, 400) == nil, "no remote image request")
        check(Article.picture("../other.png", temp, 400) == nil, "no path traversal")
        let sample = Canvas(frame: NSRect(x: 0, y: 0, width: 1040, height: 740))
        sample.toggleOutline()
        sample.load(source, url: nil)
        try snapshot(sample, "writing")
        sample.switchMode(.read)
        try snapshot(sample, "reading")
        sample.go(line: 16, moveCaret: true)
        try snapshot(sample, "table")
        sample.switchMode(.source)
        try snapshot(sample, "source", dark: true)
        sample.switchMode(.write)
        sample.load("", url: nil)
        sample.setFrameSize(NSSize(width: 580, height: 420))
        sample.layoutSubtreeIfNeeded()
        try snapshot(sample, "small")
        sample.load(source, url: nil)
        sample.switchMode(.read)
        try snapshot(sample, "narrow", dark: true)
        check(Article.picture("small.png", temp, 300) != nil, "local picture")
        let edits = Canvas(frame: NSRect(x: 0, y: 0, width: 930, height: 620))
        edits.load("标题\n\n这是一些中文。\n\n- [ ] 买菜", url: nil)
        let writer = edits.editor
        writer.setSelectedRange(NSRange(location: 0, length: 0))
        edits.format("h1")
        check(writer.string.hasPrefix("# 标题\n"), "make heading")
        writer.setSelectedRange(NSRange(location: (writer.string as NSString).length, length: 0))
        writer.insertNewline(nil)
        check(writer.string.hasSuffix("\n- [ ] "), "native return continues task")
        writer.insertNewline(nil)
        check(writer.string.hasSuffix("买菜\n"), "native return breaks empty task")
        writer.insertText("**测试**", replacementRange: writer.selectedRange())
        writer.insertNewline(nil)
        writer.insertText("正在写中文", replacementRange: writer.selectedRange())
        check(writer.string.hasSuffix("**测试**\n正在写中文"), "typing and new line")
        let stars = (writer.string as NSString).range(of: "**测试**")
        let hiddenFont = writer.textStorage!.attribute(.font, at: stars.location, effectiveRange: nil) as? NSFont
        check((hiddenFont?.pointSize ?? 10) < 1, "hides markup after leaving a line")
        writer.setSelectedRange(NSRange(location: stars.location + 2, length: 0))
        let openFont = writer.textStorage!.attribute(.font, at: stars.location, effectiveRange: nil) as? NSFont
        check((openFont?.pointSize ?? 0) > 10, "reveals markup on current line")
        let lm = writer.layoutManager!
        lm.ensureLayout(for: writer.textContainer!)
        let taskIndex = (writer.string as NSString).range(of: "买菜").location
        let symbol = lm.cgGlyph(at: lm.glyphIndexForCharacter(at: taskIndex))
        check(symbol != 0, "CJK glyph remains visible when task syntax folds")
        try snapshot(edits, "editing")
        let taskRect = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: taskIndex), effectiveRange: nil)
        let point = NSPoint(x: 8, y: taskRect.midY)
        check(writer.act(at: point, openLink: false) && writer.string.contains("- [x] 买菜"), "click to complete task")
        check(writer.act(at: point, openLink: false) && writer.string.contains("- [ ] 买菜"), "click to reopen task")
        let ime = edits.editor
        edits.load("开头\n", url: nil)
        ime.setSelectedRange(NSRange(location: 3, length: 0))
        ime.setMarkedText(
            "zhongwen", selectedRange: NSRange(location: 8, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        check(ime.hasMarkedText(), "composition stays marked")
        ime.insertText("中文", replacementRange: ime.markedRange())
        check(ime.string == "开头\n中文" && !ime.hasMarkedText(), "input composition commits")
        lm.ensureLayout(for: ime.textContainer!)
        check(lm.cgGlyph(at: lm.glyphIndexForCharacter(at: 3)) != 0, "committed text has CJK font")
        let tab = "| 内容 | 说明 |\n|---|---|\n| 材料 | 报告 |\n"
        edits.load("标题\n" + tab, url: nil)
        let tableStrike = (ime.string as NSString).range(of: "|---|")
        let fontA = ime.textStorage!.attribute(.font, at: tableStrike.location, effectiveRange: nil) as? NSFont
        check((fontA?.pointSize ?? 17) < 3, "fold Markdown separator row")
        ime.setSelectedRange(tableStrike)
        let fontB = ime.textStorage!.attribute(.font, at: tableStrike.location, effectiveRange: nil) as? NSFont
        check((fontB?.pointSize ?? 1) > 10, "table row remains editable")
        check(ime.string == "标题\n" + tab, "table layout preserves source")
        let full = String(repeating: "### 标题\n\n段落 **强调** 中文和英文 editor。\n\n", count: 400)
        let start = Date()
        edits.load(full, url: nil)
        let elapsed = Date().timeIntervalSince(start)
        let big = Date()
        for _ in 0..<20 { writer.insertText("字", replacementRange: writer.selectedRange()) }
        print("Load 1600 lines", elapsed, "type 20 edits", Date().timeIntervalSince(big))
        check(writer.string.hasSuffix(full), "large document buffer")
        let operation = try doc.printOperation(withSettings: [:])
        if let printPage = operation.view {
            let pdf = printPage.dataWithPDF(inside: printPage.bounds)
            try pdf.write(to: base.appendingPathComponent("preview.pdf"))
            check(pdf.starts(with: Data("%PDF-".utf8)) && pdf.count > 500, "print view PDF")
        }
        try Upgrades.run(base, source)
        try WritingTests.run(base)
        try InputTests.run(base)
        try TypingModeTests.run()
        try NavigationTests.run(base)
        try RoadTests.run(base)
        try ReadingTaskTests.run(base)
        try MediaTests.run(base)
        try FinderTests.run(base)
        try AssistantTests.run()
        try FormatBarTests.run()
        print("All", total, "checks passed.")
    }
}
