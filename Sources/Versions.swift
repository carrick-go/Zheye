import AppKit

enum Manuscript {
    @discardableResult
    static func create(_ text: String, title: String, cursor: Int? = nil) -> Note? {
        do {
            guard let doc = try NSDocumentController.shared.openUntitledDocumentAndDisplay(false) as? Note else {
                return nil
            }
            try doc.read(from: Data(text.utf8), ofType: "net.daringfireball.markdown")
            doc.displayName = title
            if doc.windowControllers.isEmpty { doc.makeWindowControllers() }
            if !text.isEmpty {
                doc.updateChangeCount(.changeDone)
                doc.changedText()
            }
            if let e = doc.desk?.canvas.editor, let i = cursor {
                e.setSelectedRange(NSRange(location: min(i, text.utf16.count), length: 0))
                e.scrollRangeToVisible(e.selectedRange())
            }
            #if !SELFTEST
                doc.showWindows()
            #endif
            return doc
        } catch {
            NSApp.presentError(error)
            return nil
        }
    }
    static func info(_ message: String, _ detail: String) {
        let a = NSAlert()
        a.messageText = message
        a.informativeText = detail
        a.addButton(withTitle: "好")
        a.runModal()
    }
}
extension Sheet {
    func comparison(_ left: String, _ right: String, _ top: CGFloat, _ h: CGFloat) -> (NSTextView, NSTextView) {
        let w = (bounds.width - 60) / 2
        caption(left, 22, top, w, 12, true, .secondaryLabelColor)
        caption(right, 38 + w, top, w, 12, true, .secondaryLabelColor)
        let a = textBox("", 22, top + 23, w, h)
        let b = textBox("", 38 + w, top + 23, w, h)
        return (a, b)
    }
    static func compare(_ a: NSTextView, _ b: NSTextView) {
        let l = a.string as NSString
        let r = b.string as NSString
        var start = 0
        while start < min(l.length, r.length) && l.character(at: start) == r.character(at: start) { start += 1 }
        for v in [a, b] {
            let raw = v.string as NSString
            let span = raw.lineRange(for: NSRange(location: min(start, raw.length), length: 0))
            v.layoutManager?.removeTemporaryAttribute(
                .backgroundColor, forCharacterRange: NSRange(location: 0, length: raw.length))
            if l != r && span.length > 0 {
                v.layoutManager?.addTemporaryAttribute(.backgroundColor, value: Ink.wash, forCharacterRange: span)
            }
            v.scrollRangeToVisible(NSRange(location: span.location, length: 0))
        }
    }
}
extension Desk {
    @objc func versions(_ sender: Any?) {
        guard let url = canvas.file, let win = window, let doc = document as? Note else {
            Manuscript.info("请先保存文稿", "存盘后可查看之前的历史版本。未命名草稿可以从「文件」菜单恢复。")
            return
        }
        let entries = Journal.queue.sync { Journal.files(Journal.history(url)) }
        guard !entries.isEmpty else {
            Manuscript.info("暂无历史版本", "下一次保存修改时会保留上一个版本。这里最多保留 30 份，自动保存的历史间隔至少一分钟。")
            return
        }
        let s = Sheet("版本历史", min(820, max(480, win.frame.width - 24)), min(506, max(315, win.frame.height - 60)))
        let (a, b) = s.comparison("当前文稿", "历史版本 · 首处差异已标出", 91, s.bounds.height - 176)
        a.string = canvas.editor.string
        let options = entries.map {
            ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date())
                .formatted(date: .numeric, time: .standard)
        }
        let picker = s.put(Choices(options, 0), 20, 51, s.bounds.width - 40, 27)
        var selected: Record?
        picker.changed = { [weak b, weak a] i in
            guard let a = a, let b = b else { return }
            selected = Journal.read(entries[i])
            b.string = selected?.text ?? "版本无法读取"
            Sheet.compare(a, b)
        }
        picker.changed(0)
        s.cancel()
        s.button("打开为副本", s.bounds.width - 249, 112) { [weak s] in
            guard let item = selected else { return }
            s?.close()
            Manuscript.create(item.text, title: url.lastPathComponent + "（副本）")
        }
        s.button("恢复此版本", s.bounds.width - 130, 112) { [weak self, weak s, weak doc] in
            guard let self = self, let doc = doc, self.document as? Note === doc, let item = selected,
                !self.canvas.editor.hasMarkedText(), self.canvas.editor.string == a.string
            else {
                NSSound.beep()
                return
            }
            let original = a.string
            do { try Journal.queue.sync { try Journal.version(url, text: original, force: true) } } catch {
                NSApp.presentError(error)
                return
            }
            s?.close()
            self.canvas.switchMode(.write)
            let e = self.canvas.editor
            e.breakUndoCoalescing()
            e.performEdit(
                Edit(NSRange(location: 0, length: original.utf16.count), item.text, NSRange(location: 0, length: 0)))
            e.breakUndoCoalescing()
            doc.undoManager?.setActionName("恢复历史版本")
        }
        s.show(win)
    }
}
extension ApplicationDelegate {
    func availableDrafts() -> [URL] {
        let active = Set(
            NSDocumentController.shared.documents.compactMap { ($0 as? Note)?.saving.draft.standardizedFileURL })
        return Journal.queue.sync { Journal.files(Journal.drafts).filter { !active.contains($0.standardizedFileURL) } }
    }
    @objc func recover(_ sender: Any?) {
        let files = availableDrafts()
        if files.isEmpty {
            if sender != nil { Manuscript.info("没有待恢复的草稿", "若上次异常退出，未完成的草稿会出现在这里。") }
            return
        }
        let parent = NSApp.keyWindow ?? NSApp.mainWindow ?? Manuscript.create("", title: "未命名")?.desk?.window
        guard let parent = parent else { return }
        let s = Sheet(
            "恢复本地草稿", min(640, max(470, parent.frame.width - 25)), min(476, max(310, parent.frame.height - 60)))
        let entries = files.compactMap { u in Journal.read(u).map { (u, $0) } }
        guard !entries.isEmpty else { return }
        let picker = s.put(Choices(entries.map { $0.1.label }, 0), 20, 52, s.bounds.width - 40)
        let output = s.textBox("", 22, 115, s.bounds.width - 44, s.bounds.height - 175)
        let path = s.caption("", 24, 87, s.bounds.width - 48, 12, false, .secondaryLabelColor)
        path.lineBreakMode = .byTruncatingMiddle
        picker.changed = { [weak output, weak path] idx in
            output?.string = entries[idx].1.text
            path?.stringValue = entries[idx].1.path ?? "未命名草稿 · 恢复后可另存"
        }
        picker.changed(0)
        s.cancel("稍后")
        s.button("删除这份草稿", 118, 125) { [weak s] in
            let query = NSAlert()
            query.messageText = "永久删除选中的恢复草稿？"
            query.informativeText = "不会删除原始文件。"
            query.addButton(withTitle: "保留")
            query.addButton(withTitle: "删除")
            if query.runModal() == .alertSecondButtonReturn {
                do {
                    try FileManager.default.removeItem(at: entries[picker.indexOfSelectedItem].0)
                    s?.close()
                } catch { NSApp.presentError(error) }
            }
        }
        s.button("恢复为新文稿", s.bounds.width - 155, 138, key: "\r") { [weak s] in
            let (file, record) = entries[picker.indexOfSelectedItem]
            s?.close()
            guard let note = Manuscript.create(record.text, title: "恢复的草稿") else { return }
            // Hand off only after a separately recoverable copy exists.
            if (try? Journal.queue.sync(execute: { try Journal.put(record, at: note.saving.draft) })) != nil {
                try? FileManager.default.removeItem(at: file)
            }
        }
        s.show(parent)
    }
}
