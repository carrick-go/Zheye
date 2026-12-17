import AppKit

enum FinderTests {
    static let check = SelfTests.check
    static func run(_ base: URL) throws {
        let dir = base.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("第一篇.md")
        let intro = String(repeating: "很多文字\n\n", count: 186)
        let body = intro + "## 搜索标题\n\n段落深处的关键词，下一句。"
        try Data(body.utf8).write(to: file)
        var index = FolderIndex()
        try index.load(dir, expanded: nil)
        let files = index.articles!
        let hits = FullIndex.shared.query("关键词", items: files)
        check(
            hits.count == 1 && hits.first?.line == 374 && hits.first?.excerpt.contains("段落深处") == true,
            "deep search locates Chinese body text well beyond previews")
        check(FullIndex.shared.query("搜索标题", items: files).first?.line == 372, "matches heading and line number")
        check(
            FullIndex.shared.query("未存草稿", items: files, drafts: [file.path: "未存草稿"]).count == 1,
            "in-memory text takes priority over disk")
        check(FullIndex.shared.query("关键词", items: files, stop: { true }).isEmpty, "superseded search cancels")
        let doc = try NSDocumentController.shared.openUntitledDocumentAndDisplay(false) as! Note
        if doc.windowControllers.isEmpty { doc.makeWindowControllers() }
        let desk = doc.desk!
        let c = desk.canvas
        desk.openEntry(file, hit: hits[0])
        RoadTests.wait { !desk.opening }
        check(
            c.editor.selectedRange().location == (body as NSString).range(of: "关键词").location,
            "opening search result lands at matched text")
        Favorites.toggle(file)
        check(Favorites.has(file), "favorite round trip")
        Favorites.toggle(file)
        let custom = "自定-" + UUID().uuidString
        try Blueprint.store(custom, "{{日期}} {{光标}}内容")
        let sample = Blueprint.list().first { $0.name == custom }!.expand()
        check(
            sample.1 == 11 && !sample.0.contains("{{") && sample.0.hasSuffix("内容"),
            "load user template with expanded date and caret")
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        let weekly = Blueprint.builtins[1].expand(fmt.date(from: "2026-12-17")!).0
        check(weekly.contains("2026-12-14") && weekly.contains("2026-12-20"), "weekly template uses Monday and Sunday")
        let sheet = SearchSheet(desk)
        sheet.input.stringValue = "关键词"
        sheet.search()
        RoadTests.wait { sheet.hits.first?.line == 374 }
        check(sheet.hits.first?.line == 374, "background results reach the quick open sheet")
        try snapshot(sheet, "lookup")
        try Data("全新内容".utf8).write(to: file, options: .atomic)
        var updated = FolderIndex()
        try updated.load(dir, expanded: nil)
        check(
            FullIndex.shared.query("关键词", items: updated.articles!).isEmpty, "modified file invalidates cached matches")
    }
}
