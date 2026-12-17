import AppKit
import PDFKit

enum Upgrades {
    static let check = SelfTests.check
    static func run(_ dir: URL, _ sample: String) throws {
        let body =
            "# 第一章\n\n## 先读这里\n\n" + (1...110).map { "段落\($0) 这是用于检验分页的文字。" }.joined(separator: "\n\n")
            + "\n\n## 后半段\n\n最后一段\n\n# 第二章\n\n完结"
        let blocks = Markdown.shared.parse(body)!
        let data = try BookPDF.render(blocks, title: "示例", file: nil)
        try data.write(to: dir.appendingPathComponent("book.pdf"))
        let doc = PDFDocument(data: data)!
        print(
            "PDF", doc.pageCount, doc.outlineRoot?.numberOfChildren as Any, (doc.string ?? "").prefix(95),
            (doc.string ?? "").suffix(95))
        check(
            doc.pageCount >= 3 && doc.string?.precomposedStringWithCompatibilityMapping.contains("第一章") == true
                && doc.string?.contains("完结") == true, "paginated selectable PDF")
        let node = doc.outlineRoot?.child(at: 0)
        check(
            doc.outlineRoot?.numberOfChildren == 2 && node?.numberOfChildren == 2
                && node?.child(at: 1)?.label == "后半段", "PDF bookmark hierarchy")
        check(
            node?.child(at: 1)?.destination?.page === doc.page(at: doc.pageCount - 1),
            "bookmark targets the correct page")
        let guide = try BookPDF.render(Markdown.shared.parse(sample)!, title: "使用指南", file: nil)
        try guide.write(to: dir.appendingPathComponent("guide.pdf"))
        let view = PDFDocument(data: guide)!
        print("Guide", view.pageCount)
        let image = view.page(at: 0)!.thumbnail(of: NSSize(width: 650, height: 900), for: .mediaBox)
        try NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(
            to: dir.appendingPathComponent("sheet.png"))
        let docText = """
            # 海边笔记

            第一站 **深圳** 和 *香港*。[详情](https://example.com/notes?title=a&version=2)

            ## 出发计划

            - [ ] 整理背包
            - 地图

            | 地点 | 时间 |
            | --- | --- |
            | 西湾 | 早上 |

            > 海岸线 & 蓝天

            最后一段正文。
            """
        let native = NSAttributedString(string: "独立文档\n来自其他应用的文字。")
        for (type, format) in [(NSAttributedString.DocumentType.officeOpenXML, Exchange.docx), (.openDocument, .odt)]
        {
            let data = try native.data(
                from: NSRange(location: 0, length: native.length), documentAttributes: [.documentType: type])
            try data.write(to: dir.appendingPathComponent("native." + format.rawValue))
            let other = try format.read(data)
            check(other.contains("独立文档") && other.contains("来自其他应用的文字。"), "read native " + format.rawValue)
        }
        var errors = 0
        for f in Exchange.allCases {
            do {
                let data = try f.export(docText, title: "测试 & 散步", file: nil)
                try data.write(to: dir.appendingPathComponent("note." + f.rawValue))
                let text = try f.read(data)
                try Data(text.utf8).write(to: dir.appendingPathComponent("from-" + f.rawValue + ".md"))
                let common =
                    text.contains("海边笔记") && text.contains("深圳") && text.contains("西湾") && text.contains("最后一段正文")
                print("ROUNDTRIP", f.rawValue, data.count, text.count, common)
                if !common {
                    print(text.prefix(400))
                    errors += 1
                } else {
                    check(true, "export and reimport " + f.rawValue)
                }
            } catch {
                print("ISSUE", f.rawValue, error)
                errors += 1
            }
        }
        check(errors == 0, "all formats readable")
    }
}
