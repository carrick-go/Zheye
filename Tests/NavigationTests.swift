import AppKit

enum NavigationTests {
    static let check = SelfTests.check
    static func run(_ dir: URL) throws {
        let fm = FileManager.default
        let root = dir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        func wait(_ predicate: () -> Bool) {
            let end = Date(timeIntervalSinceNow: 4)
            while !predicate() && end.timeIntervalSinceNow > 0 {
                _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.002))
            }
        }
        let dc = NSDocumentController.shared
        func sameFile(_ a: URL?, _ b: URL) -> Bool {
            guard let a = a else { return false }
            return a.resolvingSymlinksInPath().path == b.resolvingSymlinksInPath().path
        }
        let first = try dc.openUntitledDocumentAndDisplay(false) as! Note
        if first.windowControllers.isEmpty { first.makeWindowControllers() }
        let desk = first.windowControllers[0] as! Desk
        let original = desk.window!
        let c = desk.canvas
        let b = c.browser
        let topic = try FolderIndex.create("旅行", in: root, folder: true)
        let child = try FolderIndex.create("照片", in: topic, folder: true)
        let bridge = try FolderIndex.create("木桥", in: child, folder: false)
        try Data("桥下有鱼".utf8).write(to: bridge)
        var notes = [URL]()
        for n in 0..<60 {
            let url = try FolderIndex.named("随笔\(n)", in: root, folder: false)
            let sample = "# 随笔 \(n)\n\n第 \(n) 次出发\n\n" + String(repeating: "从早上到晚上，**再看一次海**。\n\n", count: 20)
            try Data(sample.utf8).write(to: url)
            notes.append(url)
        }
        c.selectPanel(.files, root: root)
        wait { b.visible.count == 61 }
        check(b.visible.count == 61 && b.loadedFolders == 1, "tree reads only the root directory")
        b.activate(b.visible[0])
        wait { b.visible.count == 62 }
        check(b.visible.count == 62 && b.loadedFolders == 2, "expand loads exactly one child")
        let firstScans = b.scanCount
        b.activate(b.visible[0])
        b.activate(b.visible[0])
        check(b.visible.count == 62 && b.scanCount == firstScans, "repeat expand uses cached folder")
        func search(_ q: String) {
            b.filter.stringValue = q
            b.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: b.filter))
        }
        search("木桥")
        wait { b.visible.count == 1 }
        check(b.visible.first?.url == bridge, "search reaches collapsed directories")
        search("")
        c.selectPanel(.articles, root: root)
        wait { b.visible.count == 61 }
        let scans = b.scanCount
        check(b.visible.count == 61 && b.loadedFolders == 3, "article index includes nested files")
        wait { b.visible.first?.preview != nil }
        let count = b.visible.filter { $0.preview != nil }.count
        check(count > 0 && count < 25, "only nearby summaries are loaded")
        c.selectPanel(.articles, root: root)
        check(b.visible.count == 61 && b.scanCount == scans, "reselecting never flashes empty or rescans")
        search("丢弃旧关键词")
        search("桥下有鱼")
        wait { b.visible.count == 1 }
        check(b.visible.first?.url == bridge, "latest summary search wins")
        search("随笔")
        wait { b.visible.count == 60 }
        b.scroller.contentView.scroll(to: NSPoint(x: 0, y: 936))
        b.scroller.reflectScrolledClipView(b.scroller.contentView)
        let y = b.scroller.contentView.bounds.minY
        let frame = original.frame
        check(y > 0, "sidebar scrolled to middle")
        var times = [Double]()
        func open(_ url: URL) {
            let t = ProcessInfo.processInfo.systemUptime
            desk.openEntry(url)

            wait { !desk.opening }
            times.append((ProcessInfo.processInfo.systemUptime - t) * 1000)
        }
        var failures = 0
        desk.onOpenError = { _ in failures += 1 }
        open(notes[1])

        check(
            sameFile(c.file, notes[1]) && c.editor.string.hasPrefix("# 随笔 1\n") && desk.window === original,
            "sidebar open replaces blank document in place")
        for n in 2...12 { open(notes[n]) }
        print("SWITCH_MS", times.map { Int($0.rounded()) })
        check(
            desk.window === original && original.frame == frame && b.scroller.contentView.bounds.minY == y
                && b.filter.stringValue == "随笔", "same window frame, filter and scroll across 12 notes")
        check(b.scanCount == scans && b.visible.count == 60, "no directory scans across 12 notes")
        check(
            dc.documents.filter { sameFile($0.fileURL?.deletingLastPathComponent(), root) }.count == 1,
            "one live document after repeated clean switches")
        check(
            sameFile(c.file, notes[12]) && c.editor.string.hasPrefix("# 随笔 12\n") && !original.isDocumentEdited,
            "latest title and clean state")
        c.switchMode(.read)
        c.readScroll.contentView.scroll(to: NSPoint(x: 0, y: 120))
        open(notes[20])
        check(
            c.mode == .read && c.reader.string.contains("随笔 20") && c.readScroll.contentView.bounds.minY == 0,
            "article opens in reading mode at the top")
        c.switchMode(.write)
        check(
            c.editor.string.contains("第 20 次出发") && c.editor.undoManager === (desk.document as? Note)?.undoManager,
            "new file keeps separate editing history")
        desk.openEntry(notes[25])
        desk.openEntry(notes[26])
        desk.openEntry(notes[27])
        wait { !desk.opening }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.12))
        check(
            sameFile(c.file, notes[27]) && c.editor.string.hasPrefix("# 随笔 27\n"),
            "rapid clicks show only the last request")
        let current = desk.document as! Note
        let invalid = root.appendingPathComponent("invalid.md")
        try Data([255, 254, 0]).write(to: invalid)
        let previous = c.editor.string
        open(invalid)
        check(
            failures == 1 && sameFile(c.file, notes[27]) && c.editor.string == previous
                && b.scroller.contentView.bounds.minY == y, "failed opens preserve the page and sidebar")
        try fm.removeItem(at: invalid)
        desk.openEntry(notes[29])
        desk.openEntry(notes[27])
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        check(
            sameFile(c.file, notes[27]) && desk.document as? Note === current,
            "click current document cancels pending navigation")
        c.editor.insertText("这份草稿没有保存", replacementRange: c.editor.selectedRange())
        c.editor.breakUndoCoalescing()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        check(current.isDocumentEdited, "active file tracks new edits")
        let draft = c.editor.string
        open(notes[30])
        let second = dc.document(for: notes[30]) as? Note
        let other = second?.windowControllers.first as? Desk
        check(
            sameFile(c.file, notes[27]) && c.editor.string == draft && current.isDocumentEdited
                && sameFile(other?.canvas.file, notes[30]), "unsaved document survives next open in separate tab")
        check(
            other?.canvas.browser.visible.count == 60 && other?.canvas.browser.filter.stringValue == "随笔"
                && other?.canvas.browser.scroller.contentView.bounds.minY == y,
            "separate tab inherits filtered sidebar")
        let disk = try String(contentsOf: notes[27], encoding: .utf8)
        check(!disk.contains("这份草稿没有保存"), "navigation never writes to disk")
        desk.openEntry(notes[31], newTab: true)
        wait { !desk.opening }
        check(dc.document(for: notes[31]) != nil && c.editor.string == draft, "explicit new tab leaves draft intact")
        b.reload()
        check(b.visible.count == 60, "refresh preserves current rows")
        current.updateChangeCount(.changeCleared)
        for d in dc.documents where sameFile(d.fileURL?.deletingLastPathComponent(), root) { d.close() }
    }
}
