import AppKit
import CryptoKit

struct Record: Codable {
    let date: Date
    let path: String?
    let text: String
    var label: String {
        let title =
            path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? String(text.prefix(24)).components(
                separatedBy: "\n"
            ).first ?? "未命名"
        return date.formatted(date: .numeric, time: .standard) + "   " + (title.isEmpty ? "未命名" : title)
    }
}
enum Journal {
    static let queue = DispatchQueue(label: "local.chale.Zheye.journal", qos: .utility)
    static func key(_ url: URL) -> String {
        SHA256.hash(data: Data(url.standardizedFileURL.path.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static var drafts: URL { Prefs.vault.appendingPathComponent("Drafts") }
    static func history(_ file: URL) -> URL {
        Prefs.vault.appendingPathComponent("History").appendingPathComponent(key(file))
    }
    static func files(_ dir: URL) -> [URL] {
        let list =
            (try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return list.filter { $0.pathExtension == "json" }.sorted { a, b in
            let x = try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            let y = try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            return (x ?? .distantPast) > (y ?? .distantPast)
        }
    }
    static func read(_ url: URL) -> Record? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }
    static func put(_ record: Record, at url: URL) throws {
        try Prefs.write(JSONEncoder().encode(record), to: url)
    }
    static func version(_ file: URL, text: String, force: Bool = false) throws {
        let dir = history(file)
        let list = files(dir)
        if let first = list.first, let last = read(first) {
            if last.text == text || (!force && Date().timeIntervalSince(last.date) < 60) { return }
        }
        let fileName = UUID().uuidString + ".json"
        try put(Record(date: Date(), path: file.path, text: text), at: dir.appendingPathComponent(fileName))
        for item in list.dropFirst(29) { try? FileManager.default.removeItem(at: item) }
    }
}

final class SaveState {
    let draft = Journal.drafts.appendingPathComponent(UUID().uuidString + ".json")
    var baseline: Data?
    var timer: DispatchWorkItem?
    var preview: DispatchWorkItem?
    var revision = 0
    var savedRevision = 0
    var busy = false
    var blocked = false
    var automatic = false
    func changed(onDisk url: URL) -> Bool {
        guard let baseline = baseline else { return false }
        return (try? Data(contentsOf: url)) != baseline
    }
    func clearDraft() {
        timer?.cancel()
        preview?.cancel()
        preview = nil
        let url = draft
        Journal.queue.async { try? FileManager.default.removeItem(at: url) }
    }
}

extension Note {
    var pendingEdits: Bool {
        if isDocumentEdited { return true }
        guard saving.revision != saving.savedRevision, let c = desk?.canvas else { return false }
        if let base = saving.baseline { return (try? data(ofType: "net.daringfireball.markdown")) != base }
        return !c.editor.string.isEmpty
    }
    func changedText() {
        saving.revision += 1
        guard let c = desk?.canvas else { return }
        c.saveState = saving.blocked ? "文件已变化 · 请另存" : "未保存"
        #if !SELFTEST
            if saving.preview == nil {
                let ticket = DispatchWorkItem { [weak self] in
                    self?.saving.preview = nil
                    self?.checkpoint()
                }
                saving.preview = ticket
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: ticket)
            }
            scheduleAuto()
        #endif
    }
    func scheduleAuto() {
        saving.timer?.cancel()
        guard fileURL != nil && Prefs.autosave && !saving.blocked else { return }
        let job = DispatchWorkItem { [weak self] in self?.autoNow() }
        saving.timer = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: job)
    }
    func checkpoint() {
        guard let c = desk?.canvas, !c.editor.hasMarkedText() else { return }
        let text = c.editor.string
        if !pendingEdits {
            saving.clearDraft()
            c.saveState = fileURL == nil ? "" : "已保存"
            return
        }
        let url = saving.draft
        let rev = saving.revision
        let r = Record(date: Date(), path: fileURL?.path, text: text)
        Journal.queue.async { [weak self] in
            let success = (try? Journal.put(r, at: url)) != nil
            DispatchQueue.main.async {
                guard let self = self, self.saving.revision == rev, !self.saving.busy, !self.saving.blocked else {
                    return
                }
                self.desk?.canvas.saveState = success ? "本地草稿" : "草稿写入失败"
            }
        }
    }
    func autoNow() {
        guard pendingEdits, Prefs.autosave, !saving.busy, !saving.blocked,
            let canvas = desk?.canvas, let url = fileURL, !isGuide
        else { return }
        guard !canvas.editor.hasMarkedText(), canvas.window?.attachedSheet == nil else {
            scheduleAuto()
            return
        }
        guard saving.baseline != nil, !saving.changed(onDisk: url) else {
            conflict()
            return
        }
        saving.automatic = true
        canvas.editor.breakUndoCoalescing()
        save(to: url, ofType: fileType ?? "net.daringfireball.markdown", for: .saveOperation) { [weak self] error in
            if let error = error {
                #if SELFTEST
                    Swift.print("SAVEERR", error as NSError, (error as NSError).userInfo)
                #endif
                self?.desk?.canvas.saveMessage.toolTip = error.localizedDescription
            }
        }
    }
    func conflict() {
        saving.blocked = true
        checkpoint()
        desk?.canvas.saveState = "文件已变化 · 请另存"
        desk?.canvas.saveMessage.toolTip = "原文件在其他位置发生变化。已暂停写入，请用 ⇧⌘S 另存副本。"
    }
    func completedSave(url: URL, data: Data, previous: Data?, revision: Int, auto: Bool) {
        saving.blocked = false
        saving.baseline = data
        saving.savedRevision = revision
        if revision == saving.revision {
            saving.clearDraft()
            desk?.canvas.saveState = "已保存"
        } else {
            checkpoint()
            scheduleAuto()
        }
        let isCurrent = fileURL?.standardizedFileURL == url.standardizedFileURL
        if isCurrent { desk?.canvas.file = url }
        if let old = previous, old != data, let text = try? TextFile(bytes: old).text {
            Journal.queue.async { [weak self] in
                do { try Journal.version(url, text: text, force: !auto) } catch {
                    DispatchQueue.main.async { self?.desk?.canvas.saveState = "已保存 · 历史写入失败" }
                }
            }
        }
        desk?.canvas.browser.didSave(url)
    }
}

struct Place: Codable {
    var line: Int
    var cursor: Int
    var mode: Int
    var offset: Double
    var width: Double
    var size: Double
    var bytes: Int
    var modified: Date?
}
struct WorkspaceItem: Codable {
    var path: String
    var root: String?
    var tab: Int
    var sidebar: Bool
    var branches: [String]
    var scroll: Double
    var group: Int
    var frame: String
}
enum Workspace {
    static var positions: [String: Place] = {
        guard let p = try? JSONDecoder().decode([String: Place].self, from: Prefs.get("positions", Data())) else {
            return [:]
        }
        return p
    }()
    static var restoring = false
    static var terminating = false
    static var restored = false
    static var pending: DispatchWorkItem?
    static func remember(_ c: Canvas) {
        guard let file = c.file, file.isFileURL else { return }
        let scroll = c.mode == .read ? c.readScroll : c.writeScroll
        let meta = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let key = Journal.key(file)
        positions[key] = Place(
            line: c.firstVisibleLine(), cursor: c.editor.selectedRange().location,
            mode: c.mode.rawValue, offset: Double(scroll.contentView.bounds.minY),
            width: Double(scroll.contentSize.width),
            size: Double(c.pointSize), bytes: meta?.fileSize ?? -1, modified: meta?.contentModificationDate)
        if positions.count > 180, let other = positions.keys.first(where: { $0 != key }) { positions[other] = nil }
    }
    static func restore(_ c: Canvas, _ file: URL, restoreMode: Bool) {
        guard Prefs.resume, let p = positions[Journal.key(file)] else { return }
        if restoreMode, let m = ViewMode(rawValue: p.mode), m != c.mode { c.switchMode(m) }
        let meta = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let same = p.modified != nil && p.modified == meta?.contentModificationDate && p.bytes == meta?.fileSize
        let scroll = c.mode == .read ? c.readScroll : c.writeScroll
        if same && c.mode != .read && p.cursor <= c.editor.string.utf16.count {
            c.editor.setSelectedRange(NSRange(location: p.cursor, length: 0))
        }
        c.go(line: p.line, moveCaret: !same && c.mode != .read)
        if same && c.mode.rawValue == p.mode && abs(Double(scroll.contentSize.width) - p.width) < 1
            && p.size == Double(c.pointSize)
        {
            let clip = scroll.contentView
            var target = clip.bounds
            target.origin.y = CGFloat(p.offset)
            clip.scroll(to: clip.constrainBoundsRect(target).origin)
            scroll.reflectScrolledClipView(clip)
        }
        if c.mode != .read {
            if WritingOption.typewriter.enabled {
                c.centerCaret()
            } else if !c.editor.lineForCaret.intersects(scroll.contentView.bounds) {
                c.go(line: p.line, moveCaret: true)
            }
        }
    }
    static func changed() {
        #if !SELFTEST
            guard !restoring, !terminating else { return }
            pending?.cancel()
            let job = DispatchWorkItem { capture() }
            pending = job
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: job)
        #endif
    }
    static func capture() {
        guard !restoring && !terminating else { return }
        var items = [WorkspaceItem]()
        var groups = [ObjectIdentifier: Int]()
        for case let doc as Note in NSDocumentController.shared.documents {
            guard let d = doc.windowControllers.first as? Desk, let w = d.window, let file = doc.fileURL else {
                continue
            }
            let c = d.canvas
            let b = c.browser
            remember(c)
            let id = ObjectIdentifier(w.tabbedWindows?.first ?? w)
            let group = groups[id] ?? groups.count
            groups[id] = group
            items.append(
                WorkspaceItem(
                    path: file.path, root: b.root?.path, tab: c.tab.rawValue, sidebar: c.outlineVisible,
                    branches: Array(b.expanded.prefix(200)), scroll: Double(b.scroller.contentView.bounds.minY),
                    group: group,
                    frame: NSStringFromRect(w.frame)))
        }
        if let p = try? JSONEncoder().encode(positions) { Prefs.set("positions", p) }
        if let data = try? JSONEncoder().encode(items) { Prefs.set("windows", data) }
    }
    @discardableResult static func resume() -> Bool {
        guard !restored && Prefs.resume else { return false }
        restored = true
        guard let items = try? JSONDecoder().decode([WorkspaceItem].self, from: Prefs.get("windows", Data())),
            !items.isEmpty
        else { return false }
        restoring = true
        var groups = [Int: NSWindow]()
        func loadNext(_ i: Int) {
            if i >= items.count {
                restoring = false
                changed()
                return
            }
            let item = items[i]
            let url = URL(fileURLWithPath: item.path)
            NSDocumentController.shared.openDocument(withContentsOf: url, display: false) { doc, _, _ in
                if let note = doc as? Note {
                    if note.windowControllers.isEmpty { note.makeWindowControllers() }
                    if let desk = note.windowControllers.first as? Desk, let win = desk.window {
                        let rect = NSRectFromString(item.frame)
                        if NSScreen.screens.contains(where: {
                            $0.visibleFrame.intersection(rect).height > 100
                                && $0.visibleFrame.intersection(rect).width > 160
                        }) {
                            win.setFrame(rect, display: false)
                        }
                        let c = desk.canvas
                        if let tab = PanelTab(rawValue: item.tab) {
                            if let root = item.root { c.browser.restoreFolder(URL(fileURLWithPath: root), item: item) }
                            if item.sidebar {
                                c.selectPanel(tab, root: item.root.map { URL(fileURLWithPath: $0) })
                            } else {
                                c.tab = tab
                                c.outlineVisible = false
                            }
                        }
                        c.layoutSubtreeIfNeeded()
                        restore(c, url, restoreMode: true)
                        if let parent = groups[item.group] {
                            parent.addTabbedWindow(win, ordered: .above)
                        } else {
                            groups[item.group] = win
                        }
                        win.makeKeyAndOrderFront(nil)
                    }
                }
                DispatchQueue.main.async { loadNext(i + 1) }
            }
        }
        loadNext(0)
        return true
    }
}
