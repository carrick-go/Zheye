import AppKit

final class Preferences: Pane, NSWindowDelegate {
    static var host: NSWindow?
    static func show() {
        if let w = host {
            w.makeKeyAndOrderFront(nil)
            return
        }
        let page = Preferences(frame: NSRect(x: 0, y: 0, width: 530, height: 434))
        let w = NSWindow(
            contentRect: page.bounds, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false
        )
        w.isReleasedWhenClosed = false
        w.title = "折页设置"
        w.contentView = page
        w.delegate = page
        w.center()
        w.makeKeyAndOrderFront(nil)
        host = w
    }
    let tabs = NSSegmentedControl(
        labels: ["外观与排版", "写作", "文件", "写作助手"], trackingMode: .selectOne, target: nil, action: nil)
    let area = Pane()
    let codex = CodexAssistant()
    let fonts = ["系统默认"] + NSFontManager.shared.availableFontFamilies.sorted()
    override init(frame: NSRect) {
        super.init(frame: frame)
        tabs.selectedSegment = 0
        tabs.target = self
        tabs.action = #selector(loadPage)
        tabs.segmentStyle = .rounded
        for i in 0..<4 { tabs.setWidth(105, forSegment: i) }
        put(tabs, 50, 20, 430, 30)
        put(area, 0, 62, 530, 372)
        loadPage()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc func loadPage() {
        codex.cancel()
        area.subviews.forEach { $0.removeFromSuperview() }
        var top: CGFloat = 9
        func update(_ key: String, _ value: Any) {
            Prefs.set(key, value)
            if key == "theme" { Prefs.applyAppearance() }
            NotificationCenter.default.post(name: Prefs.changes, object: key)
        }
        func row(_ name: String, _ choices: [String], _ chosen: Int, _ change: @escaping (Int) -> Void) {
            let label = area.caption(name, 28, top + 4, 168)
            label.alignment = .right
            let control = area.put(Choices(choices, chosen, change), 211, top, 267)
            control.setAccessibilityLabel(name)
            top += 41
        }
        func toggle(_ label: String, _ key: String, _ def: Bool) {
            row(label, ["关闭", "开启"], Prefs.get(key, def) ? 1 : 0) { update(key, $0 == 1) }
        }
        func note(_ text: String) {
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = Ink.font(12)
            label.textColor = .secondaryLabelColor
            area.put(label, 48, top + 7, 440, 67)
        }
        switch tabs.selectedSegment {
        case 0:
            row("外观", ["跟随系统", "纯白", "暖白", "深色"], Prefs.theme) { update("theme", $0) }
            let list = fonts
            row("正文字体", list, list.firstIndex(of: Prefs.get("font", "")) ?? 0) {
                update("font", $0 == 0 ? "" : list[$0])
            }
            let pt = max(12, min(28, UserDefaults.standard.integer(forKey: "FontSize")))
            row(
                "字号", (12...28).map { "\($0) 磅" }, UserDefaults.standard.object(forKey: "FontSize") == nil ? 5 : pt - 12
            ) {
                UserDefaults.standard.set(Double($0 + 12), forKey: "FontSize")
                update("size", $0 + 12)
            }
            row(
                "正文宽度", ["紧凑 · 580", "标准 · 704", "宽松 · 864", "跟随窗口"],
                [580, 704, 864, 10000].firstIndex(of: Int(Prefs.width)) ?? 1
            ) {
                update("width", [580, 704, 864, 10000][$0])
            }
            row("行距", ["紧凑", "标准", "舒展"], Prefs.get("lines", 1)) { update("lines", $0) }
            row("段落间距", ["紧凑", "标准", "宽松"], Prefs.get("spacing", 1)) { update("spacing", $0) }
            toggle("隐藏底部状态栏", "hideBar", false)
            note("修改会立即生效。侧栏边缘可拖动，双击可恢复默认宽度。")
        case 1:
            row("专注范围", ["当前行", "当前段落"], Prefs.get("paragraph", false) ? 1 : 0) { update("paragraph", $0 == 1) }
            row("周围文字淡化", ["轻微 · 40%", "适中 · 60%", "明显 · 74%", "强烈 · 86%"], Prefs.get("dim", 2)) { update("dim", $0) }
            row(
                "打字机光标高度", ["偏上 · 40%", "居中 · 50%", "偏下 · 60%"], Prefs.centers.firstIndex(of: Double(Prefs.center)) ?? 1
            ) { update("center", Prefs.centers[$0]) }
            toggle("显示格式工具栏", "formatBar", true)
            toggle("选中文字时显示浮动条", "floating", true)
            toggle("闲置时淡出控件", "fade", false)
            toggle("全屏时隐藏窗口工具栏", "fullscreen", true)
            note("⇧⌘F 切换专注，⇧⌘Y 切换打字机。用 ⇧⌘D 进入沉浸模式，按 Esc 返回。")
        case 2:
            toggle("停笔 3 秒自动保存", "autosave", true)
            toggle("下次继续上次的工作", "resume", true)
            row("图片保存位置", ["文稿旁的同名图片文件夹", "文稿旁的 assets 文件夹"], Prefs.get("assets", 0)) { update("assets", $0) }
            row("默认保存位置", ["跟随系统", "指定文件夹"], Prefs.get("saveDir", "").isEmpty ? 0 : 1) { [weak self] index in
                if index == 0 {
                    update("saveDir", "")
                } else {
                    let picker = NSOpenPanel()
                    picker.canChooseFiles = false
                    picker.canChooseDirectories = true
                    if picker.runModal() == .OK, let url = picker.url { update("saveDir", url.path) }
                }
                self?.loadPage()
            }
            let path = Prefs.get("saveDir", "")
            if !path.isEmpty {
                let v = area.caption(path, 48, top, 435, 12, false, .secondaryLabelColor)
                v.lineBreakMode = .byTruncatingMiddle
                top += 27
            }
            area.line(top + 5)
            top += 22
            note("未命名文稿保留本地草稿。历史版本最多保留 30 份，在「文件」菜单中查看。关闭自动保存仍会保留恢复草稿。")
            area.put(
                Action("在访达中显示本地数据") {
                    try? FileManager.default.createDirectory(at: Prefs.vault, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(Prefs.vault)
                }, 45, top + 69, 210, 32)
        default:
            showCodexOptions()
        }
    }
}

extension Preferences {
    func windowWillClose(_ notification: Notification) {
        if tabs.selectedSegment == 3 { loadPage() }
    }

    func showCodexOptions() {
        let chosen = Prefs.get("codexPath", "")
        let executable = CodexCLI.installed()
        area.caption("Codex CLI", 44, 10, 200, 16, true)
        let cloud = area.caption("OpenAI 云端 · 默认模型", 254, 14, 230, 12, false, .secondaryLabelColor)
        cloud.alignment = .right
        let path = area.caption(
            executable?.path ?? (chosen.isEmpty ? "未找到可用的 codex 程序" : chosen),
            44, 42, 440, 12, false, .secondaryLabelColor)
        path.lineBreakMode = .byTruncatingMiddle
        path.toolTip = path.stringValue
        let check = area.put(Action("检查登录") {}, 38, 69, 108, 32)
        let choose = area.put(
            Action("选择程序…") { [weak self] in
                let picker = NSOpenPanel()
                picker.title = "选择可信的 Codex CLI 可执行文件"
                picker.prompt = "选择程序"
                picker.showsHiddenFiles = true
                picker.canChooseDirectories = false
                picker.allowsMultipleSelection = false
                picker.directoryURL = executable?.deletingLastPathComponent()
                guard picker.runModal() == .OK, let url = picker.url else { return }
                guard
                    ["codex", "codex.js"].contains(url.lastPathComponent) || url.lastPathComponent.hasPrefix("codex-"),
                    CodexCLI.locate(path: url.path) != nil
                else {
                    Manuscript.info("请选择可执行的 codex 文件", "请在可信的 Codex CLI 安装目录中选择 codex 文件。")
                    return
                }
                Prefs.set("codexPath", url.path)
                self?.loadPage()
            }, 270, 69, 116, 32)
        let reset = area.put(
            Action("自动查找") { [weak self] in
                Prefs.set("codexPath", "")
                self?.loadPage()
            }, 384, 69, 106, 32)
        let hint = area.caption(
            executable == nil ? "安装 Codex CLI 后，在终端运行 codex login。" : "使用 Codex CLI 登录，无需在折页中填写密钥。", 44, 111, 440, 12)
        area.line(145)
        area.caption("连接测试", 44, 162, 300, 14, true)
        let sample = area.put(Action("试写一句") {}, 380, 155, 110, 32)
        area.caption("仅发送固定例句「\(CodexCLI.example)」", 44, 195, 445, 12, false, .secondaryLabelColor)
        let result = area.put(NSTextField(wrappingLabelWithString: "点击「试写一句」可测试云端改写，不会读取当前文稿。"), 44, 222, 440, 46)
        result.font = Ink.font(12)
        area.line(274)
        let info = NSTextField(
            wrappingLabelWithString: "写作时按 ⇧⌘A 预览选段。「发送并生成」会把选段和写作要求交给 OpenAI 云端，使用 Codex 额度。请先确认内容可外发。离线时仍可正常编辑。")
        info.font = Ink.font(12)
        info.textColor = .secondaryLabelColor
        area.put(info, 44, 292, 440, 70)
        func enable(_ state: Bool) {
            choose.isEnabled = state
            reset.isEnabled = state && !chosen.isEmpty
        }
        enable(true)
        check.isEnabled = executable != nil
        sample.isEnabled = executable != nil
        check.run = { [weak self, weak check, weak sample] in
            enable(false)
            check?.isEnabled = false
            sample?.isEnabled = false
            hint.stringValue = "正在检查本机的登录状态…"
            self?.codex.submit(.checkLogin) { reply in
                enable(true)
                check?.isEnabled = true
                sample?.isEnabled = true
                switch reply {
                case .success(let text): hint.stringValue = text
                case .failure(let error): hint.stringValue = error.localizedDescription
                }
                hint.toolTip = hint.stringValue
            }
        }
        var testing = false
        sample.run = { [weak self, weak check, weak sample] in
            if testing {
                self?.codex.cancel()
                testing = false
                enable(true)
                check?.isEnabled = true
                sample?.title = "试写一句"
                result.stringValue = "已停止测试。"
                return
            }
            testing = true
            enable(false)
            check?.isEnabled = false
            sample?.title = "停止测试"
            result.stringValue = "正在请求 Codex 精简例句…"
            self?.codex.submit(.write(CodexCLI.example, .shorter)) { reply in
                testing = false
                enable(true)
                check?.isEnabled = true
                sample?.title = "试写一句"
                switch reply {
                case .success(let text): result.stringValue = "连接成功 · \(text)"
                case .failure(let error): result.stringValue = error.localizedDescription
                }
                result.toolTip = result.stringValue
            }
        }
    }
}

extension Canvas {
    @objc func appearanceChanged(_ note: Notification) {
        let key = note.object as? String ?? ""
        if key == "formatBar" {
            formatBarPreferenceChanged()
            return
        }
        if key == "autosave", let owner = window?.windowController?.document as? Note {
            if Prefs.autosave && owner.isDocumentEdited { owner.scheduleAuto() } else { owner.saving.timer?.cancel() }
        }
        if key == "size" { setSize(CGFloat(Prefs.get("size", 17))) }
        if ["font", "theme", "lines", "spacing", "width", "assets"].contains(key) {
            resetDesign()
        }
        if key == "theme" {
            side.fill = Ink.panel
            side.needsDisplay = true
            needsDisplay = true
        }
        if key == "fade" { revealControls() }
        needsLayout = true
        layoutSubtreeIfNeeded()
        requestCenter()
        editor.needsDisplay = true
    }
    func revealControls() {
        fadeToken?.cancel()
        let controls: [NSView] = [counter, position, zoom, typeButton, focusButton, saveMessage]
        controls.forEach { $0.alphaValue = 1 }
        guard Prefs.get("fade", false) else { return }
        let token = DispatchWorkItem { [weak self] in
            guard let self = self, let window = self.window,
                self.convert(window.mouseLocationOutsideOfEventStream, from: nil).y < self.bounds.height - 42
            else { return }
            NSAnimationContext.runAnimationGroup { a in
                a.duration = 0.25
                [self.counter, self.position, self.zoom, self.typeButton, self.focusButton].forEach {
                    ($0 as NSView).animator().alphaValue = 0.17
                }
            }
        }
        fadeToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: token)
    }
}

extension Desk {
    @objc func immerse(_ sender: Any?) {
        if !canvas.zen { toolbarWasVisible = window?.toolbar?.isVisible ?? true }
        canvas.zen.toggle()
        window?.toolbar?.isVisible = !canvas.zen && toolbarWasVisible
        canvas.layoutSubtreeIfNeeded()
        window?.makeFirstResponder(canvas.mode == .read ? canvas.reader : canvas.editor)
    }
    @objc func toggleToolbar(_ sender: Any?) { window?.toggleToolbarShown(sender) }
    @objc func customize(_ sender: Any?) { window?.runToolbarCustomizationPalette(sender) }
}
extension ApplicationDelegate {
    @objc func settings(_ sender: Any?) { Preferences.show() }
    @objc func modelOptions(_ sender: Any?) {
        Preferences.show()
        if let page = Preferences.host?.contentView as? Preferences {
            page.tabs.selectedSegment = 3
            page.loadPage()
        }
    }
}
