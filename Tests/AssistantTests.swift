import AppKit

// A child executable exercises the actual process / pipe boundary, including an
// installation path with whitespace. All selections here are synthetic fixtures.
enum AssistantTests {
    static let check = SelfTests.check
    static let script = #"""
        #!/bin/sh
        set -eu
        root="$(dirname "$0")"
        action="$(cat "$root/mode")"
        case "$1" in
            login)
                test "$2" = status
                if test "$action" = signedOut; then
                    echo "Not logged in" >&2
                    exit 1
                fi
                echo "Logged in using ChatGPT" >&2
                exit 0 ;;
            --version) echo 'codex-cli 0.157.0'; exit 0 ;;
            exec) ;;
            *) exit 17 ;;
        esac
        printf '%s\n' "$@" > "$root/flags"
        pwd > "$root/cwd"
        if test "$action" = early; then echo 'unexpected argument' >&2; exit 2; fi
        if test "$action" = verbose; then dd if=/dev/zero bs=4096 count=40 1>&2 2>/dev/null; fi
        cat > "$root/prompt"
        case "$action" in
            slow) echo $$ > "$root/started"; exec /bin/sleep 12 ;;
            quota) echo '{"type":"turn.failed","error":{"message":"usage limit reached, raw-data-should-never-show"}}'; exit 1 ;;
        esac
        echo '{"type":"thread.started","thread_id":"example"}'
        echo '{"type":"turn.started"}'
        echo '{"type":"item.completed","item":{"type":"reasoning","text":"不可见信息"}}'
        echo '{"type":"item.completed","item":{"type":"agent_message","text":"草稿","phase":"commentary"}}'
        echo '{"type":"item.completed","item":{"type":"agent_message","text":"明天同步进展。"}}'
        if test "$action" != cut; then echo '{"type":"turn.completed"}'; fi
        """#

    static func run() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("折页 测试 " + UUID().uuidString)
        let cli = root.appendingPathComponent(".local/bin/codex")
        let dir = cli.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func setMode(_ name: String) throws {
            try name.write(to: dir.appendingPathComponent("mode"), atomically: true, encoding: .utf8)
        }
        func content(_ name: String) -> String {
            (try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)) ?? ""
        }
        func lastInput() -> [String: String] {
            (try? JSONSerialization.jsonObject(with: Data(content("prompt").utf8)) as? [String: String]) ?? [:]
        }
        try script.write(to: cli, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        try setMode("normal")
        check(CodexCLI.locate(path: "", home: root)?.path == cli.path, "Finder launch finds a standalone CLI")
        check(
            CodexCLI.locate(path: root.appendingPathComponent("missing").path, home: root) == nil,
            "missing custom program does not silently change executable")
        let env = CodexProcess.environment(
            for: cli,
            from: [
                "OPENAI_BASE_URL": "other", "OPENAI_API_KEY": "secret",
                "NODE_OPTIONS": "other", "CODEX_API_KEY": "other", "PATH": ".:/tmp",
            ])
        check(
            env["OPENAI_BASE_URL"] == nil && env["OPENAI_API_KEY"] == nil && env["NODE_OPTIONS"] == nil
                && env["CODEX_API_KEY"] == nil && env["PATH"]?.hasPrefix(dir.path + ":") == true,
            "CLI environment excludes endpoint and key overrides")
        check(WritingJob.allCases.count == 7, "all writing actions registered")
        let opts = Preferences(frame: NSRect(x: 0, y: 0, width: 530, height: 434))
        Prefs.set("codexPath", cli.path)
        opts.tabs.selectedSegment = 3
        opts.loadPage()
        let actions = opts.area.subviews.compactMap { $0 as? Action }
        let fields = opts.area.subviews.compactMap { $0 as? NSTextField }
        let button = actions.first { $0.title == "检查登录" }
        let tryIt = actions.first { $0.title == "试写一句" }
        check(
            button?.isEnabled == true && tryIt?.isEnabled == true && content("flags").isEmpty,
            "settings locate custom CLI without a generation request")
        button?.run()
        RoadTests.wait { button?.isEnabled == true }
        check(
            fields.contains { $0.stringValue.contains("已通过 ChatGPT 登录") } && content("flags").isEmpty,
            "preferences login button reports CLI authentication locally")
        Prefs.set("codexPath", "")
        let engine = CodexAssistant()
        engine.locate = { cli }
        func request(_ job: CodexAssistant.Request) -> (Bool, String) {
            var value: (Bool, String)?
            engine.submit(job) { result in
                switch result {
                case .success(let s): value = (true, s)
                case .failure(let error): value = (false, error.localizedDescription)
                }
            }
            RoadTests.wait { value != nil }
            return value ?? (false, "test timeout")
        }
        let login = request(.checkLogin)
        if !login.0 { print("check login", login.1) }
        check(
            login.0 && login.1.contains("ChatGPT") && login.1.contains("0.157.0") && content("flags").isEmpty,
            "login status does not send a prompt")
        try setMode("signedOut")
        let unsigned = request(.write("测试", .shorter))
        check(
            !unsigned.0 && unsigned.1.contains("codex login") && content("flags").isEmpty,
            "signed-out CLI receives no selection")
        try setMode("normal")
        engine.locate = { nil }
        let missing = request(.write("测试", .summary))
        check(
            !missing.0 && missing.1.contains("没有找到") && content("flags").isEmpty,
            "missing CLI reported without fallback")
        engine.locate = { cli }
        let note = try NSDocumentController.shared.openUntitledDocumentAndDisplay(false) as! Note
        if note.windowControllers.isEmpty { note.makeWindowControllers() }
        let desk = note.desk!
        let c = desk.canvas
        let e = c.editor
        desk.window?.makeFirstResponder(e)
        let original = "前文不可外发。明天汇报。后文不可外发。"
        let selection = (original as NSString).range(of: "明天汇报。")
        c.load(original, url: nil)
        e.setSelectedRange(selection)
        let sheet = AssistantSheet(e, job: .report)
        sheet.engine.locate = { cli }
        check(
            content("flags").isEmpty && sheet.status.stringValue.contains("OpenAI") && !sheet.apply.isEnabled,
            "opening the sheet previews the selection without sending it")
        try snapshot(sheet, "assistant-start")
        sheet.run()
        RoadTests.wait { !sheet.busy }
        let flags = content("flags")
        let prompt = lastInput()
        check(
            prompt["待编辑原文"] == "明天汇报。" && prompt["任务"] == WritingJob.report.instruction && prompt.count == 2
                && !content("prompt").contains("外发") && !flags.contains("明天汇报"), "only selection and operation on stdin"
        )
        check(
            [
                "--ephemeral", "--sandbox\nread-only", "--ignore-user-config", "model_provider=\"openai\"",
                "features.shell_tool=false", "features.apps=false", "features.plugins=false", "web_search=\"disabled\"",
                "approval_policy=\"never\"",
            ].allSatisfy { flags.contains($0) } && !flags.contains("--oss") && flags.hasSuffix("\n-\n"),
            "ephemeral, read-only cloud command with tools restricted")
        check(
            content("cwd").contains("Zheye-") && !fm.fileExists(atPath: content("cwd").trimmed),
            "private working directory removed after exit")
        check(
            sheet.valid && sheet.after.isEditable && sheet.after.string == "明天同步进展。" && e.string == original,
            "show only the final answer, leaving source untouched")
        try snapshot(sheet, "assistant")
        try setMode("quota")
        sheet.run()
        RoadTests.wait { !sheet.busy }
        check(
            sheet.valid && sheet.apply.isEnabled && sheet.status.stringValue.contains("上次建议")
                && sheet.after.string == "明天同步进展。" && e.string == original,
            "failed regeneration preserves the previous preview")
        try setMode("normal")
        e.setSelectedRange(NSRange(location: 0, length: 0))
        sheet.accept()
        check(e.string == original, "stale suggestion cannot overwrite a different selection")
        sheet.run()
        check(!sheet.busy && sheet.status.stringValue.contains("重新选择"), "stale selection is not submitted")
        e.setSelectedRange(selection)
        sheet.after.string = "明天同步进展和计划。"
        sheet.accept()
        check(e.string == "前文不可外发。明天同步进展和计划。后文不可外发。", "confirmation changes only selection, using edited suggestion")
        RoadTests.wait { note.isDocumentEdited }
        note.undoManager?.undo()
        check(e.string == original, "AI change undoes in one operation")
        try setMode("cut")
        let cut = request(.write("测试", .summary))
        check(!cut.0 && cut.1.contains("完整"), "reject incomplete results even with successful exit")
        try setMode("quota")
        let quota = request(.write("测试", .tasks))
        check(
            !quota.0 && quota.1.contains("用量") && !quota.1.contains("raw-data"),
            "friendly usage error hides diagnostics")
        try setMode("verbose")
        let many = String(repeating: "## 原文 😄 \n\"' $(echo 1) *中文* \n", count: 6000)
        let big = request(.write(many, .translate))
        check(big.0 && lastInput()["待编辑原文"] == many, "large input with shell syntax survives a full stderr pipe")
        try setMode("early")
        let early = request(.write(many, .polish))
        check(!early.0 && early.1.contains("更新"), "early CLI exit does not deliver SIGPIPE to editor")
        try setMode("slow")
        e.setSelectedRange(selection)
        let slow = AssistantSheet(e, job: .summary)
        slow.engine.locate = { cli }
        slow.run()
        RoadTests.wait { !content("started").isEmpty }
        let pid = Int32(content("started").trimmed) ?? 0
        let runningDir = content("cwd").trimmed
        slow.run()
        RoadTests.wait { !fm.fileExists(atPath: runningDir) }
        check(
            pid > 1 && kill(pid, 0) == -1 && errno == ESRCH && !fm.fileExists(atPath: runningDir),
            "stop terminates the child and removes the scratch folder")
        check(
            !slow.busy && !slow.valid && !slow.apply.isEnabled && e.string == original, "cancelling keeps text intact")
        engine.timeout = 0.15
        let expired = request(.write("测试", .polish))
        check(
            !expired.0 && expired.1.contains("超时") && !fm.fileExists(atPath: content("cwd").trimmed),
            "deadline restores control and cleans up")
        try setMode("normal")
        engine.timeout = 8
        var stale = false
        engine.submit(.write("不应使用", .shorter)) { _ in stale = true }
        let next = request(.write(CodexCLI.example, .shorter))
        check(next.0 && !stale && lastInput()["待编辑原文"] == CodexCLI.example, "only newest request can update preview")
        Prefs.set("codexPath", cli.path)
        tryIt?.run()
        RoadTests.wait { fields.contains { $0.stringValue.hasPrefix("连接成功") } }
        check(
            fields.contains { $0.stringValue.hasPrefix("连接成功") }
                && lastInput()["待编辑原文"] == CodexCLI.example && !content("prompt").contains("不可外发"),
            "preferences connectivity test uses only its displayed sample")
        actions.first { $0.title == "自动查找" }?.run()
        check(Prefs.get("codexPath", "unset") == "", "automatic discovery clears the custom executable")
        let sample = "中文\n**保留链接** [测试](https://example.com)"
        let all = try WritingJob.allCases.map { job in
            let bytes = try CodexCLI.prompt(sample, job: job)
            return try JSONSerialization.jsonObject(with: bytes) as? [String: String]
        }
        check(
            Set(all.compactMap { $0?["任务"] }).count == 7 && all.allSatisfy { $0?["待编辑原文"] == sample },
            "all seven editing tasks keep source separate from instructions")
        check(
            CodexCLI.failure("failed to lookup address").localizedDescription.contains("网络")
                && CodexCLI.failure("operation not permitted").localizedDescription.contains("权限"),
            "distinguish network and CLI permission errors")
    }
}
