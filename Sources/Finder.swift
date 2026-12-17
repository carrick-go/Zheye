import AppKit

struct Hit {
    let url: URL
    let excerpt: String
    var line: Int?
    var range: NSRange?
    var title: String { url.deletingPathExtension().lastPathComponent }
}
enum Favorites {
    static var paths: [String] { Prefs.get("stars", [String]()) }
    static func has(_ url: URL) -> Bool { paths.contains(url.standardizedFileURL.path) }
    static func toggle(_ url: URL) {
        var values = paths
        let path = url.standardizedFileURL.path
        if values.contains(path) { values.removeAll { $0 == path } } else { values.insert(path, at: 0) }
        Prefs.set("stars", values)
        NotificationCenter.default.post(name: Notification.Name("ZheyeStars"), object: nil)
    }
}

// Incremental, memory-only cache. Never download cloud placeholders for search.
final class FullIndex {
    static let shared = FullIndex()
    private final class ArticleText {
        let text: NSString
        let time: Date
        let bytes: Int
        init(_ data: String, _ file: FolderEntry) {
            text = data as NSString
            time = file.time
            bytes = file.size
        }
    }
    private let cache = NSCache<NSString, ArticleText>()
    let worker = OperationQueue()
    init() {
        cache.totalCostLimit = 48 * 1024 * 1024
        worker.maxConcurrentOperationCount = 1
        worker.qualityOfService = .userInitiated
    }
    private func read(_ f: FolderEntry) -> NSString? {
        let key = f.path as NSString
        if let item = cache.object(forKey: key), item.time == f.time, item.bytes == f.size { return item.text }
        var info = stat()
        guard lstat(f.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_flags & UInt32(SF_DATALESS) == 0,
            let bytes = try? Data(contentsOf: f.url, options: .mappedIfSafe), let article = try? TextFile(bytes: bytes)
        else { return nil }
        let entry = ArticleText(article.text, f)
        if f.size <= 8 * 1024 * 1024 { cache.setObject(entry, forKey: key, cost: entry.text.length * 2) }
        return entry.text
    }
    func query(_ key: String, items: [FolderEntry], drafts: [String: String] = [:], stop: () -> Bool = { false })
        -> [Hit]
    {
        var names = [Hit]()
        var headings = [Hit]()
        var body = [Hit]()
        for f in items {
            if stop() { break }
            let name = f.name.localizedCaseInsensitiveContains(key)
            if name { names.append(Hit(url: f.url, excerpt: f.url.deletingLastPathComponent().path)) }
            guard !key.isEmpty, let text = (drafts[f.path] as NSString?) ?? read(f) else { continue }
            var offset = 0
            var seen = 0
            while offset < text.length && seen < 5 && !stop() {
                let found = text.range(
                    of: key, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                    range: NSRange(location: offset, length: text.length - offset))
                if found.location == NSNotFound { break }
                let r = text.lineRange(for: found)
                let snippet = text.substring(with: r).trimmed
                let start = max(r.location, found.location - 24)
                let excerpt =
                    (start > r.location ? "…" : "")
                    + text.substring(with: NSRange(location: start, length: min(105, r.end - start))).trimmed
                let line = text.substring(to: found.location).utf8.reduce(0) { $1 == 10 ? $0 + 1 : $0 }
                let hit = Hit(url: f.url, excerpt: excerpt, line: line, range: found)
                if snippet.hasPrefix("#") { headings.append(hit) } else { body.append(hit) }
                offset = max(offset + 1, r.end)
                seen += 1
            }
            if names.count + headings.count + body.count >= 250 { break }
        }
        return names + headings + body
    }
}

final class SearchSheet: Sheet, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    let input = NSSearchField(), table = NSTableView()
    var hits = [Hit](), recent = [URL]()
    var root: URL?
    var information = NSTextField(labelWithString: "")
    var open: ((Hit) -> Void)?
    var job: BlockOperation?
    var generation = 0
    var documents = [String: String]()
    var choice: Hit?
    let index = FullIndex.shared
    init(_ desk: Desk) {
        root = desk.canvas.browser.root ?? desk.canvas.file?.deletingLastPathComponent()
        if root == nil, let path = UserDefaults.standard.string(forKey: "ChosenDirectory") {
            root = URL(fileURLWithPath: path)
        }
        recent = NSDocumentController.shared.recentDocumentURLs
        for case let doc as Note in NSDocumentController.shared.documents {
            guard let c = doc.desk?.canvas, let path = c.file?.path, !c.editor.hasMarkedText(), doc.pendingEdits else {
                continue
            }
            documents[path] = c.editor.string
        }
        super.init(
            "快速打开", min(690, max(476, (desk.window?.frame.width ?? 750) - 36)),
            min(486, max(310, (desk.window?.frame.height ?? 620) - 72)))
        let w = bounds.width
        input.placeholderString = "搜索文件名、标题或正文"
        input.font = Ink.font(15)
        input.delegate = self
        input.sendsSearchStringImmediately = true
        put(input, 20, 52, w - 40, 32)
        first = input
        information = caption("", 24, 93, w - 50, 12, false, .secondaryLabelColor)
        let sc = put(NSScrollView(), 20, 119, w - 40, bounds.height - 180)
        sc.hasVerticalScroller = true
        sc.autohidesScrollers = true
        sc.drawsBackground = false
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("match"))
        column.width = w - 66
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .fullWidth
        table.rowHeight = 48
        table.intercellSpacing = NSSize(width: 0, height: 1)
        table.backgroundColor = .clear
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(accept)
        sc.documentView = table
        cancel()
        button("收藏 / 取消收藏", 116, 135) { [weak self] in
            guard let self = self, self.hits.indices.contains(self.table.selectedRow) else { return }
            Favorites.toggle(self.hits[self.table.selectedRow].url)
            self.search()
        }
        button("打开", w - 116, 96, key: "\r") { [weak self] in self?.accept() }
        input.target = self
        input.action = #selector(fieldAction)
        onClose = { [weak self] in
            self?.job?.cancel()
            if let hit = self?.choice { self?.open?(hit) }
        }
        search()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func fieldAction() {
        if NSApp.currentEvent?.type == .keyDown && [36, 76].contains(NSApp.currentEvent!.keyCode) { accept() }
    }
    @objc func accept() {
        guard hits.indices.contains(table.selectedRow) else {
            NSSound.beep()
            return
        }
        choice = hits[table.selectedRow]
        close()
    }
    func controlTextDidChange(_ n: Notification) { search() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        if command == #selector(NSResponder.insertNewline(_:)) {
            accept()
            return true
        }
        if command == #selector(NSResponder.cancelOperation(_:)) {
            close()
            return true
        }
        let delta =
            command == #selector(NSResponder.moveDown(_:)) ? 1 : (command == #selector(NSResponder.moveUp(_:)) ? -1 : 0)
        if delta == 0 || hits.isEmpty { return false }
        select(max(0, min(hits.count - 1, table.selectedRow + delta)))
        return true
    }
    private func select(_ row: Int) {
        guard hits.indices.contains(row) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }
    func display(_ result: [Hit], _ caption: String) {
        hits = result
        information.stringValue = caption
        information.toolTip = root?.path ?? caption
        table.reloadData()
        select(0)
    }
    func search() {
        generation += 1
        job?.cancel()
        let needle = input.stringValue.trimmed
        let urls = Favorites.paths.map { URL(fileURLWithPath: $0) } + recent
        let context = root?.lastPathComponent ?? "请用 ⌥⌘O 打开文件夹"
        var seen = Set<String>()
        let fast = urls.filter {
            seen.insert($0.path).inserted
                && (needle.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(needle))
        }.map {
            Hit(url: $0, excerpt: ($0.deletingLastPathComponent().path))
        }
        if needle.isEmpty {
            display(fast, "收藏与最近打开  ·  " + context)
            return
        }
        guard let folder = root else {
            display(fast, context)
            return
        }
        display(fast, "正在搜索  ·  " + context)
        let gen = generation
        let index = self.index
        let drafts = documents
        let op = BlockOperation()
        job = op
        op.addExecutionBlock { [weak op, weak self] in
            let stop = { op?.isCancelled != false }
            var items = FolderIndex()
            do {
                try items.load(folder, expanded: nil, stop: stop)
                if stop() { return }
                let results = index.query(needle, items: items.articles ?? [], drafts: drafts, stop: stop)
                if stop() { return }
                let files = Set(results.filter { $0.line == nil }.map { $0.url.path })
                let all = results + fast.filter { !files.contains($0.url.path) }
                DispatchQueue.main.async {
                    guard let self = self, self.generation == gen else { return }
                    self.display(
                        all, context + "  ·  " + (all.isEmpty ? "没有匹配的本地文稿" : "显示 \(all.count) 条匹配，↑ ↓ 选择，回车打开"))
                }
            } catch {
                DispatchQueue.main.async {
                    if self?.generation == gen { self?.display(fast, "无法读取此文件夹，请重新选择。") }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { if !op.isCancelled { index.worker.addOperation(op) } }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { hits.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard hits.indices.contains(row) else { return nil }
        let item = hits[row]
        let w = tableColumn?.width ?? 420
        let view = Pane(frame: NSRect(x: 0, y: 0, width: w, height: 48))
        let title = (Favorites.has(item.url) ? "★  " : "") + item.title
        view.caption(title, 10, 4, w - 103, 14, true)
        if let line = item.line {
            view.caption("第 \(line+1) 行", w - 90, 6, 82, 11, false, .secondaryLabelColor).alignment = .right
        }
        view.caption(item.excerpt, 10, 26, w - 22, 12, false, .secondaryLabelColor)
        return view
    }
}
extension Desk {
    @objc func quickOpen(_ sender: Any?) {
        guard let window = window else { return }
        let s = SearchSheet(self)
        s.open = { [weak self] h in self?.openEntry(h.url, hit: h) }
        s.show(window)
    }
    @objc func star(_ sender: Any?) {
        if let url = canvas.file {
            Favorites.toggle(url)
            canvas.browser.refreshStars()
        } else {
            Manuscript.info("请先保存文稿", "保存后可以在快速打开面板中收藏这篇文稿。")
        }
    }
}
extension Canvas {
    func reveal(_ hit: Hit) {
        guard let r = hit.range, let line = hit.line else { return }
        let src = editor.string as NSString
        if mode == .read { switchMode(.write) }
        guard !editor.hasMarkedText(), r.end <= src.length else { return }
        go(line: line, moveCaret: true)
        editor.setSelectedRange(NSRange(location: r.location, length: 0))
        editor.scrollRangeToVisible(r)
        editor.showFindIndicator(for: r)
    }
}
