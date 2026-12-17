import AppKit

struct GridData {
    var cells: [[String]]
    var align: [String]
    let range: NSRange
    let newline: Bool
    var columns: Int { align.count }
    static func split(_ text: String) -> [String]? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix("|"), line.hasSuffix("|"), line.count > 2 else { return nil }
        var row = [String]()
        var cell = ""
        var slash = false
        for ch in line.dropFirst().dropLast() {
            if slash {
                if ch != "|" { cell.append("\\") }
                cell.append(ch)
                slash = false
            } else if ch == "\\" {
                slash = true
            } else if ch == "|" {
                row.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                cell.append(ch)
            }
        }
        if slash { cell.append("\\") }
        row.append(cell.trimmingCharacters(in: .whitespaces))
        return row
    }
    static func parse(_ text: NSString, at index: Int) -> GridData? {
        var r = text.lineRange(for: NSRange(location: min(index, text.length), length: 0))
        guard split(text.substring(with: r)) != nil else { return nil }
        while r.location > 0 {
            let before = text.lineRange(for: NSRange(location: r.location - 1, length: 0))
            guard split(text.substring(with: before)) != nil else { break }
            r = NSUnionRange(before, r)
        }
        while r.end < text.length {
            let after = text.lineRange(for: NSRange(location: r.end, length: 0))
            guard split(text.substring(with: after)) != nil else { break }
            r = NSUnionRange(r, after)
        }
        let block = text.substring(with: r)
        var rows = block.split(separator: "\n").compactMap { split(String($0)) }
        guard rows.count >= 2, let width = rows.first?.count, width > 0, rows.allSatisfy({ $0.count == width }),
            rows[1].allSatisfy({ $0.range(of: #"^:?-+:?$"#, options: .regularExpression) != nil })
        else { return nil }
        let align = rows.remove(at: 1)
        return GridData(cells: rows, align: align, range: r, newline: block.hasSuffix("\n"))
    }
    var output: String {
        var rows = cells
        rows.insert(align, at: 1)
        return rows.map { row in
            "| "
                + row.map { $0.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }
                .joined(separator: " | ") + " |"
        }.joined(separator: "\n") + (newline ? "\n" : "")
    }
}

private final class CellField: NSTextField {
    var focus: () -> Void = {}
    override func mouseDown(with event: NSEvent) {
        focus()
        super.mouseDown(with: event)
    }
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { focus() }
        return ok
    }
}
final class GridSheet: Sheet {
    var grid: GridData
    let sc = NSScrollView(), body = Pane()
    var boxes = [[NSTextField]]()
    var spot = (1, 0)
    var apply: ((GridData) -> Void)?
    init(_ data: GridData, width: CGFloat = 680, height: CGFloat = 416) {
        grid = data
        super.init("编辑表格", width, height)
        caption("点击单元格编辑，按 Tab 跳到下一格", 23, 46, width - 42, 12, false, .secondaryLabelColor)
        let actions = ["＋ 行", "− 行", "＋ 列", "− 列"]
        for (i, title) in actions.enumerated() {
            put(Action(title) { [weak self] in self?.mutate(i) }, 18 + CGFloat(i) * 74, 70, 74, 30)
        }
        put(
            Choices(["当前列对齐", "左对齐", "居中", "右对齐"], 0) { [weak self] index in
                guard let self = self, index > 0 else { return }
                self.grid.align[min(self.spot.1, self.grid.columns - 1)] = ["---", ":---", ":---:", "---:"][index]
                self.reflectAlignment()
            }, width - 153, 72, 132)
        put(sc, 22, 110, width - 44, height - 169)
        sc.hasHorizontalScroller = true
        sc.hasVerticalScroller = true
        sc.autohidesScrollers = true
        sc.documentView = body
        sc.borderType = .bezelBorder
        NotificationCenter.default.addObserver(
            self, selector: #selector(editing(_:)), name: NSControl.textDidBeginEditingNotification, object: nil)
        cancel()
        button("应用", width - 111, key: "\r") { [weak self] in
            guard let self = self else { return }
            self.readFields()
            self.close()
            self.apply?(self.grid)
        }
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc func editing(_ n: Notification) {
        guard let f = n.object as? NSTextField, f.superview === body else { return }
        spot = (f.tag / grid.columns, f.tag % grid.columns)
    }
    func readFields() {
        panel?.makeFirstResponder(nil)
        grid.cells = boxes.map { $0.map { $0.stringValue } }
    }
    func mutate(_ i: Int) {
        readFields()
        let row = min(spot.0, grid.cells.count - 1)
        let col = min(spot.1, grid.columns - 1)
        switch i {
        case 0:
            guard grid.columns * (grid.cells.count + 1) <= 1500 else {
                NSSound.beep()
                return
            }
            grid.cells.insert(Array(repeating: "", count: grid.columns), at: row + 1)
            spot = (row + 1, col)
        case 1:
            guard row > 0 && grid.cells.count > 1 else {
                NSSound.beep()
                return
            }
            grid.cells.remove(at: row)
            spot = (min(row, grid.cells.count - 1), col)
        case 2:
            guard (grid.columns + 1) * grid.cells.count <= 1500 else {
                NSSound.beep()
                return
            }
            for r in grid.cells.indices { grid.cells[r].insert("", at: col + 1) }
            grid.align.insert("---", at: col + 1)
            spot = (row, col + 1)
        default:
            guard grid.columns > 1 else {
                NSSound.beep()
                return
            }
            for r in grid.cells.indices { grid.cells[r].remove(at: col) }
            grid.align.remove(at: col)
            spot = (row, min(col, grid.columns - 1))
        }
        rebuild()
        let next = boxes[spot.0][spot.1]
        panel?.makeFirstResponder(next)
        next.scrollToVisible(next.bounds)
    }
    func reflectAlignment() {
        for row in boxes {
            for (i, field) in row.enumerated() {
                let x = grid.align[i]
                field.alignment = x.hasSuffix(":") ? (x.hasPrefix(":") ? .center : .right) : .left
            }
        }
    }
    func rebuild() {
        body.subviews.forEach { $0.removeFromSuperview() }
        boxes = []
        let width = max(139, floor((sc.frame.width - 20) / CGFloat(grid.columns)))
        body.frame = NSRect(x: 0, y: 0, width: width * CGFloat(grid.columns), height: CGFloat(grid.cells.count) * 33)
        var previous: NSTextField?
        for (i, row) in grid.cells.enumerated() {
            var fields = [NSTextField]()
            for (j, text) in row.enumerated() {
                let f = body.put(CellField(string: text), CGFloat(j) * width, CGFloat(i) * 33, width, 33)
                f.font = Ink.font(13, i == 0 ? .semibold : .regular)
                if i == 0 { f.backgroundColor = Ink.wash }
                f.tag = i * grid.columns + j
                f.focus = { [weak self] in self?.spot = (i, j) }
                f.setAccessibilityLabel("第 \(i+1) 行第 \(j+1) 列")
                f.cell?.isScrollable = true
                f.cell?.wraps = false
                previous?.nextKeyView = f
                previous = f
                fields.append(f)
            }
            boxes.append(fields)
        }
        reflectAlignment()
        first = boxes[min(spot.0, boxes.count - 1)][min(spot.1, grid.columns - 1)]
    }
}

extension Desk {
    @objc func tableEditor(_ sender: Any?) {
        openTable(at: canvas.editor.selectedRange().location)
    }
    func openTable(at offset: Int) {
        guard canvas.mode != .read, let win = window, !canvas.editor.hasMarkedText() else { return }
        let e = canvas.editor
        let original = e.string
        let raw = original as NSString
        var data = GridData.parse(raw, at: offset)
        if data == nil {
            let here = raw.lineRange(for: NSRange(location: min(offset, raw.length), length: 0))
            if raw.substring(with: here).trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                Manuscript.info("这张表格需要在源码中编辑", "请检查表头分隔线、每行列数及左右两边的竖线。原文保持不变。")
                return
            }
            let selected = raw.substring(with: e.selectedRange())
            var rows = selected.components(separatedBy: "\n").map { $0.components(separatedBy: "\t") }
            if selected.isEmpty { rows = [["项目", "内容"], ["", ""]] }
            let columns = rows.map(\.count).max() ?? 1
            guard rows.count * columns <= 1500 else {
                NSSound.beep()
                return
            }
            if rows.count == 1 { rows.append([]) }
            let filled = rows.map { $0 + Array(repeating: "", count: columns - $0.count) }
            data = GridData(
                cells: filled, align: Array(repeating: "---", count: columns), range: e.selectedRange(), newline: true)
        }
        guard let value = data, value.columns * value.cells.count <= 1500 else {
            Manuscript.info("表格较大", "超过 1500 个单元格时请使用源码编辑。")
            return
        }
        let sheet = GridSheet(
            value, width: min(740, max(480, win.frame.width - 25)), height: min(452, max(310, win.frame.height - 72)))
        sheet.apply = { [weak e, weak win] g in
            guard let e = e, original == e.string, !e.hasMarkedText() else {
                NSSound.beep()
                return
            }
            let pad = g.range.location > 0 && raw.character(at: g.range.location - 1) != 10 ? "\n\n" : ""
            win?.makeFirstResponder(e)
            e.breakUndoCoalescing()
            e.performEdit(Edit(g.range, pad + g.output))
            e.breakUndoCoalescing()
        }
        sheet.show(win)
    }
}
