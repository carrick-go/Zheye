import AppKit

/// A fixed row in the document pane. The app's window toolbar and the small
/// selection popover can be switched independently.
final class FormatBar: Pane {
    static let height: CGFloat = 44
    static let paragraphNames = ["正文", "一级标题", "二级标题", "三级标题", "四级标题", "五级标题", "六级标题"]
    struct Tool {
        let id: String, symbol: String, title: String, key: String
        let group: Int
        init(_ group: Int, _ id: String, _ symbol: String, _ title: String, _ key: String = "") {
            self.group = group
            self.id = id
            self.symbol = symbol
            self.title = title
            self.key = key
        }
    }

    static let tools = [
        Tool(0, "paragraph", "chevron.down", "正文与标题"),
        Tool(1, "bold", "bold", "粗体", "⌘B"), Tool(1, "italic", "italic", "斜体", "⌘I"),
        Tool(1, "strike", "strikethrough", "删除线", "⇧⌘X"),
        Tool(1, "inline", "chevron.left.forwardslash.chevron.right", "行内代码", "⌘E"),
        Tool(2, "ul", "list.bullet", "无序列表", "⇧⌘U"), Tool(2, "ol", "list.number", "有序列表", "⇧⌘O"),
        Tool(2, "task", "checklist", "任务列表", "⇧⌘T"), Tool(2, "quote", "text.quote", "引用", "⌥⌘Q"),
        Tool(3, "link", "link", "链接", "⌘K"), Tool(3, "picture", "photo", "插入图片", "⇧⌘P"),
        Tool(3, "grid", "tablecells", "插入或编辑表格", "⌥⌘T"),
        Tool(3, "code", "curlybraces", "代码块", "⇧⌘C"), Tool(3, "rule", "minus", "分隔线"),
        Tool(4, "assist", "sparkles", "写作助手", "⇧⌘A"), Tool(4, "more", "ellipsis", "更多格式"),
    ]
    // Priority changes visibility only. Button order and row height are stable.
    private static let collapse = [
        "rule", "code", "inline", "quote", "assist", "picture", "grid", "strike", "ol", "link", "task", "ul", "italic",
    ]
    private(set) var buttons = [String: FormatKey]()
    private(set) var overflow = [Tool]()
    private(set) var context = FormatContext()
    private var rules = [CGFloat]()
    private var arrangedWidth: CGFloat = -1
    var invoke: ((String) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityLabel("格式工具栏")
        for tool in Self.tools {
            let button = FormatKey(tool)
            button.target = self
            button.action = #selector(pressed(_:))
            buttons[tool.id] = button
            addSubview(button)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func arrange(_ rect: NSRect) {
        if frame != rect { frame = rect }
        let width = floor(rect.width)
        guard width != arrangedWidth else { return }
        arrangedWidth = width
        let compact = width < 684
        let step: CGFloat = compact ? 30 : 33
        let spacing: CGFloat = compact ? 9 : 15
        let inset: CGFloat = compact ? 9 : 16
        func size(_ tool: Tool) -> CGFloat {
            if tool.id == "paragraph" { return compact ? 68 : 96 }
            if tool.id == "assist" && width >= 750 { return 100 }
            return step
        }
        var shown = Self.tools
        func length() -> CGFloat {
            let groups = Set(shown.map(\.group))
            return shown.reduce(CGFloat(0)) { $0 + size($1) } + CGFloat(groups.count - 1) * spacing
        }
        for id in Self.collapse {
            if length() <= width - inset * 2 { break }
            shown.removeAll { $0.id == id }
        }
        let visible = Set(shown.map(\.id))
        overflow = Self.tools.filter { !visible.contains($0.id) }
        for (id, button) in buttons { button.isHidden = !visible.contains(id) }
        var x = floor((width - length()) / 2)
        var last = 0
        rules.removeAll(keepingCapacity: true)
        for tool in shown {
            if tool.group != last {
                rules.append(floor(x + spacing / 2))
                x += spacing
            }
            let w = size(tool)
            buttons[tool.id]?.frame = NSRect(x: x + 1, y: 7, width: w - 2, height: 29)
            x += w
            last = tool.group
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        Ink.page.setFill()
        bounds.fill()
        Ink.hairline.setFill()
        let pixel = 1 / (window?.backingScaleFactor ?? 2)
        NSRect(x: 0, y: bounds.height - pixel, width: bounds.width, height: pixel).fill()
        for x in rules { NSRect(x: x, y: 13, width: pixel, height: 17).fill() }
    }

    func sync(_ editor: Writer) {
        guard !isHidden else { return }
        let usable = editor.isEditable && !editor.hasMarkedText()
        let range = editor.selectedRange()
        let next = usable ? FormatContext(editor, range) : context
        for (id, b) in buttons {
            let enabled = usable && (id != "assist" || range.length > 0)
            if b.isEnabled != enabled { b.isEnabled = enabled }
            let active = next.active.contains(id) || (id == "more" && overflow.contains { next.active.contains($0.id) })
            if (b.state == .on) != active { b.state = active ? .on : .off }
        }
        if next.level != context.level { buttons["paragraph"]?.level = next.level }
        context = next
    }

    private func item(_ menu: NSMenu, _ name: String, _ id: String, _ checked: Bool = false) {
        let entry = menu.add(name, #selector(picked(_:)), target: self)
        entry.representedObject = id
        entry.state = checked ? .on : .off
    }

    func menuFor(_ id: String) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if id == "paragraph" {
            for (i, name) in Self.paragraphNames.enumerated() {
                if i == 1 { menu.sep() }
                item(
                    menu, name, i == 0 ? "body" : "h\(i)",
                    i == context.level && (i != 0 || context.active.isDisjoint(with: ["quote", "ul", "ol", "task"])))
            }
        } else {
            var previous: Int?
            for tool in overflow {
                if let last = previous, last != tool.group { menu.sep() }
                item(menu, tool.title, tool.id, context.active.contains(tool.id))
                menu.items.last?.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: tool.title)
                menu.items.last?.isEnabled = buttons[tool.id]?.isEnabled ?? false
                previous = tool.group
            }
            if !overflow.isEmpty { menu.sep() }
            item(menu, "复制为富文本", "rich")
            item(menu, "插入表格源码", "table")
            if context.active.contains("code") { Menus.codeOptions(menu) }
            menu.sep()
            item(menu, "隐藏格式工具栏", "hide")
        }
        return menu
    }

    @objc private func pressed(_ sender: FormatKey) {
        guard !isHidden, !sender.isHidden, sender.isEnabled else { return }
        let id = sender.tool.id
        if id == "paragraph" || id == "more" {
            menuFor(id).popUp(positioning: nil, at: NSPoint(x: sender.frame.minX, y: sender.frame.maxY + 3), in: self)
        } else {
            invoke?(id)
        }
    }
    @objc private func picked(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String, sender.isEnabled { invoke?(id) }
    }
}

/// Keep the native AppKit button target, accessibility, and mouse tracking.
/// Draw the glyphs against the selected paper color rather than a fixed bezel.
final class FormatKey: NSButton {
    let tool: FormatBar.Tool
    private var tracking: NSTrackingArea?
    private var hovered = false { didSet { needsDisplay = true } }
    var level = 0 {
        didSet {
            setAccessibilityLabel("段落样式，" + FormatBar.paragraphNames[level])
            needsDisplay = true
        }
    }
    override var wantsUpdateLayer: Bool { false }
    override var isFlipped: Bool { true }
    init(_ tool: FormatBar.Tool) {
        self.tool = tool
        super.init(frame: .zero)
        title = ""
        identifier = NSUserInterfaceItemIdentifier("format." + tool.id)
        isBordered = false
        refusesFirstResponder = true
        setButtonType(.momentaryChange)
        toolTip = tool.title + (tool.key.isEmpty ? "" : "  " + tool.key)
        setAccessibilityLabel(tool.id == "paragraph" ? "段落样式，正文" : tool.title)
        if tool.id == "assist" { toolTip = "选中文字后打开写作助手  ⇧⌘A" }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking = tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        tracking = t
        addTrackingArea(t)
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func draw(_ dirtyRect: NSRect) {
        let active = state == .on || level != 0
        let tint = active || tool.id == "assist" ? Ink.accent : Ink.text
        if active || (isEnabled && (hovered || isHighlighted)) {
            (isHighlighted
                ? Ink.accent.withAlphaComponent(0.18) : active ? Ink.wash : Ink.text.withAlphaComponent(0.07)).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        let alpha: CGFloat = isEnabled ? 1 : 0.38
        func label(_ s: String, _ x: CGFloat, _ size: CGFloat = 12.5) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: Ink.font(size, .medium), .foregroundColor: tint.withAlphaComponent(alpha),
            ]
            let height = (s as NSString).size(withAttributes: attributes).height
            (s as NSString).draw(at: NSPoint(x: x, y: round((bounds.height - height) / 2)), withAttributes: attributes)
        }
        let menu = tool.id == "paragraph"
        let wideAI = tool.id == "assist" && bounds.width > 65
        if menu {
            let name = bounds.width > 70 || level == 0 ? FormatBar.paragraphNames[level] : "H\(level)"
            label(name, 9)
        } else if wideAI {
            label("写作助手", 33, 12)
        }
        let weight: NSFont.Weight = menu || tool.id == "more" ? .semibold : .medium
        let config = NSImage.SymbolConfiguration(pointSize: menu ? 9 : 14, weight: weight)
            .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
        if let symbol = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(
            config)
        {
            let size = symbol.size
            let x: CGFloat = menu ? bounds.width - 15 : wideAI ? 18 : bounds.midX
            let target = NSRect(
                x: round(x - size.width / 2), y: round(bounds.midY - size.height / 2), width: size.width,
                height: size.height)
            symbol.draw(
                in: target, from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
        } else {
            label(menu ? "⌄" : String(tool.title.prefix(1)), menu ? bounds.width - 16 : 8)
        }
    }
}

extension Prefs {
    static var showsFormatBar: Bool { Self.get("formatBar", true) }
    static func toggleFormatBar() {
        set("formatBar", !showsFormatBar)
        NotificationCenter.default.post(name: changes, object: "formatBar")
    }
}

extension Desk {
    @objc func toggleFormatBar(_ sender: Any?) { Prefs.toggleFormatBar() }
}

extension Canvas {
    func updateFormatBar() {
        let hidden = !Prefs.showsFormatBar || mode == .read || zen
        if formatBar.isHidden != hidden { formatBar.isHidden = hidden }
        formatBar.sync(editor)
    }
    func formatBarPreferenceChanged() {
        selectionBar.isHidden = true
        let visible = mode != .read && editor.lineForCaret.intersects(writeScroll.contentView.bounds)
        needsLayout = true
        layoutSubtreeIfNeeded()
        guard mode != .read, !zen else { return }
        if WritingOption.typewriter.enabled {
            centerCaret()
            requestCenter()
        } else if visible {
            editor.scrollToVisible(editor.lineForCaret)
        }
        editor.updateInsertionPointStateAndRestartTimer(true)
        if editor.hasMarkedText() { editor.inputContext?.invalidateCharacterCoordinates() }
    }
    func runTool(_ id: String) {
        guard !formatBar.isHidden, mode != .read, !zen, editor.isEditable, !editor.hasMarkedText(),
            window?.attachedSheet == nil
        else { return }
        if id == "hide" {
            Prefs.toggleFormatBar()
            return
        }
        let desk = window?.windowController as? Desk
        window?.makeFirstResponder(editor)
        selectionBar.isHidden = true
        switch id {
        case "link": desk?.linkPanel()
        case "picture": desk?.choosePicture(nil)
        case "grid": desk?.tableEditor(nil)
        case "rich":
            let item = NSMenuItem()
            item.tag = ClipForm.rich.rawValue
            desk?.copyAs(item)
        case "assist": presentAssistant?()
        default:
            format(id)
            selectionBar.isHidden = true
        }
    }
}
