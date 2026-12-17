import AppKit

struct Blueprint {
    let name: String
    let text: String
    static let builtins = [
        Blueprint(name: "空白文档", text: ""),
        Blueprint(
            name: "工作周报",
            text:
                "# 工作周报 · {{本周一}} – {{本周日}}\n\n## 本周要点\n\n- {{光标}}\n\n## 关键事项\n\n| 事项 | 进展与结果 | 下一步 |\n| --- | --- | --- |\n|  |  |  |\n\n## 本周 Take Away\n\n\n\n## 下周安排\n\n- [ ] \n"
        ),
        Blueprint(
            name: "会议纪要",
            text:
                "# {{日期}} · 会议纪要\n\n参会人：\n\n## 重要结论\n\n- {{光标}}\n\n## 讨论记录\n\n\n\n## 后续行动\n\n| 行动 | 负责人 | 截止日期 |\n| --- | --- | --- |\n|  |  |  |\n"
        ),
        Blueprint(name: "每日笔记", text: "# {{日期}} · {{星期}}\n\n## 今天最重要的事\n\n- [ ] {{光标}}\n\n## 随手记\n\n\n\n## 今天学到的\n\n"),
        Blueprint(
            name: "项目复盘",
            text: "# 项目复盘 · {{日期}}\n\n## 目标与结果\n\n{{光标}}\n\n## 关键决策\n\n\n\n## 哪些做法值得保留\n\n\n\n## 下次会改变什么\n\n- [ ] \n"),
        Blueprint(name: "读书笔记", text: "# 《{{光标}}》\n\n作者：\n\n阅读日期：{{日期}}\n\n## 核心观点\n\n\n\n## 摘录\n\n> \n\n## 我的想法\n\n"),
        Blueprint(
            name: "OKR",
            text:
                "# OKR · {{日期}}\n\n## 目标一 · {{光标}}\n\n| 关键结果 | 基线 | 目标 | 进展 |\n| --- | --- | --- | --- |\n| KR1 |  |  |  |\n| KR2 |  |  |  |\n\n## 关键举措\n\n- [ ] \n\n## 依赖与风险\n\n"
        ),
    ]
    static var directory: URL { Prefs.vault.appendingPathComponent("Templates") }
    static func list() -> [Blueprint] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return builtins
            + files.filter { $0.pathExtension == "md" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap {
                guard let text = try? String(contentsOf: $0, encoding: .utf8) else { return nil }
                return Blueprint(name: $0.deletingPathExtension().lastPathComponent, text: text)
            }
    }
    static func store(_ name: String, _ text: String) throws {
        let name = name.trimmed
        guard !name.isEmpty && !name.contains("/") && !name.hasPrefix(".") && !name.contains(":") && name.count < 66
        else { throw ZYError("请使用 1–65 个字符的有效模板名称。") }
        guard !list().contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw ZYError("同名模板已存在。请换个名称。")
        }
        try Prefs.write(Data(text.utf8), to: directory.appendingPathComponent(name + ".md"))
    }
    func expand(_ date: Date = Date()) -> (String, Int) {
        let c = Calendar(identifier: .iso8601)
        let start = c.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        let formatter = DateFormatter()
        formatter.calendar = c
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd"
        let week = formatter.string(from: start)
        let end = formatter.string(from: c.date(byAdding: .day, value: 6, to: start) ?? date)
        let today = formatter.string(from: date)
        formatter.dateFormat = "EEEE"
        let out = text.replacingOccurrences(of: "{{日期}}", with: today)
            .replacingOccurrences(of: "{{星期}}", with: formatter.string(from: date))
            .replacingOccurrences(of: "{{本周一}}", with: week)
            .replacingOccurrences(of: "{{本周日}}", with: end)
        let range = (out as NSString).range(of: "{{光标}}")
        return (out.replacingOccurrences(of: "{{光标}}", with: ""), range.location == NSNotFound ? 0 : range.location)
    }
}
extension ApplicationDelegate {
    @objc func fromTemplate(_ sender: Any?) {
        guard let w = NSApp.mainWindow else {
            Manuscript.create("", title: "未命名")
            if NSApp.mainWindow != nil { fromTemplate(sender) }
            return
        }
        let all = Blueprint.list()
        let s = Sheet("从模板新建", min(592, max(469, w.frame.width - 30)), min(512, max(310, w.frame.height - 65)))
        let picker = s.put(Choices(all.map(\.name), 1), 20, 54, s.bounds.width - 40)
        let output = s.textBox("", 22, 96, s.bounds.width - 44, s.bounds.height - 159)
        picker.changed = { [weak output] i in
            output?.string = all[i].expand().0
            output?.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
        picker.changed(1)
        s.first = picker
        s.cancel()
        s.button("管理自定义模板", 108, 150) {
            do {
                try FileManager.default.createDirectory(at: Blueprint.directory, withIntermediateDirectories: true)
                NSWorkspace.shared.open(Blueprint.directory)
            } catch { NSApp.presentError(error) }
        }
        s.button("新建", s.bounds.width - 112, key: "\r") { [weak s] in
            let chosen = all[picker.indexOfSelectedItem]
            let (text, pos) = chosen.expand()
            s?.close()
            Manuscript.create(text, title: chosen.name, cursor: pos)
        }
        s.show(w)
    }
}
extension Desk {
    @objc func saveTemplate(_ sender: Any?) {
        guard let w = window, !canvas.editor.hasMarkedText() else { return }
        let s = Sheet("存为模板", 480, 217)
        let name = s.put(NSTextField(string: canvas.file?.deletingPathExtension().lastPathComponent ?? ""), 22, 57, 436)
        name.placeholderString = "模板名称"
        s.caption("支持 {{日期}}、{{星期}}、{{本周一}}、{{本周日}} 和 {{光标}}。", 23, 99, 436, 12, false, .secondaryLabelColor)
        let message = s.caption("文稿全文将保存在本机模板文件夹。", 23, 127, 436, 12, false, .secondaryLabelColor)
        s.first = name
        s.cancel()
        s.button("保存", 367, key: "\r") { [weak self, weak s] in
            guard let self = self else { return }
            do {
                try Blueprint.store(name.stringValue, self.canvas.editor.string)
                s?.close()
            } catch {
                message.stringValue = error.localizedDescription
                message.textColor = .systemRed
            }
        }
        s.show(w)
    }
}
