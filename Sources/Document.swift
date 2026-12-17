import AppKit

// Finder and Open panels can disagree on the Markdown UTI when several editors are installed.
final class FileController: NSDocumentController {
    override func typeForContents(of url: URL) throws -> String {
        if url.isFileURL && ["md", "markdown", "mdown", "mkd"].contains(url.pathExtension.lowercased()) {
            return "net.daringfireball.markdown"
        }
        return try super.typeForContents(of: url)
    }
}

@objc(ZheyeDocument)
final class Note: NSDocument {
    private var file = TextFile()
    private(set) weak var desk: Desk?
    let saving = SaveState()
    #if SELFTEST
        // Headless tests have no file coordination service. Supply the disk writer
        // only for temporary fixtures, retaining the same save and conflict logic.
        var testWriter: ((URL, Data) throws -> Void)?
    #endif
    private(set) var isGuide = false
    override class var autosavesInPlace: Bool { false }
    override func fileNameExtension(forType typeName: String, saveOperation: NSDocument.SaveOperationType) -> String? {
        if typeName == "net.daringfireball.markdown" { return "md" }
        return super.fileNameExtension(forType: typeName, saveOperation: saveOperation)
    }
    override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        let ok = super.prepareSavePanel(savePanel)
        let path = Prefs.get("saveDir", "")
        if fileURL == nil && !path.isEmpty { savePanel.directoryURL = URL(fileURLWithPath: path) }
        return ok
    }
    override var fileURL: URL? {
        didSet {
            if fileURL != nil { isGuide = false }
            desk?.canvas.file = fileURL
        }
    }
    func useGuide() {
        guard let url = Bundle.main.url(forResource: "Guide", withExtension: "md"),
            let contents = try? Data(contentsOf: url), let new = try? TextFile(bytes: contents)
        else { return }
        file = new
        isGuide = true
        displayName = "折页使用指南"
        if let page = desk?.canvas {
            page.outlineVisible = true
            page.layoutSubtreeIfNeeded()
            page.load(file.text, url: nil, size: page.pointSize)
        }
    }
    override func read(from data: Data, ofType typeName: String) throws {
        let contents = try TextFile(bytes: data)
        file = contents
        saving.baseline = Data(data)
        saving.savedRevision = saving.revision
        saving.blocked = false
        if let view = desk?.canvas {
            saving.clearDraft()
            view.load(contents.text, url: fileURL, size: view.pointSize)
            view.saveState = fileURL == nil ? "" : "已保存"
        }
    }
    override func save(
        to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let auto = saving.automatic
        saving.automatic = false
        let same = fileURL?.standardizedFileURL == url.standardizedFileURL
        if saving.busy {
            completionHandler(ZYError("正在保存，请稍后再试。"))
            return
        }
        if desk?.canvas.editor.hasMarkedText() == true {
            completionHandler(ZYError("请先确认正在输入的文字，再保存。"))
            return
        }
        if same && saving.changed(onDisk: url) {
            conflict()
            completionHandler(ZYError("磁盘上的文件已被更改或移走。请用「另存为」保留当前编辑，或恢复磁盘版本。"))
            return
        }
        let before = same ? saving.baseline : nil
        let rev = saving.revision
        let bytes = file.bytes(for: desk?.canvas.editor.string ?? file.text)
        saving.busy = true
        desk?.canvas.saveState = "正在保存"
        let didFinish: (Error?) -> Void = { [weak self] error in
            if let self = self {
                self.saving.busy = false
                if error == nil && (saveOperation == .saveOperation || saveOperation == .saveAsOperation) {
                    self.completedSave(url: url, data: bytes, previous: before, revision: rev, auto: auto)
                } else if error != nil {
                    self.checkpoint()
                    self.desk?.canvas.saveState = "保存失败 · 请另存"
                }
            }
            completionHandler(error)
        }
        #if SELFTEST
            if let write = testWriter {
                do {
                    let token = changeCountToken(for: saveOperation)
                    try write(url, bytes)
                    updateChangeCount(withToken: token, for: saveOperation)
                    didFinish(nil)
                } catch { didFinish(error) }
                return
            }
        #endif
        super.save(to: url, ofType: typeName, for: saveOperation, completionHandler: didFinish)
    }
    override func writeSafely(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType)
        throws
    {
        if saveOperation == .saveOperation && fileURL?.standardizedFileURL == url.standardizedFileURL
            && saving.changed(onDisk: url)
        {
            throw ZYError("检测到外部更改，已暂停保存。请另存为副本。")
        }
        try super.writeSafely(to: url, ofType: typeName, for: saveOperation)
    }
    override func close() {
        if let c = desk?.canvas { Workspace.remember(c) }
        saving.clearDraft()
        super.close()
        Workspace.changed()
    }
    override func data(ofType typeName: String) throws -> Data {
        file.bytes(for: desk?.canvas.editor.string ?? file.text)
    }
    override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool {
        typeName == "net.daringfireball.markdown"
    }
    override func makeWindowControllers() {
        attach(Desk(), reuse: false)
    }
    func detach(_ controller: Desk) {
        Workspace.remember(controller.canvas)
        desk = nil
        removeWindowController(controller)
        if windowControllers.isEmpty && NSDocumentController.shared.documents.contains(where: { $0 === self }) {
            close()
        }
    }
    func attach(_ controller: Desk, reuse: Bool) {
        desk = controller
        addWindowController(controller)
        let page = controller.canvas
        page.documentUndo = undoManager
        page.browser.openFile = { [weak controller] url in controller?.openEntry(url) }
        page.browser.openTab = { [weak controller] url in controller?.openEntry(url, newTab: true) }
        page.browser.selectedFolder = { [weak page] url in
            guard let page = page else { return }
            let kind: PanelTab = page.outlineVisible && page.tab == .articles ? .articles : .files
            page.selectPanel(kind, root: url)
        }
        page.onEdit = { [weak self, weak page] in
            guard let self = self, let page = page else { return }
            self.file.text = page.editor.string
            self.changedText()
            if let manager = self.undoManager,
                !manager.isUndoing && !manager.isRedoing && !manager.canUndo && !self.isDocumentEdited
            {
                self.updateChangeCount(.changeDone)
            }
        }
        let size = reuse ? page.pointSize : UserDefaults.standard.double(forKey: "FontSize")
        if !reuse { page.outlineVisible = isGuide || UserDefaults.standard.bool(forKey: "ShowOutline") }
        page.layoutSubtreeIfNeeded()
        page.load(file.text, url: fileURL, size: size > 0 ? CGFloat(size) : 17)
        page.saveState = fileURL != nil ? "已保存" : ""
        if isGuide { page.selectPanel(.outline) }
        if let file = fileURL {
            Workspace.restore(page, file, restoreMode: !reuse)
            Workspace.changed()
        }
        controller.synchronizeWindowTitleWithDocumentName()
        if !(controller.window?.firstResponder is NSTextView && page.browser.filter.currentEditor() != nil) {
            if page.mode == .read {
                controller.window?.makeFirstResponder(page.reader)
            } else {
                controller.window?.makeFirstResponder(page.editor)
            }
        }
    }
    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws
        -> NSPrintOperation
    {
        let info = printInfo.copy() as! NSPrintInfo
        info.dictionary().addEntries(from: printSettings)
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = false
        info.leftMargin = 48
        info.rightMargin = 48
        info.topMargin = 48
        info.bottomMargin = 48
        let width = max(240, info.paperSize.width - info.leftMargin - info.rightMargin)
        let text = desk?.canvas.editor.string ?? file.text
        let printView = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        printView.appearance = NSAppearance(named: .aqua)
        printView.isEditable = false
        printView.drawsBackground = false
        printView.isVerticallyResizable = true
        printView.isHorizontallyResizable = false
        printView.maxSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        printView.textContainer?.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        if let blocks = Markdown.shared.parse(text) {
            let formatted = Article.compose(blocks, size: 12, width: width - 12, file: fileURL)
            printView.textStorage?.setAttributedString(formatted.value)
        } else {
            printView.string = text
        }
        printView.sizeToFit()
        let operation = NSPrintOperation(view: printView, printInfo: info)
        operation.jobTitle = displayName
        return operation
    }
}

extension NSToolbarItem.Identifier {
    fileprivate static let outline = Self("Zheye.Outline")
    fileprivate static let open = Self("Zheye.Open")
    fileprivate static let new = Self("Zheye.New")
    fileprivate static let modes = Self("Zheye.Modes")
    fileprivate static let format = Self("Zheye.Format")
    fileprivate static let send = Self("Zheye.Export")
    fileprivate static let save = Self("Zheye.Save")
}

final class Desk: NSWindowController, NSToolbarDelegate, NSMenuItemValidation {
    let canvas: Canvas
    var toolbarWasVisible = true
    let modes = NSSegmentedControl(
        labels: ViewMode.allCases.map(\.name), trackingMode: .selectOne, target: nil, action: nil)
    private let top = NSToolbar(identifier: "Zheye.Main")
    private let formatMenu = NSMenu()
    init() {
        let frame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let rect = NSRect(
            x: 0, y: 0, width: min(1000, max(580, frame.width - 120)), height: min(760, max(380, frame.height - 130)))
        let window = NSWindow(
            contentRect: rect, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered,
            defer: true)
        canvas = Canvas(frame: rect)
        super.init(window: window)
        window.backgroundColor = Ink.page
        window.minSize = NSSize(width: 540, height: 370)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        window.initialFirstResponder = canvas.editor
        window.tabbingMode = .automatic
        window.toolbarStyle = .unifiedCompact
        window.titlebarSeparatorStyle = .line
        window.isRestorable = false
        modes.target = self
        modes.action = #selector(modeSelected)
        modes.selectedSegment = 0
        modes.segmentStyle = .rounded
        modes.setAccessibilityLabel("切换文档模式")
        for (idx, help) in ["写作，当前行显示标记", "阅读排版  ⌘R", "查看 Markdown 源码  ⌘/"].enumerated() {
            modes.setWidth(51, forSegment: idx)
            modes.setToolTip(help, forSegment: idx)
        }
        modes.sizeToFit()
        canvas.editor.pastePicture = { [weak self] data in self?.insertPicture(data) }
        canvas.onMode = { [weak self] mode in self?.modes.selectedSegment = mode.rawValue }
        top.displayMode = .iconOnly
        top.allowsUserCustomization = true
        top.autosavesConfiguration = true
        top.delegate = self
        window.toolbar = top
        window.acceptsMouseMovedEvents = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(full(_:)), name: NSWindow.didEnterFullScreenNotification, object: window)
        NotificationCenter.default.addObserver(
            self, selector: #selector(exitFull(_:)), name: NSWindow.didExitFullScreenNotification, object: window)
        if !window.setFrameUsingName("ZheyeWindow") { window.center() }
        window.setFrameAutosaveName("ZheyeWindow")
        Menus.addFormat(to: formatMenu)
        installBar()
        canvas.presentAssistant = { [weak self] in self?.writingAssistant(nil) }
    }
    required init?(coder: NSCoder) { fatalError() }
    private var hideOnFull = false
    @objc private func full(_ n: Notification) {
        hideOnFull = Prefs.get("fullscreen", true) && window?.toolbar?.isVisible == true
        if hideOnFull { window?.toolbar?.isVisible = false }
    }
    @objc private func exitFull(_ n: Notification) {
        if hideOnFull && !canvas.zen { window?.toolbar?.isVisible = true }
        hideOnFull = false
    }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.outline, .open, .new, .flexibleSpace, .format, .modes, .save, .send]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }
    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier ident: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        func item(_ title: String, _ image: String, _ tooltip: String, _ target: AnyObject?, _ action: Selector)
            -> NSToolbarItem
        {
            let i = NSToolbarItem(itemIdentifier: ident)
            i.label = title
            i.paletteLabel = title
            i.image = NSImage(systemSymbolName: image, accessibilityDescription: title)
            i.toolTip = tooltip
            i.target = target
            i.action = action
            return i
        }
        switch ident {
        case .outline: return item("侧栏", "sidebar.left", "显示或隐藏侧栏  ⌃⌘S", self, #selector(outline))
        case .open:
            return item(
                "打开", "folder", "打开文件  ⌘O", NSDocumentController.shared,
                #selector(NSDocumentController.openDocument(_:)))
        case .new:
            return item(
                "新建", "square.and.pencil", "新建文档  ⌘N", NSDocumentController.shared,
                #selector(NSDocumentController.newDocument(_:)))
        case .save: return item("保存", "square.and.arrow.down", "保存  ⌘S", self, #selector(save))
        case .format:
            let i = NSMenuToolbarItem(itemIdentifier: ident)
            i.label = "格式"
            i.toolTip = "设置格式与插入内容"
            i.image = NSImage(systemSymbolName: "textformat", accessibilityDescription: "格式")
            i.showsIndicator = false
            i.menu = formatMenu
            return i
        case .send:
            let i = NSMenuToolbarItem(itemIdentifier: ident)
            i.label = "导出"
            i.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "导出为")
            i.toolTip = "导出 PDF、Word、网页或电子书"
            i.showsIndicator = false
            i.menu = Exchange.menu()
            return i
        case .modes:
            let i = NSToolbarItem(itemIdentifier: ident)
            i.label = "文档模式"
            i.view = modes
            i.visibilityPriority = .high
            i.autovalidates = false
            return i
        default: return nil
        }
    }
    @objc func panelChoice(_ sender: NSMenuItem) {
        if let next = PanelTab(rawValue: sender.tag) { canvas.selectPanel(next) }
    }
    @objc func pickFolder(_ sender: Any?) {
        // Wait for confirmation before touching the sidebar or scanning anything.
        canvas.browser.pick()
    }
    private static let readers: OperationQueue = {
        let q = OperationQueue()
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 3
        return q
    }()
    private var currentRequest: BlockOperation?
    private var requestID = 0
    private var requested: URL?
    private(set) var opening = false
    var onOpenError: (Error) -> Void = { NSApp.presentError($0) }
    func openEntry(_ url: URL, newTab: Bool = false, hit: Hit? = nil) {
        let target = url.standardizedFileURL
        if !newTab {
            if requested == target && hit == nil { return }
            currentRequest?.cancel()
            requestID += 1
            requested = target
        }
        let token = requestID
        let dc = NSDocumentController.shared
        if let existing = dc.document(for: target) as? Note {
            if !newTab { requested = nil }
            opening = false
            present(existing, newTab: newTab, hit: hit)
            return
        }
        // File I/O and UTF-8 validation precede any change to the current window.
        // Keep a superseded request out of both the UI and the recent files list.
        opening = true
        let task = BlockOperation()
        if !newTab { currentRequest = task }
        task.addExecutionBlock { [weak self, weak task] in
            guard task?.isCancelled == false else { return }
            let result = Result { try Note(contentsOf: target, ofType: "net.daringfireball.markdown") }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.document != nil, newTab || self.requestID == token else { return }
                if !newTab {
                    self.requested = nil
                    self.currentRequest = nil
                }
                self.opening = false
                let dc = NSDocumentController.shared
                if let existing = dc.document(for: target) as? Note {
                    self.present(existing, newTab: newTab, hit: hit)
                    return
                }
                switch result {
                case .failure(let error):
                    self.onOpenError(error)
                case .success(let next):
                    dc.addDocument(next)
                    self.present(next, newTab: newTab, hit: hit)
                    #if !SELFTEST
                        dc.noteNewRecentDocumentURL(target)
                    #endif
                }
            }
        }
        Self.readers.addOperation(task)
    }
    func present(_ next: Note, newTab: Bool, hit: Hit? = nil) {
        defer {
            if let hit = hit, let other = next.desk {
                other.window?.makeFirstResponder(other.canvas.mode == .read ? other.canvas.reader : other.canvas.editor)
                other.canvas.reveal(hit)
            }
        }
        guard let previous = document as? Note, let window = window, next !== previous else { return }
        if let existing = next.windowControllers.first as? Desk {
            #if !SELFTEST
                existing.window?.makeKeyAndOrderFront(nil)
            #endif
            return
        }
        // Check again *after* the file read: the user may have typed while waiting.
        let canReuse =
            !newTab && !previous.saving.busy && !previous.pendingEdits && !window.isDocumentEdited
            && !canvas.editor.hasMarkedText() && window.attachedSheet == nil && previous.windowControllers.count == 1
            && (previous.fileURL != nil || previous.isGuide || canvas.editor.string.isEmpty)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            if canReuse {
                canvas.editor.breakUndoCoalescing()
                canvas.onEdit = nil
                previous.detach(self)
                next.attach(self, reuse: true)
            } else {
                let other = Desk()
                guard let tab = other.window else { return }
                tab.setFrame(window.frame, display: false)
                other.canvas.prepareTab(from: canvas)
                next.attach(other, reuse: true)
                #if !SELFTEST
                    let behavior = tab.animationBehavior
                    tab.animationBehavior = .none
                    window.addTabbedWindow(tab, ordered: .above)
                    tab.makeKeyAndOrderFront(nil)
                    tab.animationBehavior = behavior
                #endif
            }
        }
    }
    @objc func modeSelected(_ sender: NSSegmentedControl) {
        if let mode = ViewMode(rawValue: sender.selectedSegment) { canvas.switchMode(mode) }
    }
    @objc func save(_ sender: Any?) { (document as? Note)?.save(sender) }
    @objc func outline(_ sender: Any?) { canvas.toggleOutline() }
    @objc func read(_ sender: Any?) { canvas.switchMode(canvas.mode == .read ? .write : .read) }
    @objc func source(_ sender: Any?) { canvas.switchMode(canvas.mode == .source ? .write : .source) }
    @objc func writeMode(_ sender: Any?) { canvas.switchMode(.write) }
    @objc func zoomIn(_ sender: Any?) { canvas.setSize(canvas.pointSize + 1) }
    @objc func zoomOut(_ sender: Any?) { canvas.setSize(canvas.pointSize - 1) }
    @objc func zoomReset(_ sender: Any?) { canvas.setSize(17) }
    @objc func showStats(_ sender: Any?) { canvas.showMetrics() }
    @objc func toggleOption(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let o = WritingOption(rawValue: key) else { return }
        o.enabled.toggle()
    }
    @objc func format(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        if id == "link" { linkPanel() } else { canvas.format(id) }
    }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleOption):
            if let key = menuItem.representedObject as? String, let o = WritingOption(rawValue: key) {
                menuItem.state = o.enabled ? .on : .off
                return canvas.mode != .read
            }
        case #selector(format), #selector(tableEditor), #selector(choosePicture), #selector(copyCode),
            #selector(codeLanguage):
            return canvas.mode != .read
        case #selector(panelChoice):
            menuItem.state = canvas.outlineVisible && menuItem.tag == canvas.tab.rawValue ? .on : .off
        case #selector(toggleFormatBar):
            menuItem.state = Prefs.showsFormatBar ? .on : .off
            return !canvas.zen && canvas.mode != .read
        case #selector(immerse): menuItem.state = canvas.zen ? .on : .off
        case #selector(outline): menuItem.state = canvas.outlineVisible ? .on : .off
        case #selector(read): menuItem.state = canvas.mode == .read ? .on : .off
        case #selector(source): menuItem.state = canvas.mode == .source ? .on : .off
        case #selector(writeMode): menuItem.state = canvas.mode == .write ? .on : .off
        case #selector(star):
            menuItem.state = canvas.file.map { Favorites.has($0) } == true ? .on : .off
            return canvas.file != nil
        case #selector(zoomIn): return canvas.pointSize < 28
        case #selector(zoomOut): return canvas.pointSize > 12
        default: break
        }
        return true
    }
}
