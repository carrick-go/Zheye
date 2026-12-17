import AppKit

enum ReadingTaskTests {
    static let check = SelfTests.check

    static func run(_ dir: URL) throws {
        let url = dir.appendingPathComponent("勾选-\(UUID()).md")
        let body = """
            # 周末计划 📚

            - [ ] 确认场地
            - [x] 准备材料
              - [ ] 确认场地 **下午** [详情](#周末计划)
            - [X] 联系领读人

            > - [ ] 引用任务

            1. [ ] 有序任务

            - `[ ] 行内代码`
            - \\[ ] 转义
            - 普通列表 ☑

            ```md
            - [ ] 代码块
            ```
            """
        let uti = "net.daringfireball.markdown"
        func bytes(_ s: String) -> Data {
            Data([239, 187, 191]) + Data(s.replacingOccurrences(of: "\n", with: "\r\n").utf8)
        }
        try bytes(body).write(to: url)
        let doc = try Note(contentsOf: url, ofType: uti)
        NSDocumentController.shared.addDocument(doc)
        doc.makeWindowControllers()
        let desk = doc.desk!
        let c = desk.canvas
        let window = desk.window!
        let reader = c.reader
        let editor = c.editor
        let undo = doc.undoManager!
        defer {
            doc.updateChangeCount(.changeCleared)
            doc.close()
            try? FileManager.default.removeItem(at: url)
        }
        window.setContentSize(NSSize(width: 864, height: 580))
        c.layoutSubtreeIfNeeded()
        c.switchMode(.read)
        func point(_ needle: String) -> NSPoint {
            let i = (reader.string as NSString).range(of: needle).location
            precondition(i != NSNotFound, needle)
            let lm = reader.layoutManager!
            let tc = reader.textContainer!
            lm.ensureLayout(for: tc)
            let g = lm.glyphIndexForCharacter(at: i)
            let box = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc)
            return NSPoint(x: box.midX + reader.textContainerOrigin.x, y: box.midY + reader.textContainerOrigin.y)
        }
        func click(_ p: NSPoint, count: Int = 1) {
            let mouse = NSEvent.mouseEvent(
                with: .leftMouseDown, location: reader.convert(p, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: count, pressure: 1)!
            reader.mouseDown(with: mouse)
        }
        let items = Markdown.shared.parse(body)!.compactMap(\.taskOffset)
        check(items.count == 6 && !doc.pendingEdits, "reader only recognizes real task markers")
        check(reader.task(at: point("☑\t准备")) == items[1], "reader exposes exact task position after emoji")
        check(
            ["确认场地", "☑\n", "[ ] 行内代码", "[ ] 转义", "[ ] 代码块"].allSatisfy { reader.task(at: point($0)) == nil },
            "reader ignores labels, literal boxes, escaped syntax and code")
        let p = point("☐\t确认场地 下午")
        check(reader.task(at: p) == items[2], "nested task targets second identical label")
        let updated = body.replacingOccurrences(of: "  - [ ] 确认", with: "  - [x] 确认")
        let selection = (reader.string as NSString).range(of: "联系领读人")
        reader.setSelectedRange(selection)
        click(p)
        RoadTests.wait { doc.isDocumentEdited }
        check(
            c.mode == .read && !reader.isEditable && reader.string.contains("☑\t确认场地 下午")
                && editor.string == updated && doc.pendingEdits && doc.isDocumentEdited,
            "reader click updates Markdown and marks the document edited without switching mode")
        let i = (reader.string as NSString).range(of: "下午").location
        check(
            reader.selectedRange() == selection
                && reader.textStorage!.attribute(.strikethroughStyle, at: i, effectiveRange: nil) != nil,
            "task refresh keeps selection and marks the completed text")
        click(p, count: 2)
        check(c.mode == .read && editor.string == updated, "double-click on box never jumps to writing")
        check(
            window.firstResponder === reader && reader.tryToPerform(NSSelectorFromString("undo:"), with: nil),
            "reader routes Undo to the document")
        check(
            c.mode == .read && reader.string.contains("☐\t确认场地 下午") && editor.string == body,
            "reader checkbox undo updates both views")
        check(reader.tryToPerform(NSSelectorFromString("redo:"), with: nil), "reader routes Redo to the document")
        check(editor.string == updated && reader.string.contains("☑\t确认场地 下午"), "reader checkbox redo")
        c.switchMode(.write)
        check(editor.string == updated, "writing sees reader edit")
        c.switchMode(.source)
        check(editor.string == updated, "source sees reader edit")
        c.switchMode(.read)
        click(point("☑\t确认场地 下午"))
        check(editor.string == body && reader.string.contains("☐\t确认场地 下午"), "reader unchecks task")
        click(point("☑\t联系"))
        let unmarked = body.replacingOccurrences(of: "[X]", with: "[ ]")
        check(editor.string == unmarked, "uppercase completion mark can be unchecked")
        doc.testWriter = { file, data in
            guard file == url else { throw ZYError("unexpected destination") }
            try data.write(to: file, options: .atomic)
        }
        doc.autoNow()
        RoadTests.wait { !doc.saving.busy }
        let reopened = try Note(contentsOf: url, ofType: uti)
        let data = try reopened.data(ofType: uti)
        check(data == bytes(unmarked), "reader autosave reopens with same UTF-8 BOM and CRLF")
        try snapshot(c, "reader-tasks", scale: 2)
        click(point("准备材料"), count: 2)
        check(c.mode == .write, "double-click on task label still edits paragraph")

        undo.removeAllActions()
        let long =
            "# 已归档\n\n## 旧记录\n\n- [ ] 被折叠的任务\n\n# 进行中\n\n"
            + String(repeating: "这一段用于滚动测试。\n\n", count: 62)
            + "- [ ] 复核预算，" + String(repeating: "需要核对。", count: 24)
            + "\n- [ ] 整理报告\n\n" + String(repeating: "下一页。\n\n", count: 24)
        c.load(long, url: nil)
        c.selectPanel(.outline)
        c.switchMode(.read)
        c.outline.fold(0)
        c.setSize(22)
        reader.scrollRangeToVisible((reader.string as NSString).range(of: "整理报告"))
        let origin = c.readScroll.contentView.bounds.origin
        let task = point("☐\t复核预算")
        check(origin.y > 0 && reader.visibleRect.contains(task), "zoomed task in a scrolled article")
        click(task)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        check(
            !reader.string.contains("被折叠") && c.outline.collapsed.contains(0)
                && editor.string == long.replacingOccurrences(of: "[ ] 复核", with: "[x] 复核"),
            "folded sections stay folded when toggling a later wrapped task")
        check(
            abs(c.readScroll.contentView.bounds.minY - origin.y) < 1 && window.firstResponder === reader,
            "checkbox click holds reader viewport and first responder")
        c.outline.fold(0)
        check(reader.string.contains("☐\t被折叠") && reader.string.contains("☑\t复核"), "re-render keeps task state")
        undo.undo()
        check(editor.string == long && reader.string.contains("☐\t复核"), "undo after expanding outline")
        c.toggleOutline()
        c.switchMode(.write)
        let large = "- [ ] 首条任务\n\n" + String(repeating: "长文测试包含 **重点**。\n\n", count: 1500)
        c.load(large, url: nil)
        c.switchMode(.read)
        click(point("☐\t首条任务"))
        check(
            !c.counter.stringValue.contains("正在统计") && reader.string.hasPrefix("☑") && editor.string.hasPrefix("- [x]"),
            "immediate click in a large file finishes pending word count")
        c.load("- [ ]\n- [x] 结束\n", url: nil)
        let firstBox = point("☐")
        click(firstBox)
        check(editor.string == "- [x]\n- [x] 结束\n", "empty checkbox in a file loaded directly into reading mode")
        reader.toggleTask?(1)
        check(editor.string == "- [x]\n- [x] 结束\n", "ignore stale marker offsets")
    }
}
