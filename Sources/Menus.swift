import AppKit

extension NSMenu {
    @discardableResult
    func add(
        _ name: String, _ sel: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = [.command],
        target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = addItem(withTitle: name, action: sel, keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
        item.target = target
        return item
    }
    func sep() { addItem(NSMenuItem.separator()) }
    func sub(_ label: String) -> NSMenu {
        let item = NSMenuItem()
        item.title = label
        addItem(item)
        let child = NSMenu(title: label)
        item.submenu = child
        return child
    }
}

enum Menus {
    static let shift: NSEvent.ModifierFlags = [.command, .shift]
    static let opt: NSEvent.ModifierFlags = [.command, .option]
    static func addFormat(to menu: NSMenu) {
        func add(_ name: String, _ id: String, _ key: String = "", _ mods: NSEvent.ModifierFlags = [.command]) {
            let item = menu.add(name, #selector(Desk.format(_:)), key, mods)
            item.representedObject = id
        }
        add("正文", "body", "0", opt)
        for (i, n) in ["一", "二", "三", "四", "五", "六"].enumerated() {
            add(n + "级标题", "h\(i+1)", "\(i+1)")
        }
        menu.sep()
        add("粗体", "bold", "b")
        add("斜体", "italic", "i")
        add("删除线", "strike", "x", shift)
        add("行内代码", "inline", "e")
        add("链接", "link", "k")
        menu.sep()
        add("无序列表", "ul", "u", shift)
        add("有序列表", "ol", "o", shift)
        add("任务列表", "task", "t", shift)
        add("引用", "quote", "q", opt)
        add("代码块", "code", "c", shift)
        codeOptions(menu)
        menu.add("插入图片…", #selector(Desk.choosePicture(_:)), "p", shift)
        menu.add("插入或编辑表格…", #selector(Desk.tableEditor(_:)), "t", opt)
        add("插入表格源码", "table")
        add("分隔线", "rule")
    }
    static func install(_ appDelegate: ApplicationDelegate) {
        let main = NSMenu()
        let app = main.sub(appTitle)
        app.add("关于折页", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.sep()
        app.add("设置…", #selector(ApplicationDelegate.settings(_:)), ",", target: appDelegate)
        app.sep()
        NSApp.servicesMenu = app.sub("服务")
        app.sep()
        app.add("隐藏折页", #selector(NSApplication.hide(_:)), "h")
        app.add("隐藏其他", #selector(NSApplication.hideOtherApplications(_:)), "h", opt)
        app.add("全部显示", #selector(NSApplication.unhideAllApplications(_:)))
        app.sep()
        app.add("退出折页", #selector(NSApplication.terminate(_:)), "q")
        let file = main.sub("文件")
        let dc = NSDocumentController.shared
        file.add("新建", #selector(NSDocumentController.newDocument(_:)), "n", target: dc)
        file.add("从模板新建…", #selector(ApplicationDelegate.fromTemplate(_:)), "n", shift, target: appDelegate)
        file.add("将当前文稿存为模板…", #selector(Desk.saveTemplate(_:)))
        file.add("打开…", #selector(NSDocumentController.openDocument(_:)), "o", target: dc)
        file.add("打开文件夹…", #selector(Desk.pickFolder(_:)), "o", opt)
        file.add("快速打开与全文搜索…", #selector(Desk.quickOpen(_:)), "j")
        file.add("收藏当前文稿", #selector(Desk.star(_:)), "d")
        let recent = file.sub("最近打开")
        recent.delegate = appDelegate
        file.sep()
        file.add("关闭", #selector(NSWindow.performClose(_:)), "w")
        file.add("保存", #selector(NSDocument.save(_:)), "s")
        file.add("另存为…", #selector(NSDocument.saveAs(_:)), "s", shift)
        file.add("恢复到上次保存", #selector(NSDocument.revertToSaved(_:)))
        file.add("查看历史版本…", #selector(Desk.versions(_:)))
        file.add("恢复本地草稿…", #selector(ApplicationDelegate.recover(_:)), target: appDelegate)
        file.sep()
        file.add("导入为 Markdown…", #selector(ApplicationDelegate.importFile(_:)), "i", opt, target: appDelegate)
        let export = NSMenuItem()
        export.title = "导出为"
        file.addItem(export)
        export.submenu = Exchange.menu()
        file.sep()
        file.add("打印…", #selector(NSDocument.printDocument(_:)), "p")
        let edit = main.sub("编辑")
        edit.add("撤销", NSSelectorFromString("undo:"), "z")
        edit.add("重做", NSSelectorFromString("redo:"), "z", shift)
        edit.sep()
        edit.add("剪切", #selector(NSText.cut(_:)), "x")
        edit.add("复制", #selector(NSText.copy(_:)), "c")
        let copy = NSMenuItem()
        copy.title = "复制为"
        edit.addItem(copy)
        copy.submenu = ClipForm.menu()
        edit.add("粘贴", #selector(NSText.paste(_:)), "v")
        edit.add("全选", #selector(NSText.selectAll(_:)), "a")
        edit.sep()
        func find(
            _ title: String, _ action: NSTextFinder.Action, _ key: String, _ mods: NSEvent.ModifierFlags = [.command]
        ) {
            edit.add(title, #selector(NSTextView.performTextFinderAction(_:)), key, mods).tag = action.rawValue
        }
        find("查找…", .showFindInterface, "f")
        find("查找并替换…", .showReplaceInterface, "f", opt)
        find("查找下一个", .nextMatch, "g")
        find("查找上一个", .previousMatch, "g", shift)
        edit.sep()
        for opt in [WritingOption.punctuation, .markdown] {
            edit.add(opt.title, #selector(Desk.toggleOption(_:))).representedObject = opt.rawValue
        }
        addFormat(to: main.sub("格式"))
        let assistant = main.sub("写作助手")
        for task in WritingJob.allCases {
            let item = assistant.add(
                task.name + "…", #selector(Desk.writingAssistant(_:)), task == .polish ? "a" : "", shift)
            item.tag = task.rawValue
        }
        assistant.sep()
        assistant.add("Codex CLI 设置…", #selector(ApplicationDelegate.modelOptions(_:)), target: appDelegate)
        let view = main.sub("显示")
        view.add("显示侧栏", #selector(Desk.outline(_:)), "s", [.control, .command])
        for kind in PanelTab.allCases {
            view.add(
                kind == .outline ? "文档大纲" : kind.name, #selector(Desk.panelChoice(_:)), String(kind.rawValue + 1), opt
            ).tag = kind.rawValue
        }
        view.sep()
        view.add("写作模式", #selector(Desk.writeMode(_:)))
        view.add("阅读模式", #selector(Desk.read(_:)), "r")
        view.add("源码模式", #selector(Desk.source(_:)), "/")
        view.sep()
        for (opt, k) in [(WritingOption.focus, "f"), (.typewriter, "y")] {
            view.add(opt.title, #selector(Desk.toggleOption(_:)), k, shift).representedObject = opt.rawValue
        }
        view.add("文档统计", #selector(Desk.showStats(_:)), "i", shift)
        view.sep()
        view.add("放大", #selector(Desk.zoomIn(_:)), "=")
        let plus = view.add("放大", #selector(Desk.zoomIn(_:)), "+")
        plus.isHidden = true
        plus.allowsKeyEquivalentWhenHidden = true
        view.add("缩小", #selector(Desk.zoomOut(_:)), "-")
        view.add("实际大小", #selector(Desk.zoomReset(_:)), "0")
        view.sep()
        view.add("沉浸模式", #selector(Desk.immerse(_:)), "d", shift)
        view.add("显示格式工具栏", #selector(Desk.toggleFormatBar(_:)), "b", opt)
        view.add("显示或隐藏窗口工具栏", #selector(Desk.toggleToolbar(_:)))
        view.add("自定义工具栏…", #selector(Desk.customize(_:)))
        view.add("进入全屏幕", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        let window = main.sub("窗口")
        window.add("最小化", #selector(NSWindow.performMiniaturize(_:)), "m")
        window.add("缩放", #selector(NSWindow.performZoom(_:)))
        window.sep()
        window.add("前置全部窗口", #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = window
        let help = main.sub("帮助")
        help.add("折页使用指南", #selector(ApplicationDelegate.guide(_:)), target: appDelegate)
        NSApp.helpMenu = help
        NSApp.mainMenu = main
    }
}

final class ApplicationDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.applyAppearance()
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [weak self] in self?.recover(nil) }
    }
    func applicationWillTerminate(_ notification: Notification) {
        Workspace.pending?.cancel()
        if !NSDocumentController.shared.documents.isEmpty { Workspace.capture() }
        Workspace.terminating = true
        Journal.queue.sync {}
    }
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        if NSDocumentController.shared.documents.isEmpty && Workspace.resume() { return false }
        if !UserDefaults.standard.bool(forKey: "HasSeenGuide") && NSDocumentController.shared.documents.isEmpty {
            guide(nil)
            return false
        }
        return true
    }
    @objc func guide(_ sender: Any?) {
        do {
            let dc = NSDocumentController.shared
            guard let doc = try dc.openUntitledDocumentAndDisplay(false) as? Note else { return }
            doc.useGuide()
            if doc.windowControllers.isEmpty { doc.makeWindowControllers() }
            doc.showWindows()
            UserDefaults.standard.set(true, forKey: "HasSeenGuide")
        } catch { NSApp.presentError(error) }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag && NSDocumentController.shared.documents.isEmpty {
            NSDocumentController.shared.newDocument(nil)
            return false
        }
        return true
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let dc = NSDocumentController.shared
        for url in dc.recentDocumentURLs.prefix(15) {
            let item = menu.add(url.lastPathComponent, #selector(openRecent(_:)), target: self)
            item.representedObject = url
            item.toolTip = url.path
        }
        if menu.items.isEmpty {
            menu.addItem(withTitle: "暂无最近文档", action: nil, keyEquivalent: "")
        } else {
            menu.sep()
            menu.add("清除菜单", #selector(NSDocumentController.clearRecentDocuments(_:)), target: dc)
        }
    }
    @objc private func openRecent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error = error { NSApp.presentError(error) }
        }
    }
}
