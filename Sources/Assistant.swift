import AppKit

enum WritingJob: Int, CaseIterable {
    case polish, shorter, longer, summary, translate, tasks, report
    var name: String { ["润色", "精简", "扩写", "总结", "中英互译", "提取待办", "改成汇报口吻"][rawValue] }
    var instruction: String {
        [
            "润色，使表达自然准确，不改变事实、语气与层级。",
            "删除重复和套话，保留关键事实、数字和结论。",
            "适当展开已有逻辑，不得新增人物、数据、承诺或未经提供的事实。",
            "用简洁中文总结要点，先写结论，必要时分条。",
            "把中文翻译为自然英文，英文翻译为简体中文。保留专有名词和 Markdown 结构。",
            "列出原文明确的待办，格式为 Markdown 的 - [ ] 。仅在原文明确时写负责人和截止时间。",
            "按结论、依据、下一步组织为简短中文工作汇报。缺失的信息不要补写。",
        ][rawValue]
    }
}

final class AssistantSheet: Sheet {
    let engine = CodexAssistant()
    let selection: NSRange
    let source: String
    weak var editor: Writer?
    var before: NSTextView!, after: NSTextView!, mode: Choices!, status: NSTextField!, generate: Action!,
        apply: Action!, duplicate: Action!
    var busy = false
    var valid = false
    init(_ e: Writer, job: WritingJob, width: CGFloat = 760, height: CGFloat = 470) {
        editor = e
        selection = e.selectedRange()
        source = (e.string as NSString).substring(with: selection)
        super.init("写作助手", width, height)
        mode = put(Choices(WritingJob.allCases.map(\.name), job.rawValue), 19, 50, 174)
        let label = caption("Codex CLI  ·  OpenAI 云端", 212, 55, width - 236, 12, false, .secondaryLabelColor)
        label.alignment = .right
        (before, after) = comparison("原文 · \(source.count) 个字符", "建议稿 · 可编辑", 92, height - 209)
        before.string = source
        after.isEditable = false
        after.allowsUndo = true
        status = caption(
            "确认后将左侧选段发送至 OpenAI 云端，请先检查敏感信息。", 22, height - 81, width - 44, 12, false, .secondaryLabelColor)
        cancel("关闭")
        generate = button("发送并生成", width - 328, 102, key: "\r") { [weak self] in self?.run() }
        generate.keyEquivalentModifierMask = [.command]
        generate.toolTip = "将左侧选段和写作要求发给 Codex（⌘↩）"
        duplicate = button("复制建议", width - 224, 96) { [weak self] in
            guard let self = self, self.valid else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(self.after.string, forType: .string)
            self.status.stringValue = "已复制建议稿"
        }
        apply = button("替换选区", width - 126, 106) { [weak self] in self?.accept() }
        duplicate.isEnabled = false
        apply.isEnabled = false
        onClose = { [weak self] in self?.engine.cancel() }
    }
    required init?(coder: NSCoder) { fatalError() }
    private var isCurrent: Bool {
        guard let e = editor, !e.hasMarkedText(), e.selectedRange() == selection,
            selection.location != NSNotFound, selection.end <= e.string.utf16.count
        else { return false }
        return (e.string as NSString).substring(with: selection) == source
    }
    private func setBusy(_ flag: Bool) {
        busy = flag
        mode.isEnabled = !flag
        apply.isEnabled = valid && !flag
        duplicate.isEnabled = valid && !flag
        after.isEditable = valid && !flag
        generate.title = flag ? "停止" : (valid ? "重新生成" : "发送并生成")
        generate.toolTip = flag ? "停止等待，保留原文" : "将左侧选段和写作要求发给 Codex（⌘↩）"
    }
    func run() {
        if busy {
            engine.cancel()
            setBusy(false)
            status.stringValue = valid ? "已停止，仍显示上次的建议稿。" : "已停止，原文保持不变。"
            return
        }
        guard isCurrent, !source.trimmed.isEmpty else {
            status.stringValue = "原文或选区已变化，或只有空白。请重新选择文字。"
            return
        }
        setBusy(true)
        status.toolTip = nil
        status.stringValue = "正在请求 Codex，可以随时停止。"
        let job = WritingJob(rawValue: mode.indexOfSelectedItem) ?? .polish
        engine.submit(.write(source, job)) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let text):
                self.after.string = text
                Sheet.compare(self.before, self.after)
                self.valid = true
                self.status.stringValue = "可以编辑右侧建议稿。确认替换后，可用 ⌘Z 撤销。"
            case .failure(let error):
                let prefix = self.valid ? "仍显示上次建议。" : ""
                self.status.stringValue = prefix + error.localizedDescription
                self.status.toolTip = self.status.stringValue
            }
            self.setBusy(false)
        }
    }
    func accept() {
        guard !busy, valid, !after.string.trimmed.isEmpty, let e = editor, isCurrent
        else {
            status.stringValue = "原文、选区已变化或建议为空。未替换，可先复制建议。"
            return
        }
        let result = after.string
        close()
        e.window?.makeFirstResponder(e)
        e.breakUndoCoalescing()
        e.performEdit(Edit(selection, result))
        e.breakUndoCoalescing()
        e.undoManager?.setActionName("替换为建议稿")
    }
}
extension Desk {
    @objc func writingAssistant(_ sender: NSMenuItem?) {
        let e = canvas.editor
        guard canvas.mode != .read, let win = window, !e.hasMarkedText(), e.selectedRange().location != NSNotFound,
            e.selectedRange().length > 0
        else {
            Manuscript.info("请先在写作或源码模式中选中文字", "你可以先预览选段，再决定是否发送到 OpenAI 云端。")
            return
        }
        let sheet = AssistantSheet(
            e, job: WritingJob(rawValue: sender?.tag ?? 0) ?? .polish,
            width: min(820, max(474, win.frame.width - 30)), height: min(526, max(340, win.frame.height - 70)))
        sheet.show(win)
    }
}
