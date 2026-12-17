import Foundation

enum OfficeDoc {
    static let prolog = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
    static let w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    static let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    static let packageRel = "http://schemas.openxmlformats.org/package/2006/relationships"
    static func write(_ blocks: [Block], odt: Bool) throws -> Data {
        var body = ""
        var links = ""
        var tableNumber = 0
        var linkNumber = 0
        func format(_ run: Run, block: Block) -> String {
            let s = run.image == nil ? run.text : "〔图片 · \(run.text)〕"
            let parts = s.components(separatedBy: "\u{2028}").map(\.xml)
            let link = run.href.flatMap {
                ["https", "http", "mailto"].contains(URL(string: $0)?.scheme?.lowercased() ?? "") ? $0.xml : nil
            }
            if odt {
                var value = parts.joined(separator: "<text:line-break/>")
                for (yes, style) in [
                    (run.bold == true || block.header == true, "Bold"), (run.italic == true, "Italic"),
                    (run.strike == true, "Strike"), (run.code == true, "Code"),
                ] where yes {
                    value = "<text:span text:style-name=\"\(style)\">\(value)</text:span>"
                }
                if let link = link {
                    value = "<text:a xlink:type=\"simple\" xlink:href=\"\(link)\">\(value)</text:a>"
                }
                return value
            }
            var attrs = ""
            if run.code == true || block.type == "code" { attrs += "<w:rFonts w:ascii=\"Menlo\" w:hAnsi=\"Menlo\"/>" }
            if run.bold == true || block.header == true { attrs += "<w:b/>" }
            if run.italic == true { attrs += "<w:i/>" }
            if run.strike == true { attrs += "<w:strike/>" }
            if link != nil { attrs += "<w:color w:val=\"315FC7\"/><w:u w:val=\"single\"/>" }
            let content = parts.map { "<w:t xml:space=\"preserve\">\($0)</w:t>" }.joined(separator: "<w:br/>")
            let fragment = "<w:r><w:rPr>\(attrs)</w:rPr>\(content)</w:r>"
            if let link = link {
                linkNumber += 1
                links +=
                    "<Relationship Id=\"link\(linkNumber)\" Type=\"\(rel)/hyperlink\" Target=\"\(link)\" TargetMode=\"External\"/>"
                return "<w:hyperlink r:id=\"link\(linkNumber)\">\(fragment)</w:hyperlink>"
            }
            return fragment
        }
        for (i, b) in blocks.enumerated() {
            var value = b.runs.map { format($0, block: b) }.joined()
            var prefix = b.marker.isEmpty ? "" : b.marker + " "
            if b.quote > 0 { prefix = "▎ " + prefix }
            if b.type == "hr" { prefix = "────────────" }
            if !prefix.isEmpty {
                value = (odt ? prefix.xml : "<w:r><w:t xml:space=\"preserve\">\(prefix.xml)</w:t></w:r>") + value
            }
            var paragraph = ""
            if odt {
                paragraph =
                    b.heading > 0
                    ? "<text:h text:outline-level=\"\(b.heading)\" text:style-name=\"H\(b.heading)\">\(value)</text:h>"
                    : "<text:p>\(value)</text:p>"
            } else {
                let style = b.heading > 0 ? "<w:pStyle w:val=\"Heading\(b.heading)\"/>" : ""
                let indent = b.indent > 0 ? "<w:ind w:left=\"\(b.indent*285)\"/>" : ""
                paragraph = "<w:p><w:pPr>\(style)\(indent)</w:pPr>\(value)</w:p>"
            }
            if b.type != "cell" {
                body += paragraph
                continue
            }
            if b.row == 0 && b.col == 0 {
                tableNumber += 1
                if odt {
                    body +=
                        "<table:table table:name=\"表\(tableNumber)\"><table:table-column table:number-columns-repeated=\"\(b.cols ?? 1)\"/>"
                } else {
                    let borders = ["top", "left", "bottom", "right", "insideH", "insideV"].map {
                        "<w:\($0) w:val=\"single\" w:sz=\"5\" w:color=\"D9E0EB\"/>"
                    }.joined()
                    let colCount = max(1, b.cols ?? 1)
                    let grid = String(repeating: "<w:gridCol w:w=\"\(9000/colCount)\"/>", count: colCount)
                    body +=
                        "<w:tbl><w:tblPr><w:tblW w:w=\"5000\" w:type=\"pct\"/><w:tblBorders>\(borders)</w:tblBorders></w:tblPr><w:tblGrid>\(grid)</w:tblGrid>"
                }
            }
            if b.col == 0 { body += odt ? "<table:table-row>" : "<w:tr>" }
            let fill = b.header == true ? "<w:tcPr><w:shd w:fill=\"EDF1F7\"/></w:tcPr>" : ""
            body +=
                odt
                ? "<table:table-cell office:value-type=\"string\">\(paragraph)</table:table-cell>"
                : "<w:tc>\(fill)\(paragraph)</w:tc>"
            if b.col == (b.cols ?? 1) - 1 {
                body += odt ? "</table:table-row>" : "</w:tr>"
                if i + 1 == blocks.count || blocks[i + 1].type != "cell" || blocks[i + 1].row == 0 {
                    body += odt ? "</table:table>" : "</w:tbl>"
                }
            }
        }
        if odt { return try openDocument(body) }
        let types =
            prolog + """
                <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
                <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
                <Default Extension="xml" ContentType="application/xml"/>
                <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
                <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/></Types>
                """
        let root =
            prolog
            + "<Relationships xmlns=\"\(packageRel)\"><Relationship Id=\"main\" Type=\"\(rel)/officeDocument\" Target=\"word/document.xml\"/></Relationships>"
        let relationships =
            prolog
            + "<Relationships xmlns=\"\(packageRel)\"><Relationship Id=\"styles\" Type=\"\(rel)/styles\" Target=\"styles.xml\"/>\(links)</Relationships>"
        let main =
            prolog + """
                <w:document xmlns:w="\(w)" xmlns:r="\(rel)"><w:body>\(body)<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1320" w:right="1417" w:bottom="1320" w:left="1417" w:header="640" w:footer="640" w:gutter="0"/></w:sectPr></w:body></w:document>
                """
        var styles =
            prolog + """
                <w:styles xmlns:w="\(w)"><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:pPr><w:spacing w:after="140" w:line="340" w:lineRule="auto"/></w:pPr><w:rPr><w:rFonts w:ascii="Arial" w:eastAsia="PingFang SC" w:hAnsi="Arial"/><w:sz w:val="23"/></w:rPr></w:style>
                """
        for n in 1...6 {
            styles += """
                <w:style w:type="paragraph" w:styleId="Heading\(n)"><w:name w:val="heading \(n)"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:spacing w:before="270" w:after="165"/><w:outlineLvl w:val="\(n-1)"/></w:pPr><w:rPr><w:b/><w:sz w:val="\([42,34,29,26,24,23][n-1])"/></w:rPr></w:style>
                """
        }
        return try BookArchive.pack([
            ("[Content_Types].xml", types), ("_rels/.rels", root), ("word/_rels/document.xml.rels", relationships),
            ("word/document.xml", main), ("word/styles.xml", styles + "</w:styles>"),
        ])
    }
    private static func openDocument(_ body: String) throws -> Data {
        let type = "application/vnd.oasis.opendocument.text"
        let manifest =
            prolog + """
                <manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.2">
                <manifest:file-entry manifest:full-path="/" manifest:version="1.2" manifest:media-type="\(type)"/>
                <manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/></manifest:manifest>
                """
        var styles = ""
        for (style, attrs) in [
            ("Bold", "fo:font-weight=\"bold\""), ("Italic", "fo:font-style=\"italic\""),
            ("Strike", "style:text-line-through-style=\"solid\""), ("Code", "fo:font-family=\"Menlo\""),
        ] {
            styles +=
                "<style:style style:name=\"\(style)\" style:family=\"text\"><style:text-properties \(attrs)/></style:style>"
        }
        for n in 1...6 {
            styles +=
                "<style:style style:name=\"H\(n)\" style:family=\"paragraph\"><style:text-properties fo:font-weight=\"bold\" fo:font-size=\"\([22,18,15,14,13,12][n-1])pt\"/></style:style>"
        }
        let main =
            prolog + """
                <office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" xmlns:xlink="http://www.w3.org/1999/xlink" office:version="1.2">
                <office:automatic-styles>\(styles)</office:automatic-styles><office:body><office:text>\(body)</office:text></office:body></office:document-content>
                """
        return try BookArchive.pack([("mimetype", type), ("META-INF/manifest.xml", manifest), ("content.xml", main)])
    }
    static func read(_ data: Data, odt: Bool) throws -> String {
        let zip = try BookArchive(data)
        let root = try XMLElement.read(zip.get(odt ? "content.xml" : "word/document.xml"))
        guard let main = odt ? root.child("body")?.child("text") : root.child("body") else {
            throw ZYError("找不到文档正文。")
        }
        var links = [String: String]()
        if !odt, let rels = try? XMLElement.read(zip.get("word/_rels/document.xml.rels")) {
            for item in rels.elements {
                if let id = item.prop("id"), let href = item.prop("target") { links[id] = href }
            }
        }
        var levels = [String: Int]()
        if !odt, let styles = try? XMLElement.read(zip.get("word/styles.xml")) {
            for item in styles.elements {
                if let id = item.prop("styleid"), let attr = item.child("ppr")?.child("outlinelvl")?.prop("val"),
                    let level = Int(attr), (0..<6).contains(level)
                {
                    levels[id] = level + 1
                }
            }
        }
        func inline(_ n: XMLNode) -> String {
            if n.kind == .text { return odt ? (n.stringValue ?? "") : "" }
            guard let e = n as? XMLElement else { return "" }
            switch e.tag {
            case "t": return e.stringValue ?? ""
            case "rpr", "ppr", "tblpr", "del", "annotation", "instrtext": return ""
            case "tab": return "\t"
            case "s": return " "
            case "br", "cr", "line-break": return "  \n"
            default: break
            }
            var s = (e.children ?? []).map(inline).joined()
            if s.trimmed.isEmpty { return s }
            let props = e.child("rpr")
            let style = e.prop("style-name")
            func flag(_ key: String) -> Bool {
                guard let elem = props?.child(key) else { return false }
                return !["false", "0", "off"].contains(elem.prop("val") ?? "")
            }
            if style == "Code" { s = "`" + s + "`" }
            if flag("b") || style == "Bold" { s = "**" + s + "**" }
            if flag("i") || style == "Italic" { s = "*" + s + "*" }
            if flag("strike") || style == "Strike" { s = "~~" + s + "~~" }
            if let href = e.prop("href") ?? links[e.prop("id") ?? ""],
                ["http:", "https:", "mailto:"].contains(where: { href.hasPrefix($0) })
            {
                s = "[\(s)](\(href))"
            }
            return s
        }
        func convert(_ e: XMLElement) -> String {
            switch e.tag {
            case "p", "h":
                let content = inline(e).trimmed
                let p = e.child("ppr")
                let style = p?.child("pstyle")?.prop("val") ?? ""
                let suffix = style.lowercased().replacingRE(#"^(heading|标题)\s*"#, "")
                let lvl =
                    Int(e.prop("outline-level") ?? "") ?? levels[style]
                    ?? (Int(p?.child("outlinelvl")?.prop("val") ?? "").map { max(-1, min(5, $0)) + 1 })
                    ?? (Int(suffix) ?? 0)
                if (1...6).contains(lvl) { return String(repeating: "#", count: lvl) + " " + content }
                if p?.child("numpr") != nil { return "- " + content }
                for (orig, new) in [("• ", "- "), ("☐ ", "- [ ] "), ("☑ ", "- [x] "), ("▎ ", "> ")]
                where content.hasPrefix(orig) { return new + String(content.dropFirst(orig.count)) }
                return content
            case "tbl", "table":
                let rows = e.nested(odt ? "table-row" : "tr").map { row in
                    row.elements.filter { $0.tag == (odt ? "table-cell" : "tc") }.map { cell in
                        cell.nested("p").map(inline).joined(separator: " ")
                    }
                }
                return markdownTable(rows).trimmed
            case "list", "section", "sdt", "sdtcontent": return e.elements.map(convert).joined(separator: "\n")
            case "list-item": return "- " + e.elements.map(convert).joined(separator: " ")
            default: return ""
            }
        }
        return main.elements.map(convert).filter { !$0.isEmpty }.joined(separator: "\n\n") + "\n"
    }
}
