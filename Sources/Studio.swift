import AppKit

// Small controls shared by the editor's sheets. Retain the sheet for the duration
// of presentation; actions do not change the current document behind a sheet.
final class Action: NSButton {
    var run: () -> Void = {}
    init(_ name: String, _ action: @escaping () -> Void) {
        super.init(frame: .zero)
        title = name
        bezelStyle = .rounded
        target = self
        self.action = #selector(press)
        run = action
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func press() { run() }
}
final class Choices: NSPopUpButton {
    var changed: (Int) -> Void = { _ in }
    init(_ names: [String], _ index: Int, _ action: @escaping (Int) -> Void = { _ in }) {
        super.init(frame: .zero, pullsDown: false)
        addItems(withTitles: names)
        selectItem(at: max(0, min(index, names.count - 1)))
        target = self
        self.action = #selector(change)
        changed = action
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func change() { changed(indexOfSelectedItem) }
}
class Pane: NSView {
    override var isFlipped: Bool { true }
    @discardableResult
    func put<T: NSView>(_ v: T, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat = 26) -> T {
        v.frame = NSRect(x: x, y: y, width: width, height: height)
        addSubview(v)
        return v
    }
    @discardableResult
    func caption(
        _ title: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ size: CGFloat = 13,
        _ bold: Bool = false, _ color: NSColor = .labelColor
    ) -> NSTextField {
        let v = NSTextField(labelWithString: title)
        v.font = Ink.font(size, bold ? .semibold : .regular)
        v.textColor = color
        v.lineBreakMode = .byTruncatingTail
        return put(v, x, y, w, ceil(size * 1.6))
    }
    func line(_ y: CGFloat) {
        let b = NSBox()
        b.boxType = .separator
        put(b, 20, y, bounds.width - 40, 1)
    }
    @discardableResult
    func textBox(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ h: CGFloat, editable: Bool = false)
        -> NSTextView
    {
        let sc = put(NSScrollView(), x, y, width, h)
        sc.hasVerticalScroller = true
        sc.autohidesScrollers = true
        sc.borderType = .bezelBorder
        let v = NSTextView(frame: NSRect(x: 0, y: 0, width: width - 4, height: h - 4))
        v.isRichText = false
        v.isEditable = editable
        v.isSelectable = true
        v.allowsUndo = editable
        v.autoresizingMask = [.width]
        v.isHorizontallyResizable = false
        v.isVerticallyResizable = true
        v.textContainer?.widthTracksTextView = true
        v.textContainerInset = NSSize(width: 9, height: 9)
        v.font = Ink.font(14)
        v.textColor = .textColor
        v.string = text
        sc.documentView = v
        return v
    }
}
class Sheet: Pane {
    private(set) weak var panel: NSPanel?
    var onClose: () -> Void = {}
    var first: NSView?
    init(_ title: String, _ width: CGFloat, _ height: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        caption(title, 23, 17, width - 40, 17, true)
    }
    required init?(coder: NSCoder) { fatalError() }
    @discardableResult
    func button(_ title: String, _ x: CGFloat, _ width: CGFloat = 90, key: String = "", _ go: @escaping () -> Void)
        -> Action
    {
        let b = put(Action(title, go), x, bounds.height - 48, width, 32)
        b.keyEquivalent = key
        return b
    }
    func cancel(_ title: String = "取消") {
        button(title, 14, key: "\u{1b}") { [weak self] in self?.close() }
    }
    func show(_ parent: NSWindow) {
        guard parent.attachedSheet == nil else { return }
        let p = NSPanel(contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.contentView = self
        p.initialFirstResponder = first
        panel = p
        parent.beginSheet(p) { [self] _ in
            onClose()
            p.orderOut(nil)
            p.contentView = nil
        }
        if let first = first { p.makeFirstResponder(first) }
    }
    func close() {
        guard let p = panel else { return }
        p.sheetParent?.endSheet(p)
    }
}

enum Prefs {
    private static var cached = [String: Any]()
    #if SELFTEST
        private static var mock = [String: Any]()
    #endif
    static func get<T>(_ key: String, _ initial: T) -> T {
        #if SELFTEST
            return mock[key] as? T ?? initial
        #else
            if let hit = cached[key] as? T { return hit }
            let value = UserDefaults.standard.object(forKey: "studio." + key) as? T ?? initial
            cached[key] = value
            return value
        #endif
    }
    static func set(_ key: String, _ value: Any) {
        #if SELFTEST
            mock[key] = value
        #else
            cached[key] = value
            UserDefaults.standard.set(value, forKey: "studio." + key)
        #endif
    }
    static let changes = Notification.Name("local.chale.Zheye.design")
    static let centers = [0.4, 0.5, 0.6]
    static var center: CGFloat { CGFloat(get("center", 0.5)) }
    static var width: CGFloat { CGFloat(get("width", 704)) }
    static var theme: Int { Self.get("theme", 0) }
    static var autosave: Bool { Self.get("autosave", true) }
    static var resume: Bool { Self.get("resume", true) }
    static var vault: URL {
        #if SELFTEST
            return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("ScratchVault")
        #else
            return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("local.chale.Zheye", isDirectory: true)
        #endif
    }
    static func write(_ data: Data, to file: URL) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    static func applyAppearance() {
        NSApp.appearance = theme == 0 ? nil : NSAppearance(named: theme == 3 ? .darkAqua : .aqua)
    }
}

final class SideHandle: NSView {
    var onWidth: (CGFloat) -> Void = { _ in }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onWidth(0) }
    }
    override func mouseDragged(with event: NSEvent) {
        if let view = superview { onWidth(view.convert(event.locationInWindow, from: nil).x) }
    }
}
