import AppKit
import CoreText

enum InputTests {
    static func run(_ dir: URL) throws {
        let doc = try NSDocumentController.shared.openUntitledDocumentAndDisplay(false) as! Note
        if doc.windowControllers.isEmpty { doc.makeWindowControllers() }
        let desk = doc.windowControllers[0] as! Desk
        let c = desk.canvas
        let e = c.editor
        let win = desk.window!
        win.makeFirstResponder(e)
        let body = """
            # 山海之间的周末

            清晨沿海边的栈道出发，去码头看看停泊的渔船，吹一吹海风。

            ## 出发之前

            准备一份拍摄清单。带上 **相机和镜头**，还要记得给电池充电，整理存储卡。

            ## 记录今天的风景


            不远处有人在钓鱼，海鸥在空中盘旋。阳光照亮了每一朵浪花。

            - 记录 **清晨的海面** 和远处的帆船
            - 收好背包，继续沿着小路往山上走

            ## 整理照片

            在 Mac 上用 `Finder` 整理照片，给每个文件夹标上日期。

            > 今天不用赶路，慢慢看海。

            | 时间 | 事项 |
            | --- | --- |
            | 上午 | 拍照 |
            | 下午 | 看海 |

            希望下次也能看到这样的好天气。
            """
        let loc = (body as NSString).range(of: "\n\n\n").location + 1
        let empty = NSRange(location: NSNotFound, length: 0)
        let layout = e.layoutManager!
        // Checking the Unicode string or just a nonzero glyph is not enough. A glyph
        // ID left over from a CJK fallback font can draw a Latin letter in a different
        // font. Validate each actual Han glyph against the font of its final text run.
        func verifyDisplay(_ tag: String) {
            layout.ensureLayout(for: e.textContainer!)
            let s = e.string as NSString
            var checked = 0
            var errors = 0
            for i in 0..<s.length {
                var ch = s.character(at: i)
                guard (0x4e00...0x9fff).contains(ch) else { continue }
                checked += 1
                let font = e.textStorage!.attribute(.font, at: i, effectiveRange: nil) as! NSFont
                let glyph = layout.cgGlyph(at: layout.glyphIndexForCharacter(at: i))
                var expected: CGGlyph = 0
                let ok = CTFontGetGlyphsForCharacters(font as CTFont, &ch, &expected, 1)
                if !ok || expected != glyph || glyph == 0 { errors += 1 }
            }
            SelfTests.check(checked > 0 && errors == 0, "\(tag) · \(errors) wrong glyphs out of \(checked)")
        }
        func mark(_ spelling: String) {
            e.setMarkedText(
                spelling, selectedRange: NSRange(location: spelling.utf16.count, length: 0), replacementRange: empty)
        }
        func compose(_ keys: [String], _ value: String, full: Bool = false, explicit: Bool = false) {
            for key in keys { mark(key) }
            if full { e.updateStyles(all: true) }
            e.insertText(value, replacementRange: explicit ? e.markedRange() : empty)
        }
        WritingOption.typewriter.enabled = true
        WritingOption.focus.enabled = true
        defer {
            WritingOption.focus.enabled = false
            WritingOption.typewriter.enabled = false
        }
        c.load(body, url: nil)
        c.layoutSubtreeIfNeeded()
        let pos = NSRange(location: loc, length: 0)
        e.setSelectedRange(pos)
        c.centerCaret()
        try snapshot(c, "input-before")
        verifyDisplay("before composition")
        mark("d")
        mark("da")
        SelfTests.check(
            e.hasMarkedText() && e.markedRange() == NSRange(location: loc, length: 2), "pinyin stays marked")
        e.insertText("大", replacementRange: empty)
        c.centerCaret()
        try snapshot(c, "input-after")
        let exp = (body as NSString).replacingCharacters(in: pos, with: "大")
        SelfTests.check(e.string == exp && !e.hasMarkedText(), "committing 大 preserves surrounding Markdown")
        let uti = "net.daringfireball.markdown"
        let saved = try doc.data(ofType: uti)
        SelfTests.check(saved == Data(exp.utf8), "UTF-8 file matches original plus 大")
        let url = dir.appendingPathComponent("中文输入测试.md")
        try doc.write(to: url, ofType: uti)
        let reopened = try Note(contentsOf: url, ofType: uti)
        let bytes = try reopened.data(ofType: uti)
        SelfTests.check(saved == bytes, "Chinese input save and reopen is lossless")
        verifyDisplay("typewriter with focus after committing 大")
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        verifyDisplay("after deferred layout")
        SelfTests.check(
            abs(c.writeScroll.contentView.bounds.midY - e.lineForCaret.midY) < 2, "centred after Chinese composition")
        c.switchMode(.read)
        SelfTests.check(
            c.reader.string.contains("大") && c.reader.string.contains("山海之间"), "reading view after Chinese input")
        c.switchMode(.write)
        compose(["h", "ha", "hai"], "海", explicit: true)
        compose(["h", "he", "hen"], "很")
        compose(["m", "me", "mei"], "美", full: true)
        let sentence = (body as NSString).replacingCharacters(in: pos, with: "大海很美")
        SelfTests.check(e.string == sentence, "successive pinyin commits preserve all surrounding lines")
        verifyDisplay("full restyle requested during composition")
        WritingOption.focus.enabled = false
        let replacing = (sentence as NSString).range(of: "很美")
        e.setSelectedRange(replacing)
        compose(["y", "yi", "yiwang", "yiwangwuj", "yiwangwuji"], "一望无际")
        SelfTests.check(
            e.string == (sentence as NSString).replacingCharacters(in: replacing, with: "一望无际"),
            "replace selection using IME")
        verifyDisplay("typewriter without focus")
        c.switchMode(.source)
        compose(["y", "ya", "yan"], "呀", full: true)
        verifyDisplay("source mode with deferred full restyle")
        c.switchMode(.write)
        verifyDisplay("back to writing")
        WritingOption.typewriter.enabled = false
        e.setSelectedRange(NSRange(location: loc, length: 0))
        compose(["j", "ji", "jin", "jin'tian"], "今天")
        verifyDisplay("ordinary writing mode")
        let manager = doc.undoManager!
        e.breakUndoCoalescing()
        manager.removeAllActions()
        manager.groupsByEvent = false
        let beforeUndo = e.string
        manager.beginUndoGrouping()
        compose(["k", "ka", "kai", "kai'xin"], "开心")
        e.breakUndoCoalescing()
        manager.endUndoGrouping()
        let afterUndo = e.string
        manager.undo()
        SelfTests.check(e.string == beforeUndo && beforeUndo != afterUndo, "undo IME input")
        verifyDisplay("after undo")
        manager.redo()
        SelfTests.check(e.string == afterUndo, "redo IME input")
        verifyDisplay("after redo")
        manager.removeAllActions()
        manager.groupsByEvent = true
        WritingOption.typewriter.enabled = true
        WritingOption.focus.enabled = true
        let side = String(repeating: "## 章节\n\n相机 📷 与 **背包** 以及 `旅行日记`。\n\n", count: 200)
        let long = side + "\n" + side
        c.load(long, url: nil)
        e.setSelectedRange(NSRange(location: side.utf16.count, length: 0))
        c.centerCaret()
        for _ in 0..<5 { compose(["z", "zh", "zhon", "zhong", "zhong'wen"], "中文") }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        SelfTests.check(e.string == side + "中文中文中文中文中文\n" + side, "five multi-key commits in 1600 lines with emoji")
        verifyDisplay("long document above and below composition")
        SelfTests.check(
            abs(c.writeScroll.contentView.bounds.midY - e.lineForCaret.midY) < 2,
            "typewriter stays centred in long document")
    }
}
