import AppKit

enum ViewMode: Int, CaseIterable {
    case write, read, source
    var name: String { ["写作", "阅读", "源码"][rawValue] }
}

final class FlatView: NSView {
    var fill = Ink.page
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        fill.setFill()
        bounds.fill()
    }
}

final class Outline: NSView {
    var entries = [Heading]() {
        didSet {
            collapsed = collapsed.filter { entries.indices.contains($0) }
            rebuild()
        }
    }
    private(set) var collapsed = Set<Int>()
    private(set) var showing = [Int]()
    func rebuild() {
        showing = []
        var skip = Int.max
        for (i, h) in entries.enumerated() {
            if h.level > skip { continue }
            showing.append(i)
            skip = collapsed.contains(i) ? h.level : Int.max
        }
        resize()
        needsDisplay = true
    }
    func fold(_ index: Int) {
        guard entries.indices.contains(index), index + 1 < entries.count,
            entries[index + 1].level > entries[index].level
        else { return }
        if collapsed.contains(index) { collapsed.remove(index) } else { collapsed.insert(index) }
        rebuild()
        onFold?()
    }
    func clearFolds() {
        collapsed.removeAll()
        rebuild()
    }
    var highlighted: Int = -1 { didSet { if highlighted != oldValue { needsDisplay = true } } }
    var jump: ((Heading) -> Void)?
    var onFold: (() -> Void)?
    override var isFlipped: Bool { true }
    let row: CGFloat = 32
    func resize() {
        setFrameSize(
            NSSize(
                width: superview?.bounds.width ?? 210,
                height: max(superview?.bounds.height ?? 10, CGFloat(showing.count) * row + 20)))
    }
    override func draw(_ dirtyRect: NSRect) {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        if entries.isEmpty {
            ("还没有标题" as NSString).draw(
                at: NSPoint(x: 21, y: 12), withAttributes: [.font: Ink.font(13), .foregroundColor: Ink.dim])
            return
        }
        let minLevel = entries.map(\.level).min() ?? 1
        for (slot, i) in showing.enumerated() {
            let entry = entries[i]
            let r = NSRect(x: 9, y: CGFloat(slot) * row + 2, width: bounds.width - 18, height: row - 2)
            guard dirtyRect.intersects(r) else { continue }
            let active =
                i == highlighted
                || (collapsed.contains(i) && i < highlighted
                    && (slot + 1 == showing.count || showing[slot + 1] > highlighted))
            if active {
                Ink.wash.setFill()
                NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7).fill()
            }
            let padding = 23 + CGFloat(entry.level - minLevel) * 12
            if i + 1 < entries.count && entries[i + 1].level > entry.level {
                let path = NSBezierPath()
                let x = r.minX + padding - 12
                let y = r.midY
                if collapsed.contains(i) {
                    path.move(to: NSPoint(x: x - 1.5, y: y - 3))
                    path.line(to: NSPoint(x: x + 1.5, y: y))
                    path.line(to: NSPoint(x: x - 1.5, y: y + 3))
                } else {
                    path.move(to: NSPoint(x: x - 3, y: y - 1.5))
                    path.line(to: NSPoint(x: x, y: y + 1.5))
                    path.line(to: NSPoint(x: x + 3, y: y - 1.5))
                }
                path.lineWidth = 1.4
                path.lineJoinStyle = .round
                path.lineCapStyle = .round
                (active ? Ink.accent : Ink.dim).setStroke()
                path.stroke()
            }
            let textRect = NSRect(
                x: r.minX + padding, y: r.minY + 6, width: max(12, r.width - padding - 10), height: 21)
            (entry.title as NSString).draw(
                in: textRect,
                withAttributes: [
                    .font: Ink.font(13, entry.level == minLevel || active ? .semibold : .regular),
                    .foregroundColor: active ? Ink.accent : entry.level == minLevel ? Ink.title : Ink.muted,
                    .paragraphStyle: p,
                ])
        }
    }
    override func mouseDown(with event: NSEvent) {
        let idx = Int(convert(event.locationInWindow, from: nil).y / row)
        guard showing.indices.contains(idx) else { return }
        let i = showing[idx]
        let start = CGFloat(entries[i].level - (entries.map(\.level).min() ?? 1)) * 12
        if convert(event.locationInWindow, from: nil).x <= start + 31 && i + 1 < entries.count
            && entries[i + 1].level > entries[i].level
        {
            fold(i)
        } else {
            jump?(entries[i])
        }
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        if !entries.isEmpty {
            addCursorRect(
                NSRect(x: 0, y: 0, width: bounds.width, height: CGFloat(showing.count) * row), cursor: .pointingHand)
        }
    }
}

final class Canvas: NSView, NSTextViewDelegate {
    override var isFlipped: Bool { true }
    let editor = Writer(frame: .zero)
    let reader = ReaderText(frame: .zero)
    let writeScroll = NSScrollView()
    let readScroll = NSScrollView()
    let outlineScroll = NSScrollView()
    let outline = Outline()
    let tabs = NSSegmentedControl(
        labels: PanelTab.allCases.map(\.name), trackingMode: .selectOne, target: nil, action: nil)
    let browser = FolderBrowser(frame: .zero)
    var tab: PanelTab = .outline
    let counter = MetricLabel(labelWithString: "")
    let selectionBar = NSView()
    let formatBar = FormatBar()
    var presentAssistant: (() -> Void)?
    let saveMessage = MetricLabel(labelWithString: "")
    var saveState = "" {
        didSet {
            saveMessage.stringValue = saveState
            saveMessage.textColor = saveState.contains("失败") || saveState.contains("另存") ? .systemOrange : Ink.dim
            saveMessage.toolTip = saveState
        }
    }
    let handle = SideHandle()
    var fadeToken: DispatchWorkItem?
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited], owner: self
        )
        addTrackingArea(t)
        tracking = t
    }
    override func mouseMoved(with event: NSEvent) {
        if Prefs.get("fade", false) { revealControls() }
        super.mouseMoved(with: event)
    }
    override func cancelOperation(_ sender: Any?) {
        if zen { (window?.windowController as? Desk)?.immerse(nil) } else { super.cancelOperation(sender) }
    }
    func resetDesign() {
        readerFresh = false
        if mode == .read {
            needsEditorStyle = true
            let l = firstVisibleLine()
            render()
            go(line: l, moveCaret: false)
        } else {
            editor.updateStyles(all: true)
        }
    }
    var zen = false { didSet { needsLayout = true } }
    let metrics = StatisticsPanel()
    let focusButton = NSButton()
    let typeButton = NSButton()
    private var centering = false
    private var typewriter = false
    private var pendingCenter = false
    let position = NSTextField(labelWithString: "")
    let zoom = NSButton()
    let side = FlatView()
    let rule = FlatView()
    let sideRule = FlatView()
    var onMode: ((ViewMode) -> Void)?
    var onEdit: (() -> Void)?
    var file: URL? {
        didSet {
            browser.current = file
            editor.mediaFile = file
        }
    }
    weak var documentUndo: UndoManager?
    private(set) var mode = ViewMode.write
    private(set) var pointSize: CGFloat = 17
    var outlineVisible = false { didSet { needsLayout = true } }
    private var loading = false
    private var needsEditorStyle = false
    private var centeredViewport = NSSize.zero
    private var blocks: [Block]?
    private var sourceMap = LayoutMap()
    private var readMap = LayoutMap()
    private var pending: DispatchWorkItem?
    private var indexTask: Operation?
    private var counting = false
    private var scaleUpdate: DispatchWorkItem?
    private var lastWidth: CGFloat = 0
    private var readerFresh = false
    private var liveWidth: CGFloat = 0
    private var compactBar = false
    private var count = 0
    private var updating = false
    private var viewport: NSScrollView { mode == .read ? readScroll : writeScroll }
    private var currentText: NSTextView { mode == .read ? reader : editor }
    private var readingWidth: CGFloat { max(240, readScroll.contentSize.width - reader.textContainerInset.width * 2) }
    override init(frame: NSRect) {
        super.init(frame: frame)
        side.fill = Ink.panel
        rule.fill = Ink.hairline
        sideRule.fill = Ink.hairline
        [
            side, sideRule, writeScroll, readScroll, rule, counter, position, zoom, focusButton, typeButton,
            saveMessage, formatBar, handle,
        ].forEach {
            addSubview($0)
        }
        formatBar.invoke = { [weak self] id in self?.runTool(id) }
        side.addSubview(tabs)
        side.addSubview(outlineScroll)
        side.addSubview(browser)
        browser.isHidden = true
        tabs.selectedSegment = PanelTab.outline.rawValue
        tabs.target = self
        tabs.action = #selector(tabChanged)
        tabs.segmentStyle = .rounded
        tabs.controlSize = .small
        tabs.font = Ink.font(12, .medium)
        tabs.setAccessibilityLabel("侧栏内容")
        outlineScroll.hasVerticalScroller = true
        outlineScroll.drawsBackground = false
        outlineScroll.documentView = outline
        outline.autoresizingMask = [.width]
        outline.onFold = { [weak self] in
            guard let self = self else { return }
            self.readerFresh = false
            if self.mode == .read {
                let line = self.firstVisibleLine()
                self.render()
                self.go(line: line, moveCaret: false)
            }
        }
        outline.jump = { [weak self] entry in self?.go(line: entry.line, moveCaret: true) }
        for (scroll, text) in [(writeScroll, editor as NSTextView), (readScroll, reader as NSTextView)] {
            scroll.borderType = .noBorder
            scroll.hasVerticalScroller = true
            scroll.hasHorizontalScroller = false
            scroll.drawsBackground = false
            scroll.autohidesScrollers = true
            scroll.contentView.postsBoundsChangedNotifications = true
            text.isVerticallyResizable = true
            text.isHorizontallyResizable = false
            text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            text.minSize = NSSize(width: 0, height: 1)
            text.autoresizingMask = [.width]
            text.textContainer?.lineFragmentPadding = 0
            text.textContainer?.containerSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
            text.textContainer?.widthTracksTextView = true
            text.drawsBackground = false
            text.backgroundColor = Ink.page
            text.usesFindBar = true
            text.isIncrementalSearchingEnabled = true
            text.delegate = self
            text.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
            scroll.documentView = text
            NotificationCenter.default.addObserver(
                self, selector: #selector(didScroll), name: NSView.boundsDidChangeNotification,
                object: scroll.contentView)
        }
        handle.onWidth = { [weak self] value in
            guard let self = self else { return }
            Prefs.set("sidebar", value == 0 ? 0.0 : Double(max(186, min(self.bounds.width - 338, value))))
            self.needsLayout = true
            self.layoutSubtreeIfNeeded()
            Workspace.changed()
        }
        saveMessage.pressed = { [weak self] in
            guard let doc = self?.window?.windowController?.document as? Note else { return }
            if doc.saving.blocked { doc.saveAs(nil) } else { doc.save(nil) }
        }
        editor.configure()
        editor.onInputLayout = { [weak self] change in
            guard let self = self, !self.loading else { return }
            if self.editor.focusMode { self.editor.needsDisplay = true }
            // Finish Return before the next input method event can ask for a
            // candidate position. Verify again after AppKit's deferred layout.
            if change == .lineBreak { self.centerCaret() }
            self.formatBar.sync(self.editor)
            self.requestCenter()
        }
        editor.setAccessibilityLabel("Markdown 编辑区")
        editor.onLink = { [weak self] target in self?.openLink(target) }
        _ = reader.layoutManager
        reader.isEditable = false
        reader.isSelectable = true
        reader.isRichText = true
        reader.setAccessibilityLabel("阅读区")
        reader.linkTextAttributes = [
            .foregroundColor: Ink.accent, .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand,
        ]
        reader.editAt = { [weak self] index in
            guard let self = self else { return }
            let line = self.readMap.source(at: index)
            self.switchMode(.write)
            self.go(line: line, moveCaret: true)
        }
        reader.toggleTask = { [weak self] offset in self?.toggleReadingTask(at: offset) }
        readScroll.isHidden = true
        for label in [counter, position, saveMessage] {
            label.font = Ink.font(11.5)
            label.textColor = Ink.dim
            label.lineBreakMode = .byTruncatingTail
        }
        counter.toolTip = "查看全文和选中内容的统计  ⇧⌘I"
        counter.setAccessibilityLabel("查看文档统计")
        counter.pressed = { [weak self] in self?.showMetrics() }
        for (button, title, icon, action) in [
            (focusButton, "专注模式  ⇧⌘F", "scope", #selector(focusPressed)),
            (typeButton, "打字机模式  ⇧⌘Y", "keyboard", #selector(typePressed)),
        ] {
            button.isBordered = false
            button.image = NSImage(systemSymbolName: icon, accessibilityDescription: title)
            button.imagePosition = .imageOnly
            button.toolTip = title
            button.target = self
            button.action = action
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(optionsChanged), name: .writingChanged, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(appearanceChanged(_:)), name: Prefs.changes, object: nil)
        optionsChanged()
        revealControls()
        zoom.isBordered = false
        zoom.toolTip = "恢复默认字号  ⌘0"
        zoom.target = self
        zoom.action = #selector(resetSize)
        zoom.setAccessibilityLabel("恢复默认字号")
        frameChanged()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit {
        indexTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }
    override func draw(_ dirtyRect: NSRect) {
        Ink.page.setFill()
        bounds.fill()
    }
    override func layout() {
        super.layout()
        frameChanged()
    }
    private func frameChanged() {
        guard bounds.width >= 300, bounds.height > 100 else { return }
        let sideW = CGFloat(Prefs.get("sidebar", 0.0))
        let sidebar: CGFloat =
            outlineVisible && !zen
            ? min(bounds.width - 330, sideW > 0 ? sideW : min(264, max(190, bounds.width * 0.241))) : 0
        let noBar = zen || Prefs.get("hideBar", false)
        let body = NSRect(x: sidebar, y: 0, width: bounds.width - sidebar, height: bounds.height - (noBar ? 0 : 33))
        let top: CGFloat = Prefs.showsFormatBar && !zen ? FormatBar.height : 0
        formatBar.arrange(NSRect(x: sidebar, y: 0, width: body.width, height: FormatBar.height))
        updateFormatBar()
        for v in [counter, position, zoom, focusButton, typeButton, rule] as [NSView] { v.isHidden = noBar }
        saveMessage.isHidden = noBar || body.width < 680
        side.isHidden = sidebar == 0
        sideRule.isHidden = side.isHidden
        handle.isHidden = side.isHidden
        handle.frame = NSRect(x: sidebar - 3, y: 0, width: 6, height: bounds.height)
        side.frame = NSRect(x: 0, y: 0, width: max(150, sidebar), height: bounds.height)
        sideRule.frame = NSRect(x: sidebar - 1, y: 0, width: 1, height: bounds.height)
        let sideWidth = max(190, sidebar)
        tabs.frame = NSRect(x: 12, y: 13, width: sideWidth - 24, height: 27)
        let tabWidth = floor((sideWidth - 31) / 3)
        for i in 0..<3 where tabs.width(forSegment: i) != tabWidth { tabs.setWidth(tabWidth, forSegment: i) }
        browser.frame = NSRect(x: 0, y: 48, width: sideWidth - 1, height: bounds.height - 48)
        outlineScroll.frame = NSRect(x: 0, y: 54, width: max(150, sidebar) - 1, height: bounds.height - 54)
        outline.resize()
        rule.frame = NSRect(x: sidebar, y: body.maxY, width: body.width, height: 0.6)
        let small = body.width < 490
        if compactBar != small {
            compactBar = small
            updateStatus()
        }
        counter.frame = NSRect(
            x: sidebar + 17, y: body.maxY + 9, width: max(40, body.width - (saveMessage.isHidden ? 306 : 450)),
            height: 18)
        saveMessage.alignment = .right
        saveMessage.frame = NSRect(x: body.maxX - 428, y: body.maxY + 9, width: 132, height: 18)
        focusButton.frame = NSRect(x: body.maxX - 282, y: body.maxY + 4, width: 27, height: 24)
        typeButton.frame = NSRect(x: body.maxX - 250, y: body.maxY + 4, width: 27, height: 24)
        position.alignment = .right
        position.frame = NSRect(x: body.maxX - 222, y: body.maxY + 9, width: 144, height: 18)
        zoom.frame = NSRect(x: body.maxX - 71, y: body.maxY + 4, width: 64, height: 24)
        for (scroll, text) in [(writeScroll, editor as NSTextView), (readScroll, reader as NSTextView)] {
            // The reader always owns the full pane. Keeping each viewport's
            // geometry independent avoids reflow when switching into reading.
            let viewport =
                scroll === writeScroll
                ? NSRect(x: body.minX, y: top, width: body.width, height: body.height - top) : body
            if scroll.frame != viewport { scroll.frame = viewport }
            let w = scroll.contentSize.width
            let padding = round(max(min(46, w * 0.07), (w - Prefs.width) / 2))
            let vertical =
                (text === editor && typewriter)
                ? ceil(scroll.contentSize.height * max(Prefs.center, 1 - Prefs.center))
                : (body.width > 620 ? 42.0 : 29.0)
            let inset = NSSize(width: padding, height: vertical)
            if text.textContainerInset != inset { text.textContainerInset = inset }
            text.minSize = NSSize(width: 0, height: scroll.contentSize.height)
            if abs(text.frame.width - w) > 0.5 || text.frame.height < scroll.contentSize.height {
                text.setFrameSize(NSSize(width: w, height: max(text.frame.height, scroll.contentSize.height)))
            }
        }
        if centeredViewport != writeScroll.contentSize {
            centeredViewport = writeScroll.contentSize
            if typewriter && mode != .read && !centering && !loading { requestCenter() }
        }
        let actualWidth = editor.textContainer?.containerSize.width ?? 0
        if abs(actualWidth - liveWidth) > 0.5 {
            liveWidth = actualWidth
            if mode != .read && !editor.sourceMode && (editor.string.contains("|") || editor.string.contains("![")) {
                editor.updateStyles(all: true)
            }
            if mode == .read && editor.string.contains("|") { needsEditorStyle = true }
        }
        if mode == .read && abs(lastWidth - readingWidth) > 2, let data = blocks,
            data.contains(where: { $0.runs.contains(where: { $0.image != nil }) })
        {
            scaleUpdate?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self = self, self.mode == .read else { return }
                let line = self.firstVisibleLine()
                self.render()
                self.go(line: line, moveCaret: false)
            }
            scaleUpdate = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
        }
    }
    @objc func focusPressed() { WritingOption.focus.enabled.toggle() }
    @objc func typePressed() {
        if window?.firstResponder === typeButton { window?.makeFirstResponder(editor) }
        WritingOption.typewriter.enabled.toggle()
    }
    @objc func optionsChanged() {
        let old = typewriter
        typewriter = WritingOption.typewriter.enabled
        editor.focusMode = WritingOption.focus.enabled
        focusButton.contentTintColor = editor.focusMode ? Ink.accent : Ink.dim
        typeButton.contentTintColor = typewriter ? Ink.accent : Ink.dim
        editor.needsDisplay = true
        guard old != typewriter else { return }
        // Keep the visible text anchored when removing the half-window margins.
        // The clip's absolute offset still includes the old top inset.
        let clip = writeScroll.contentView
        let textTop = clip.bounds.minY - editor.textContainerOrigin.y
        frameChanged()
        guard mode != .read else { return }
        if typewriter {
            centerCaret()
            requestCenter()
        } else {
            writeScroll.layoutSubtreeIfNeeded()
            // Changing the inset alone leaves the extended document height in
            // place until the next keystroke, especially on the very last line.
            editor.sizeToFit()
            var target = clip.bounds
            target.origin.y = textTop + editor.textContainerOrigin.y
            clip.scroll(to: clip.constrainBoundsRect(target).origin)
            writeScroll.reflectScrolledClipView(clip)
            editor.scrollToVisible(editor.lineForCaret)
        }
        // The selection hasn't changed, so AppKit may still draw its insertion
        // point at the old origin. Don't reset the selection or end composition.
        editor.updateInsertionPointStateAndRestartTimer(true)
        editor.inputContext?.invalidateCharacterCoordinates()
    }
    func requestCenter() {
        guard typewriter, mode != .read, !centering, !pendingCenter else { return }
        pendingCenter = true
        DispatchQueue.main.async { [weak self] in
            self?.pendingCenter = false
            self?.centerCaret()
        }
    }
    func centerCaret() {
        guard typewriter, mode != .read, !centering else { return }
        centering = true
        defer { centering = false }
        writeScroll.layoutSubtreeIfNeeded()
        let clip = writeScroll.contentView
        let y = max(0, round(editor.lineForCaret.midY - clip.bounds.height * Prefs.center))
        if editor.frame.height < y + clip.bounds.height {
            editor.setFrameSize(NSSize(width: editor.frame.width, height: y + clip.bounds.height))
        }
        if abs(clip.bounds.minY - y) > 0.4 {
            clip.scroll(to: NSPoint(x: 0, y: y))
            writeScroll.reflectScrolledClipView(clip)
            if editor.hasMarkedText() { editor.inputContext?.invalidateCharacterCoordinates() }
        }
    }
    func updateMetrics() {
        let r = currentText.selectedRange()
        let raw = currentText.string as NSString
        metrics.refresh(editor.string, r.length > 0 && r.end <= raw.length ? raw.substring(with: r) : nil)
    }
    func showMetrics() {
        updateMetrics()
        metrics.toggle(from: counter)
    }
    func load(_ value: String, url: URL?, size: CGFloat = 17) {
        loading = true
        defer { loading = false }
        pending?.cancel()
        pending = nil
        scaleUpdate?.cancel()
        scaleUpdate = nil
        if writeScroll.isFindBarVisible { writeScroll.isFindBarVisible = false }
        if readScroll.isFindBarVisible { readScroll.isFindBarVisible = false }
        file = url
        outline.clearFolds()
        pointSize = max(12, min(28, size))
        editor.pointSize = pointSize
        editor.string = value
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        // Opening in reading mode only needs the reader layout. Defer the
        // editable Markdown styling until the first switch back to editing.
        needsEditorStyle = mode == .read
        if !needsEditorStyle { editor.updateStyles(all: true) }
        blocks = nil
        readerFresh = false
        refreshIndex()
        if mode == .read {
            render()
            readScroll.contentView.scroll(to: .zero)
            readScroll.reflectScrolledClipView(readScroll.contentView)
        } else if typewriter {
            centerCaret()
        } else {
            writeScroll.contentView.scroll(to: .zero)
            writeScroll.reflectScrolledClipView(writeScroll.contentView)
        }
        updateStatus()
    }
    func undoManager(for view: NSTextView) -> UndoManager? { documentUndo }
    private func toggleReadingTask(at offset: Int) {
        guard mode == .read, !editor.hasMarkedText(), editor.isEditable,
            let raw = editor.textStorage?.mutableString, offset > 0, offset + 1 < raw.length,
            let done = blocks?.first(where: { $0.taskOffset == offset })?.done else { return }
        let marker = raw.substring(with: NSRange(location: offset - 1, length: 3))
        guard done ? (marker == "[x]" || marker == "[X]") : marker == "[ ]" else { return }
        editor.breakUndoCoalescing()
        let range = NSRange(location: offset, length: 1)
        editor.performEdit(Edit(range, done ? " " : "x", editor.selectedRange()), scroll: false)
        editor.breakUndoCoalescing()
        documentUndo?.setActionName(done ? "取消完成任务" : "完成任务")
    }

    // A checkbox edit, undo or redo changes one UTF-16 unit. Recompose just
    // its paragraph so a long article's pictures and scroll position stay put.
    private func refreshReadingTask() -> Bool {
        guard let offset = editor.replacedCharacter, let raw = editor.textStorage?.mutableString,
            offset < raw.length, let i = blocks?.firstIndex(where: { $0.taskOffset == offset }),
            var block = blocks?[i], let old = block.done else { return false }
        let mark = raw.substring(with: NSRange(location: offset, length: 1))
        let done = mark != " "
        guard mark == " " || mark == "x" || mark == "X", old != done else { return false }
        block.done = done
        block.marker = done ? "☑" : "☐"
        let row = Article.compose([block], size: pointSize, width: readingWidth, file: file, interactive: true)
        guard reader.replaceTask(at: readMap.offset(block.line), source: offset, with: row.value) else { return false }
        blocks?[i] = block
        return true
    }

    func textDidChange(_ notification: Notification) {
        guard !loading, notification.object as? NSTextView === editor else { return }
        indexTask?.cancel()
        pending?.cancel()
        pending = nil
        onEdit?()
        if Prefs.get("fade", false) { revealControls() }
        if mode == .read {
            needsEditorStyle = true
            let clip = readScroll.contentView
            let origin = clip.bounds.origin
            let selection = reader.selectedRange()
            if !refreshReadingTask() {
                // Undo can also reach an earlier, unrelated edit made in writing mode.
                blocks = nil
                readerFresh = false
                refreshIndex()
                render()
            } else if counting {
                // The first click can cancel a large document's pending word count.
                refreshIndex()
            }
            if selection.end <= (reader.textStorage?.length ?? 0), reader.selectedRange() != selection {
                reader.setSelectedRange(selection)
            }
            clip.scroll(to: origin)
            readScroll.reflectScrolledClipView(clip)
            updateStatus()
            return
        }
        editor.updateStyles()
        formatBar.sync(editor)
        blocks = nil
        readerFresh = false
        requestCenter()
        let job = DispatchWorkItem { [weak self] in self?.refreshIndex() }
        pending = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: job)
    }
    func textViewDidChangeSelection(_ notification: Notification) {
        if loading || updating { return }
        updating = true
        defer { updating = false }
        if mode != .read && notification.object as? NSTextView === editor {
            editor.updateStyles()
            if editor.focusMode { editor.needsDisplay = true }
            requestCenter()
            highlightSelection()
            updateBar()
        }
        updateStatus()
    }
    private func refreshIndex() {
        pending?.cancel()
        pending = nil
        let text = editor.string
        let raw = text as NSString
        indexTask?.cancel()
        counting = false
        let delayed = raw.length > 22000 && mode != .read && blocks == nil
        if !delayed { count = Format.bodyCount(text) } else { counting = true }
        var positions = LayoutMap()
        positions.append(0, 0)
        var i = 0
        var line = 0
        while i < raw.length {
            var end = 0
            raw.getLineStart(nil, end: &end, contentsEnd: nil, for: NSRange(location: i, length: 0))
            if end <= i { break }
            i = end
            if i < raw.length || raw.character(at: i - 1) == 10 {
                line += 1
                positions.append(line, i)
            }
        }
        sourceMap = positions
        if delayed {
            if loading { outline.entries = [] }
            indexTask = Markdown.prepare(text) { [weak self] parsed, words in
                guard let self = self, !self.loading, self.editor.string == text else { return }
                if self.blocks == nil { self.blocks = parsed }
                self.counting = false
                self.count = words
                self.presentIndex()
            }
            updateStatus()
            return
        }
        presentIndex()
    }
    private func presentIndex() {
        let text = editor.string
        let positions = sourceMap
        if (outlineVisible && tab == .outline) || mode == .read {
            if blocks == nil { blocks = Markdown.shared.parse(text) }
            outline.entries = (blocks ?? []).compactMap { b in
                guard b.heading > 0 else { return nil }
                return Heading(
                    title: b.runs.map(\.text).joined(), level: b.heading, line: b.line,
                    offset: positions.offset(b.line))
            }
        }
        updateStatus()
        didScroll()
        highlightSelection()
    }
    func updateStatus() {
        updateFormatBar()
        let selection = currentText.selectedRange()
        var label = "\(count.formatted()) 字"
        if !compactBar, selection.length > 0, selection.end <= (currentText.string as NSString).length {
            let sub = (currentText.string as NSString).substring(with: selection)
            label += "    ·    已选 \(Format.bodyCount(sub)) 字"
        } else if !compactBar && count > 0 {
            label += "    ·    约 \(max(1,(count+399)/400)) 分钟读完"
        }
        counter.stringValue = counting ? "正在统计…" : (compactBar ? label : label + "  ⌃")
        if metrics.popover.isShown { updateMetrics() }
        if mode == .read {
            position.stringValue = "双击段落回到写作"
        } else {
            let i = sourceMap.source(at: selection.location)
            let loc = max(0, selection.location - sourceMap.offset(i))
            position.stringValue = "第 \(i+1) 行    第 \(loc+1) 列"
        }
        zoom.attributedTitle = NSAttributedString(
            string: "\(Int(round(pointSize/17*100)))%",
            attributes: [.foregroundColor: Ink.muted, .font: Ink.font(11.5, .medium)])
    }
    func setSize(_ value: CGFloat) {
        let line = firstVisibleLine()
        pointSize = max(12, min(28, value))
        editor.pointSize = pointSize
        readerFresh = false
        if mode == .read {
            needsEditorStyle = true
            render()
        } else {
            editor.updateStyles(all: true)
        }
        if typewriter && mode != .read { requestCenter() } else { go(line: line, moveCaret: false) }
        updateStatus()
        #if !SELFTEST
            UserDefaults.standard.set(Double(pointSize), forKey: "FontSize")
        #endif
    }
    @objc private func resetSize() { setSize(17) }
    @objc func tabChanged() {
        if let next = PanelTab(rawValue: tabs.selectedSegment) { selectPanel(next) }
    }
    func prepareTab(from original: Canvas) {
        pointSize = original.pointSize
        mode = original.mode
        writeScroll.isHidden = mode == .read
        readScroll.isHidden = mode != .read
        focusButton.isEnabled = mode != .read
        typeButton.isEnabled = mode != .read
        editor.sourceMode = mode == .source
        onMode?(mode)
        tab = original.tab
        tabs.selectedSegment = tab.rawValue
        outlineVisible = original.outlineVisible
        outlineScroll.isHidden = tab != .outline
        browser.isHidden = tab == .outline
        layoutSubtreeIfNeeded()
        browser.inherit(original.browser)
    }
    func selectPanel(_ next: PanelTab, root: URL? = nil) {
        if next == tab && outlineVisible && next != .outline && (root == nil || root == browser.root) {
            browser.show(root ?? browser.root, articles: next == .articles)
            return
        }
        tab = next
        tabs.selectedSegment = next.rawValue
        outlineVisible = true
        outlineScroll.isHidden = next != .outline
        browser.isHidden = next == .outline
        if next != .outline {
            var chosen = root ?? browser.root
            #if !SELFTEST
                if chosen == nil, let saved = UserDefaults.standard.string(forKey: "ChosenDirectory") {
                    chosen = URL(fileURLWithPath: saved, isDirectory: true)
                }
            #endif
            browser.show(chosen, articles: next == .articles)
        } else {
            refreshIndex()
        }
        rememberPanel()
    }
    func toggleOutline() {
        if !outlineVisible {
            selectPanel(tab)
            return
        }
        outlineVisible = false
        rememberPanel()
    }
    private func rememberPanel() {
        needsLayout = true
        layoutSubtreeIfNeeded()
        #if !SELFTEST
            UserDefaults.standard.set(outlineVisible, forKey: "ShowOutline")
        #endif
    }
    func switchMode(_ next: ViewMode) {
        selectionBar.isHidden = true
        if next == mode {
            window?.makeFirstResponder(currentText)
            return
        }
        if editor.hasMarkedText() { editor.unmarkText() }
        if pending != nil { refreshIndex() }
        let line = firstVisibleLine()
        let returning = mode == .read && next != .read
        var fromReader: Int?
        if returning && reader.selectedRange().length > 0, let lm = reader.layoutManager, let tc = reader.textContainer
        {
            let rect = reader.visibleRect.offsetBy(dx: -reader.textContainerOrigin.x, dy: -reader.textContainerOrigin.y)
            let visible = lm.characterRange(
                forGlyphRange: lm.glyphRange(forBoundingRect: rect, in: tc), actualGlyphRange: nil)
            let range = NSIntersectionRange(visible, reader.selectedRange())
            if range.length > 0 { fromReader = readMap.source(at: range.location) }
        }
        if next == .read {
            if blocks == nil { blocks = Markdown.shared.parse(editor.string) }
            guard blocks != nil else {
                NSSound.beep()
                onMode?(mode)
                return
            }
        }
        mode = next
        focusButton.isEnabled = next != .read
        typeButton.isEnabled = next != .read
        if next == .read {
            render()
        } else if needsEditorStyle || editor.sourceMode != (next == .source) {
            editor.sourceMode = next == .source
            editor.updateStyles(all: true)
            needsEditorStyle = false
        }
        writeScroll.isHidden = next == .read
        readScroll.isHidden = next != .read
        viewport.isFindBarVisible = false
        go(line: line, moveCaret: false)
        if returning {
            // Never let the next input replace a selection left in a different
            // paragraph. Keep the exact column only while it is still on screen.
            let visible = writeScroll.contentView.bounds
            let caret = editor.lineForCaret
            if fromReader != nil || editor.selectedRange().length > 0
                || caret.midY < visible.minY || caret.midY > visible.maxY
            {
                editor.setSelectedRange(
                    NSRange(location: min(sourceMap.offset(fromReader ?? line), editor.string.utf16.count), length: 0))
                editor.scrollToVisible(editor.lineForCaret)
            }
        }
        window?.makeFirstResponder(currentText)
        onMode?(next)
        requestCenter()
        updateStatus()
        didScroll()
    }
    private func render() {
        guard let blocks = blocks else { return }
        if readerFresh && abs(lastWidth - readingWidth) < 0.5 {
            reader.setSelectedRange(NSRange(location: 0, length: 0))
            return
        }
        let folded = Set(
            outline.collapsed.compactMap { outline.entries.indices.contains($0) ? outline.entries[$0].line : nil })
        var level = 0
        let visible =
            folded.isEmpty
            ? blocks
            : blocks.filter { b in
                if level > 0 {
                    if b.heading == 0 || b.heading > level { return false }
                    level = 0
                }
                if b.heading > 0 && folded.contains(b.line) { level = b.heading }
                return true
            }
        let article = Article.compose(visible, size: pointSize, width: readingWidth, file: file, interactive: true)
        readerFresh = !blocks.contains { $0.runs.contains { $0.image != nil } }
        lastWidth = readingWidth
        readMap = article.map
        reader.textStorage?.setAttributedString(article.value)
        reader.setSelectedRange(NSRange(location: 0, length: 0))
        reader.needsDisplay = true
    }
    func firstVisibleLine() -> Int {
        let t = currentText
        guard viewport.contentView.bounds.minY > t.textContainerOrigin.y, let lm = t.layoutManager,
            let tc = t.textContainer, lm.numberOfGlyphs > 0
        else { return 0 }
        let y = viewport.contentView.bounds.minY - t.textContainerOrigin.y + 2
        let glyph = lm.glyphIndex(for: NSPoint(x: 0, y: y), in: tc)
        if glyph >= lm.numberOfGlyphs { return 0 }
        let idx = lm.characterIndexForGlyph(at: glyph)
        return mode == .read ? readMap.source(at: idx) : sourceMap.source(at: idx)
    }
    private func highlightSelection() {
        guard outlineVisible, tab == .outline, mode != .read else { return }
        let line = sourceMap.source(at: editor.selectedRange().location)
        outline.highlighted =
            outline.entries.lastIndex(where: { $0.line <= line }) ?? (outline.entries.isEmpty ? -1 : 0)
    }
    @objc func didScroll() {
        selectionBar.isHidden = true
        if file != nil && !loading { Workspace.changed() }
        guard outlineVisible && tab == .outline else { return }
        let line = firstVisibleLine()
        outline.highlighted =
            outline.entries.lastIndex(where: { $0.line <= line }) ?? (outline.entries.isEmpty ? -1 : 0)
    }
    func go(line: Int, moveCaret: Bool) {
        let t = currentText
        let target = mode == .read ? readMap.offset(line) : sourceMap.offset(line)
        let idx = min(target, (t.string as NSString).length)
        if moveCaret {
            window?.makeFirstResponder(t)
            t.setSelectedRange(NSRange(location: idx, length: 0))
            if typewriter && mode != .read {
                centerCaret()
                highlightSelection()
                return
            }
        }
        guard let lm = t.layoutManager, let container = t.textContainer else { return }
        lm.ensureLayout(for: container)
        var y: CGFloat = 0
        if idx > 0 && lm.numberOfGlyphs > 0 && line > 0 {
            let glyph = lm.glyphIndexForCharacter(at: min(idx, (t.string as NSString).length - 1))
            if glyph < lm.numberOfGlyphs { y = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY }
        }
        let clip = viewport.contentView
        let dest = max(0, min(y, t.bounds.height - clip.bounds.height))
        clip.scroll(to: NSPoint(x: 0, y: dest))
        viewport.reflectScrolledClipView(clip)
        if moveCaret { requestCenter() }
        if moveCaret { outline.highlighted = outline.entries.lastIndex(where: { $0.line <= line }) ?? -1 }
    }
    func format(_ action: String) {
        guard !editor.hasMarkedText() else { return }
        if mode == .read { switchMode(.write) }
        window?.makeFirstResponder(editor)
        if let edit = Format.command(action, editor.string as NSString, editor.selectedRange()) {
            editor.breakUndoCoalescing()
            editor.performEdit(edit)
            editor.breakUndoCoalescing()
            formatBar.sync(editor)
        }
    }
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let href = link as? String {
            openLink(href)
        } else if let url = link as? URL {
            openLink(url.absoluteString)
        }
        return true
    }
    private func openLink(_ text: String) {
        if text.hasPrefix("#") {
            let fragment = String(text.dropFirst()).removingPercentEncoding?.lowercased() ?? ""
            if blocks == nil { blocks = Markdown.shared.parse(editor.string) }
            if let b = blocks?.first(where: {
                $0.heading > 0
                    && $0.runs.map(\.text).joined().lowercased().replacingOccurrences(of: " ", with: "-") == fragment
            }) {
                go(line: b.line, moveCaret: true)
            }
        } else if let url = URL(string: text), ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") {
            NSWorkspace.shared.open(url)
        }
    }
}
