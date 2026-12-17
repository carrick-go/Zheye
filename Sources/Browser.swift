import AppKit

enum PanelTab: Int, CaseIterable {
    case files, articles, outline
    var name: String { ["文件树", "文章", "大纲"][rawValue] }
}
struct FolderEntry {
    let url: URL
    let name: String
    let path: String
    let folder: Bool
    let depth: Int
    let time: Date
    let size: Int

    // Only the rows on screen, or an explicit summary search, read file contents.
    private final class Preview {
        let date: Date
        let size: Int
        let text: String
        init(_ entry: FolderEntry, _ value: String) {
            date = entry.time
            size = entry.size
            text = value
        }
    }
    private static let memo: NSCache<NSString, Preview> = {
        let cache = NSCache<NSString, Preview>()
        cache.countLimit = 4096
        return cache
    }()
    var preview: String? {
        guard let item = Self.memo.object(forKey: path as NSString), item.date == time, item.size == size else {
            return nil
        }
        return item.text
    }
    func summary() -> String {
        guard !folder else { return "" }
        if let existing = preview { return existing }
        var info = stat()
        // Skip cloud placeholders, symlinks and non-regular items even if the
        // provider changed their state since the directory was enumerated.
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
            info.st_flags & UInt32(SF_DATALESS) == 0,
            let handle = try? FileHandle(forReadingFrom: url)
        else { return "" }
        defer { try? handle.close() }
        var value = ""
        if let bytes = try? handle.read(upToCount: 1400) {
            let marks = CharacterSet(charactersIn: " \t#>*-`\u{feff}")
            let lines = String(decoding: bytes, as: UTF8.self).split(whereSeparator: \.isNewline).lazy.map {
                String($0).trimmingCharacters(in: marks)
            }.filter { !$0.isEmpty }
            value = String(lines.prefix(3).joined(separator: "  ").prefix(115))
        }
        Self.memo.setObject(Preview(self, value), forKey: path as NSString)
        return value
    }
}

// An immutable snapshot while displayed. Background operations extend their own
// copy; navigating between documents can share the existing arrays unchanged.
struct FolderIndex {
    static let types: Set<String> = ["md", "markdown", "mdown", "mkd"]
    private var folders = [String: [FolderEntry]]()
    private(set) var tree: [FolderEntry]?
    private(set) var articles: [FolderEntry]?
    var directoryCount: Int { folders.count }
    private static func list(_ url: URL, _ depth: Int, stop: () -> Bool) throws -> [FolderEntry] {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey,
        ]
        var result = [FolderEntry]()
        let contents = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        for child in contents {
            if stop() { return [] }
            guard let values = try? child.resourceValues(forKeys: keys), values.isSymbolicLink != true else {
                continue
            }
            let directory = values.isDirectory == true
            if directory {
                if (try? child.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { continue }
            } else if values.isRegularFile != true || !types.contains(child.pathExtension.lowercased()) {
                continue
            }
            result.append(
                FolderEntry(
                    url: child, name: child.lastPathComponent, path: child.path, folder: directory, depth: depth,
                    time: values.contentModificationDate ?? .distantPast, size: values.fileSize ?? 0))
        }
        result.sort { a, b in
            a.folder == b.folder ? a.name.localizedStandardCompare(b.name) == .orderedAscending : a.folder
        }
        return result
    }

    // nil requests a complete index (article view or search). A tree needs
    // only its root and expanded branches, even for a huge notes directory.
    mutating func load(_ root: URL, expanded: Set<String>?, stop: () -> Bool = { false }) throws {
        var all = [FolderEntry]()
        func visit(_ url: URL, _ depth: Int) throws {
            if stop() || depth > 80 { return }
            let path = url.path
            if folders[path] == nil {
                do { folders[path] = try Self.list(url, depth, stop: stop) } catch {
                    if depth == 0 { throw error }
                    folders[path] = []
                }
            }
            let children = folders[path] ?? []
            for entry in children {
                if stop() { return }
                if expanded == nil { all.append(entry) }
                if entry.folder && (expanded?.contains(entry.path) ?? true) { try visit(entry.url, depth + 1) }
            }
        }
        try visit(root, 0)
        if expanded == nil && !stop() {
            tree = all
            articles = all.filter { !$0.folder }.sorted {
                if $0.time != $1.time { return $0.time > $1.time }
                if $0.name == $1.name { return $0.path < $1.path }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
    }
    func rows(_ root: URL, expanded: Set<String>) -> [FolderEntry]? {
        guard let first = folders[root.path] else { return nil }
        if expanded.isEmpty { return first }
        var result = [FolderEntry]()
        func visit(_ entries: [FolderEntry]) -> Bool {
            for entry in entries {
                result.append(entry)
                if entry.folder && entry.depth < 80 && expanded.contains(entry.path) {
                    guard let sub = folders[entry.path], visit(sub) else { return false }
                }
            }
            return true
        }
        return visit(first) ? result : nil
    }
    static func matches(_ entries: [FolderEntry], query: String, includeText: Bool, stop: () -> Bool = { false })
        -> [FolderEntry]
    {
        guard !query.isEmpty else { return entries }
        var result = [FolderEntry]()
        for entry in entries {
            if stop() { break }
            if entry.name.localizedCaseInsensitiveContains(query)
                || (includeText && entry.summary().localizedCaseInsensitiveContains(query))
            {
                result.append(entry)
            }
        }
        return result
    }
    static func named(_ name: String, in dir: URL, folder: Bool) throws -> URL {
        var value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || value.hasPrefix(".") || value.contains("/") || value.contains(":") || value.contains("\0") {
            throw ZYError("请使用有效名称，不能以点开头或包含斜杠、冒号。")
        }
        if !folder && !types.contains((value as NSString).pathExtension.lowercased()) { value += ".md" }
        let url = dir.appendingPathComponent(value, isDirectory: folder)
        if FileManager.default.fileExists(atPath: url.path) { throw ZYError("这个名称已经存在，请换一个名称。") }
        return url
    }
    static func create(_ name: String, in dir: URL, folder: Bool) throws -> URL {
        let url = try named(name, in: dir, folder: folder)
        if folder {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        } else {
            try Data().write(to: url, options: .withoutOverwriting)
        }
        return url
    }
}
struct ZYError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private final class BrowserRows: NSView {
    weak var panel: FolderBrowser?
    override var isFlipped: Bool { true }
    private var hover: Int = -1
    private var area: NSTrackingArea?
    private var row: CGFloat { panel?.articles == true ? 78 : 30 }
    func resize() {
        let size = NSSize(
            width: superview?.bounds.width ?? 216,
            height: max(superview?.bounds.height ?? 180, CGFloat(panel?.visible.count ?? 0) * row + 9))
        if frame.size != size { setFrameSize(size) }
    }
    private func label(_ text: String, _ rect: NSRect, _ font: NSFont, _ color: NSColor, wrap: Bool = false) {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = wrap ? .byWordWrapping : .byTruncatingTail
        p.lineSpacing = 1
        (text as NSString).draw(
            with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let panel = panel else { return }
        if panel.visible.isEmpty {
            label(
                panel.empty, NSRect(x: 16, y: 18, width: bounds.width - 32, height: 105), Ink.font(12), Ink.muted,
                wrap: true)
            return
        }
        let lo = max(0, Int(dirtyRect.minY / row) - 1)
        let hi = min(panel.visible.count, Int(dirtyRect.maxY / row) + 1)
        guard lo < hi else { return }
        for index in lo..<hi {
            let e = panel.visible[index]
            let active = panel.currentPath == e.path
            let r = NSRect(x: 8, y: CGFloat(index) * row + 2, width: bounds.width - 16, height: row - 1)
            if active || index == hover {
                (active ? Ink.wash : Ink.hairline.withAlphaComponent(0.48)).setFill()
                NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7).fill()
            }
            let color = active ? Ink.accent : Ink.text
            if panel.articles {
                let t = (Favorites.has(e.url) ? "★  " : "") + e.url.deletingPathExtension().lastPathComponent
                label(
                    t, NSRect(x: 18, y: r.minY + 8, width: r.width - 20, height: 19), Ink.font(13, .semibold), color)
                let preview = e.preview ?? ""
                let caption = preview.isEmpty ? e.name : preview
                label(
                    caption, NSRect(x: 18, y: r.minY + 28, width: r.width - 20, height: 33), Ink.font(11.5),
                    Ink.muted, wrap: true)
                if !active {
                    Ink.hairline.setFill()
                    NSRect(x: 17, y: r.maxY - 1, width: r.width - 18, height: 0.5).fill()
                }
            } else {
                let x = 17 + min(CGFloat(panel.filter.stringValue.isEmpty ? e.depth : 0) * 13, bounds.width * 0.38)
                func symbol(_ icon: String, _ x: CGFloat, _ width: CGFloat, _ tint: NSColor) {
                    guard
                        let image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
                            .withSymbolConfiguration(.init(paletteColors: [tint]))
                    else { return }
                    let size = image.size
                    let k = min(width / max(1, size.width), 16 / max(1, size.height))
                    let rect = NSRect(
                        x: x, y: r.midY - size.height * k / 2, width: size.width * k, height: size.height * k)
                    image.draw(
                        in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
                if e.folder {
                    symbol(panel.expanded.contains(e.path) ? "chevron.down" : "chevron.right", x, 10, Ink.dim)
                }
                symbol(
                    e.folder ? "folder.fill" : (Favorites.has(e.url) ? "star.fill" : "doc.text"), x + 14, 16,
                    e.folder || active ? Ink.accent : Ink.dim)
                label(
                    e.name, NSRect(x: x + 36, y: r.minY + 6, width: max(12, bounds.width - x - 50), height: 19),
                    Ink.font(12.5, e.folder || active ? .medium : .regular), color)
            }
        }
    }
    override func updateTrackingAreas() {
        if let old = area { removeTrackingArea(old) }
        let next = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited],
            owner: self, userInfo: nil)
        addTrackingArea(next)
        area = next
        super.updateTrackingAreas()
    }
    private func rowIndex(_ event: NSEvent) -> Int { Int(convert(event.locationInWindow, from: nil).y / row) }
    override func mouseMoved(with event: NSEvent) {
        let i = rowIndex(event)
        if i != hover {
            invalidate(hover)
            hover = i
            invalidate(hover)
        }
    }
    override func mouseExited(with event: NSEvent) {
        invalidate(hover)
        hover = -1
    }
    func invalidate(_ i: Int) {
        if i >= 0 { setNeedsDisplay(NSRect(x: 0, y: CGFloat(i) * row, width: bounds.width, height: row + 2)) }
    }
    override func mouseDown(with event: NSEvent) {
        let i = rowIndex(event)
        guard let panel = panel, panel.visible.indices.contains(i) else { return }
        if event.clickCount == 1 { panel.activate(panel.visible[i], newTab: event.modifierFlags.contains(.command)) }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let panel = panel else { return nil }
        let i = rowIndex(event)
        return panel.actions(panel.visible.indices.contains(i) ? panel.visible[i] : nil)
    }
}

final class FolderBrowser: NSView, NSSearchFieldDelegate {
    override var isFlipped: Bool { true }
    private let title = NSButton(), plus = NSButton(), refresh = NSButton()
    let choose = NSButton(title: "打开文件夹…", target: nil, action: nil)
    let filter = NSSearchField()
    let scroller = NSScrollView()
    private let rows = BrowserRows()
    private let queue = OperationQueue()
    var expanded = Set<String>()
    var current: URL? {
        didSet {
            currentPath = current?.path
            if oldValue != current { rows.needsDisplay = true }
        }
    }
    fileprivate private(set) var currentPath: String?
    private(set) var root: URL?
    private(set) var articles = false
    private(set) var visible = [FolderEntry]()
    private var index = FolderIndex()
    private var generation = 0
    private var fullScanPending = false
    private var stale = false
    private var lastScan = Date.distantPast
    private let previewQueue = OperationQueue(), searchQueue = OperationQueue()
    private var previewWork: DispatchWorkItem?, searchWork: DispatchWorkItem?
    private var viewRevision = 0
    private var offsets = [Bool: CGFloat]()
    private var savedQueries = [Bool: String]()
    private var pendingOffset: CGFloat?
    private var query: String { filter.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    var loadedFolders: Int { index.directoryCount }
    private(set) var scanCount = 0
    var openTab: ((URL) -> Void)?
    var selectedFolder: ((URL) -> Void)?

    var empty = "文件夹中还没有 Markdown 文档"
    var openFile: ((URL) -> Void)?
    override init(frame: NSRect) {
        super.init(frame: frame)
        queue.maxConcurrentOperationCount = 2
        previewQueue.maxConcurrentOperationCount = 1
        previewQueue.qualityOfService = .userInitiated
        searchQueue.maxConcurrentOperationCount = 1
        searchQueue.qualityOfService = .utility
        queue.qualityOfService = .userInitiated
        for v in [scroller, title, plus, refresh, filter, choose] { addSubview(v) }
        for (button, icon, caption, action) in [
            (title, "folder", "切换文件夹", #selector(pick)), (plus, "plus", "新建文档或文件夹", #selector(addItem)),
            (refresh, "arrow.clockwise", "刷新文件", #selector(reload)),
        ] {
            button.isBordered = false
            button.image = NSImage(systemSymbolName: icon, accessibilityDescription: caption)
            button.contentTintColor = Ink.muted
            button.toolTip = caption
            button.target = self
            button.action = action
            button.title = ""
            button.imagePosition = .imageOnly
        }
        title.imagePosition = .imageLeading
        title.alignment = .left
        title.font = Ink.font(13, .medium)
        title.cell?.lineBreakMode = .byTruncatingMiddle
        choose.target = self
        choose.action = #selector(pick)
        choose.bezelStyle = .rounded
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshStars), name: Notification.Name("ZheyeStars"), object: nil)
        filter.placeholderString = "搜索文件名"
        filter.delegate = self
        rows.panel = self
        rows.autoresizingMask = [.width]
        scroller.documentView = rows
        scroller.hasVerticalScroller = true
        scroller.autohidesScrollers = true
        scroller.drawsBackground = false
        scroller.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(schedulePreviews), name: NSView.boundsDidChangeNotification,
            object: scroller.contentView)
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowActivated(_:)), name: NSWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(folderWasChanged), name: .libraryFolderChanged, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(activated), name: NSApplication.didBecomeActiveNotification, object: nil)
        state()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit {
        queue.cancelAllOperations()
        previewQueue.cancelAllOperations()
        searchQueue.cancelAllOperations()
        previewWork?.cancel()
        searchWork?.cancel()
        NotificationCenter.default.removeObserver(self)
    }
    @objc private func folderWasChanged() {
        guard root != nil else { return }
        if window?.isVisible == true && !isHiddenOrHasHiddenAncestor { reload() } else { stale = true }
    }
    @objc private func activated() {
        if root != nil && !isHiddenOrHasHiddenAncestor && window?.isVisible == true
            && Date().timeIntervalSince(lastScan) > 8
        {
            reload()
        }
    }
    @objc private func windowActivated(_ note: Notification) {
        if stale && note.object as? NSWindow === window && !isHiddenOrHasHiddenAncestor { reload() }
    }
    private func state() {
        let none = root == nil
        for v in [title, plus, refresh, filter] { v.isHidden = none }
        choose.isHidden = !none
        title.title = root?.lastPathComponent ?? ""
        title.toolTip = root.map { "切换文件夹 · " + $0.path }
        empty = none ? "选择一个文件夹，可在这里浏览本地、iCloud 或其他已同步的 Markdown 文档。" : "正在读取文件…"
        filter.placeholderString = articles ? "搜索标题或摘要" : "搜索文件名"
        needsLayout = true
        rows.needsDisplay = true
    }
    override func layout() {
        super.layout()
        let w = bounds.width
        title.frame = NSRect(x: 12, y: 1, width: max(64, w - 76), height: 27)
        refresh.frame = NSRect(x: w - 60, y: 2, width: 23, height: 24)
        plus.frame = NSRect(x: w - 33, y: 2, width: 23, height: 24)
        filter.frame = NSRect(x: 12, y: 33, width: w - 24, height: 23)
        choose.frame = NSRect(x: 12, y: 5, width: w - 24, height: 30)
        let y: CGFloat = root == nil ? 38 : 66
        scroller.frame = NSRect(x: 0, y: y, width: w, height: max(70, bounds.height - y))
        rows.resize()
    }
    func show(_ folder: URL?, articles: Bool) {
        let changed = root != folder
        if !changed && self.articles == articles && root != nil {
            if stale { reload() } else { schedulePreviews() }
            return
        }
        cancelJobs()
        if changed {
            expanded.removeAll()
            offsets.removeAll()
            savedQueries.removeAll()
            index = FolderIndex()
            stale = false
        } else {
            offsets[self.articles] = scroller.contentView.bounds.minY
            savedQueries[self.articles] = filter.stringValue
        }
        self.articles = articles
        root = folder
        filter.stringValue = savedQueries[articles] ?? ""
        pendingOffset = offsets[articles] ?? 0
        if let current = current, let folder = folder, current.path.hasPrefix(folder.path + "/") {
            var path = current.deletingLastPathComponent()
            while path.path.hasPrefix(folder.path + "/") {
                expanded.insert(path.path)
                path.deleteLastPathComponent()
            }
        }
        visible = []
        state()
        if stale { reload() } else { reconcile() }
    }
    // A separate tab inherits the current sidebar without opening the directory again.
    func inherit(_ other: FolderBrowser) {
        cancelJobs()
        root = other.root
        articles = other.articles
        index = other.index
        expanded = other.expanded
        savedQueries = other.savedQueries
        offsets = other.offsets
        filter.stringValue = other.filter.stringValue
        lastScan = other.lastScan
        stale = other.stale
        pendingOffset = other.scroller.contentView.bounds.minY
        state()
        layoutSubtreeIfNeeded()
        publish(other.visible)
        if stale { reload() } else if other.fullScanPending || other.visible.isEmpty || !query.isEmpty { reconcile() }
    }
    @objc func pick() {
        guard let win = window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = root ?? current?.deletingLastPathComponent()
        panel.prompt = "选择文件夹"
        panel.message = "选择包含 Markdown 文档的本地文件夹或已同步的文件夹。"
        panel.beginSheetModal(for: win) { [weak self] result in
            guard result == .OK, let self = self, let dir = panel.url else { return }
            UserDefaults.standard.set(dir.path, forKey: "ChosenDirectory")
            if let chosen = self.selectedFolder { chosen(dir) } else { self.show(dir, articles: self.articles) }
        }
    }
    private func cancelJobs() {
        generation += 1
        fullScanPending = false
        queue.cancelAllOperations()
        searchWork?.cancel()
        searchQueue.cancelAllOperations()
        previewWork?.cancel()
        previewQueue.cancelAllOperations()
        viewRevision += 1
    }
    func restoreFolder(_ url: URL, item: WorkspaceItem) {
        show(url, articles: item.tab == PanelTab.articles.rawValue)
        expanded.formUnion(item.branches)
        pendingOffset = CGFloat(item.scroll)
        reconcile()
    }
    func didSave(_ url: URL) {
        guard let root = root, url.path.hasPrefix(root.path + "/") else { return }
        if articles || !visible.contains(where: { $0.url == url }) { reload() } else { stale = true }
    }
    @objc func reload() {
        cancelJobs()
        stale = false
        index = FolderIndex()
        // Keep displaying the old rows while a refresh is in progress.
        reconcile()
    }
    private func reconcile() {
        searchWork?.cancel()
        searchQueue.cancelAllOperations()
        viewRevision += 1
        guard let dir = root else {
            rows.resize()
            return
        }
        let complete = articles || !query.isEmpty
        if complete, let all = index.tree, let recent = index.articles {
            if query.isEmpty { publish(recent) } else { search(articles ? recent : all) }
            return
        }
        if !complete, let result = index.rows(dir, expanded: expanded) {
            publish(result)
            return
        }
        if fullScanPending { return }
        queue.cancelAllOperations()
        generation += 1
        scanCount += 1
        fullScanPending = complete
        let token = generation
        let branches = expanded
        let snapshot = index
        let work = BlockOperation()
        work.addExecutionBlock { [weak self, weak work] in
            do {
                var next = snapshot
                try next.load(dir, expanded: complete ? nil : branches, stop: { work?.isCancelled != false })
                guard work?.isCancelled == false else { return }
                let finished = next
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.generation == token else { return }
                    self.fullScanPending = false
                    self.index = finished
                    self.lastScan = Date()
                    self.reconcile()
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.generation == token else { return }
                    self.fullScanPending = false
                    self.stale = true
                    self.publish([])
                    self.empty = "无法读取这个文件夹。请点击上方文件夹名称重新选择。"
                }
            }
        }
        queue.addOperation(work)
    }
    private func publish(_ result: [FolderEntry]) {
        viewRevision += 1
        visible = result
        empty = query.isEmpty ? "没有 Markdown 文档，点右上角的加号新建。" : "没有匹配的文档"
        rows.resize()
        if let y = pendingOffset {
            let clip = scroller.contentView
            clip.scroll(to: NSPoint(x: 0, y: max(0, min(y, rows.frame.height - clip.bounds.height))))
            scroller.reflectScrolledClipView(clip)
            pendingOffset = nil
        }
        rows.needsDisplay = true
        schedulePreviews()
    }
    @objc private func schedulePreviews() {
        guard articles, !visible.isEmpty else { return }
        previewWork?.cancel()
        let job = DispatchWorkItem { [weak self] in self?.preparePreviews() }
        previewWork = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025, execute: job)
    }
    private func preparePreviews() {
        guard articles, !visible.isEmpty else { return }
        let viewport = scroller.contentView.bounds
        let start = max(0, Int(viewport.minY / 78) - 2)
        let end = min(visible.count, Int(viewport.maxY / 78) + 4)
        guard start < end else { return }
        let missing = (start..<end).compactMap { i in visible[i].preview == nil ? (i, visible[i]) : nil }
        guard !missing.isEmpty else { return }
        let token = viewRevision
        previewQueue.cancelAllOperations()
        let work = BlockOperation()
        work.addExecutionBlock { [weak self, weak work] in
            for (row, item) in missing {
                if work?.isCancelled != false { return }
                _ = item.summary()
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.viewRevision == token else { return }
                    self.rows.invalidate(row)
                }
            }
        }
        previewQueue.addOperation(work)
    }
    private func search(_ entries: [FolderEntry]) {
        let token = viewRevision
        let needle = query
        let previews = articles
        let pending = DispatchWorkItem { [weak self] in
            guard let self = self, self.viewRevision == token else { return }
            let work = BlockOperation()
            work.addExecutionBlock { [weak self, weak work] in
                let result = FolderIndex.matches(
                    entries, query: needle, includeText: previews, stop: { work?.isCancelled != false })
                if work?.isCancelled != false { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.viewRevision == token else { return }
                    self.publish(result)
                }
            }
            self.searchQueue.addOperation(work)
        }
        searchWork = pending
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: pending)
    }
    func controlTextDidChange(_ obj: Notification) {
        pendingOffset = 0
        reconcile()
    }
    func activate(_ entry: FolderEntry, newTab: Bool = false) {
        if !entry.folder {
            if newTab { openTab?(entry.url) } else { openFile?(entry.url) }
            return
        }
        if !filter.stringValue.isEmpty {
            filter.stringValue = ""
            var parent = entry.url
            while parent.path != root?.path && parent.path != "/" {
                expanded.insert(parent.path)
                parent.deleteLastPathComponent()
            }
        } else if !expanded.insert(entry.path).inserted {
            expanded.remove(entry.path)
        }
        reconcile()
    }
    @objc private func addItem() {
        actions(nil)?.popUp(positioning: nil, at: NSPoint(x: 0, y: plus.bounds.maxY), in: plus)
    }
    func actions(_ item: FolderEntry?) -> NSMenu? {
        guard let root = root else { return nil }
        let menu = NSMenu()
        let dir = item.map { $0.folder ? $0.url : $0.url.deletingLastPathComponent() } ?? root
        func option(_ text: String, _ command: Selector, _ url: URL) {
            menu.add(text, command, target: self).representedObject = url
        }
        if let entry = item, !entry.folder {
            option("在新标签页中打开", #selector(openSeparate), entry.url)
            option(Favorites.has(entry.url) ? "取消收藏" : "收藏文稿", #selector(markStar), entry.url)
            menu.sep()
        }
        option("新建 Markdown 文档…", #selector(newFile), dir)
        option("新建文件夹…", #selector(newFolder), dir)
        if let entry = item, !entry.folder {
            menu.sep()
            option("重命名…", #selector(rename), entry.url)
            option("移动到…", #selector(move), entry.url)
        }
        menu.sep()
        option("在访达中显示", #selector(reveal), item?.url ?? root)
        return menu
    }
    @objc func refreshStars() { rows.needsDisplay = true }
    @objc func markStar(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { Favorites.toggle(url) }
    }
    @objc func openSeparate(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { openTab?(url) }
    }
    @objc func reveal(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
    @objc func newFile(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { askName(url, false, nil) }
    }
    @objc func newFolder(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { askName(url, true, nil) }
    }
    @objc func rename(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { askName(url.deletingLastPathComponent(), false, url) }
    }
    private func askName(_ dir: URL, _ folder: Bool, _ previous: URL?) {
        guard let win = window else { return }
        let alert = NSAlert()
        alert.messageText = previous != nil ? "重命名文档" : folder ? "新建文件夹" : "新建 Markdown 文档"
        alert.informativeText = dir.path
        let text = NSTextField(frame: NSRect(x: 0, y: 0, width: 285, height: 25))
        text.stringValue = previous?.lastPathComponent ?? (folder ? "新文件夹" : "未命名.md")
        alert.accessoryView = text
        alert.addButton(withTitle: previous == nil ? "创建" : "重命名")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = text
        alert.beginSheetModal(for: win) { [weak self] answer in
            guard let self = self, answer == .alertFirstButtonReturn else { return }
            do {
                if let old = previous {
                    if old.lastPathComponent != text.stringValue {
                        try self.relocate(old, to: FolderIndex.named(text.stringValue, in: dir, folder: false))
                    }
                } else {
                    let url = try FolderIndex.create(text.stringValue, in: dir, folder: folder)
                    self.expanded.insert(dir.path)
                    self.filter.stringValue = ""
                    NotificationCenter.default.post(name: .libraryFolderChanged, object: nil)
                    if !folder { self.openFile?(url) }
                }
            } catch { NSApp.presentError(error) }
        }
    }
    @objc func move(_ sender: NSMenuItem) {
        guard let win = window, let old = sender.representedObject as? URL else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "移动到这里"
        panel.beginSheetModal(for: win) { [weak self] result in
            guard result == .OK, let dir = panel.url else { return }
            do { try self?.relocate(old, to: dir.appendingPathComponent(old.lastPathComponent)) } catch {
                NSApp.presentError(error)
            }
        }
    }
    func relocate(_ old: URL, to next: URL) throws {
        if old.standardizedFileURL == next.standardizedFileURL { return }
        guard !FileManager.default.fileExists(atPath: next.path) else { throw ZYError("目标文件夹中已有同名文档。") }
        if let doc = NSDocumentController.shared.document(for: old) {
            doc.move(to: next) { error in
                DispatchQueue.main.async {
                    if let error = error { NSApp.presentError(error) }
                    NotificationCenter.default.post(name: .libraryFolderChanged, object: nil)
                }
            }
        } else {
            try FileManager.default.moveItem(at: old, to: next)
            NotificationCenter.default.post(name: .libraryFolderChanged, object: nil)
        }
    }
}
