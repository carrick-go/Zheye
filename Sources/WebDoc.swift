import AppKit

struct WebDoc {
    static let style = """
        body{font:17px/1.85 -apple-system,BlinkMacSystemFont,"PingFang SC","Microsoft YaHei",sans-serif;max-width:43em;padding:2em 6%;margin:auto;color:#262933;background:#fff;overflow-wrap:anywhere}
        h1,h2,h3,h4,h5,h6{line-height:1.36;margin:1.4em 0 .6em;break-after:avoid}h1{font-size:1.94em}h2{font-size:1.48em}a{color:#315fc7}
        blockquote{margin:1.3em 0;padding:0 1em;border-left:3px solid #98b4eb;color:#646b77}
        pre,code,th{background:#f4f5f8}pre,code{font:90%/1.6 ui-monospace,Menlo,monospace}pre{white-space:pre-wrap;padding:1em;border-radius:8px}
        table{border-collapse:collapse;width:100%}td,th{border:1px solid #dfe3ec;padding:.42em .7em;text-align:left}img{height:auto;max-width:100%}
        """
    static func encode(_ raw: String, _ blocks: [Block], title: String, file: URL?, book: Bool) throws -> Data {
        var map = [String: String]()
        var images = [(String, Data)]()
        var media = ""
        var bytes = 0
        for b in blocks {
            for run in b.runs {
                guard let path = run.image, map[path] == nil, map.count < 48,
                    let image = Article.picture(path, file, 1100),
                    let tif = image.tiffRepresentation,
                    let png = NSBitmapImageRep(data: tif)?.representation(using: .png, properties: [:])
                else { continue }
                bytes += png.count
                if bytes > BookArchive.limit { throw ZYError("图片总大小超出限制，请压缩图片后再导出。") }
                if book {
                    let name = "pic\(images.count+1)"
                    let link = "images/\(name).png"
                    media += "<item id=\"\(name)\" href=\"\(link)\" media-type=\"image/png\"/>"
                    images.append(("OEBPS/" + link, png))
                    map[path] = link
                } else {
                    map[path] = "data:image/png;base64," + png.base64EncodedString()
                }
            }
        }
        let body = try Markdown.shared.convert("makeWeb", raw, map)
        let page = """
            <html xmlns="http://www.w3.org/1999/xhtml" lang="zh-CN" xml:lang="zh-CN"><head><meta charset="utf-8"/><meta name="viewport" content="width=device-width,initial-scale=1"/><title>\(title.xml)</title><style>\(style)</style></head><body>
            \(body)
            </body></html>
            """
        if !book { return Data(("<!DOCTYPE html>\n" + page).utf8) }
        let xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        let mime = "application/epub+zip"
        let container =
            xml + """
                <container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
                <rootfiles><rootfile full-path="OEBPS/book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
                """
        let date = ISO8601DateFormatter().string(from: Date())
        let opf =
            xml + """
                <package xmlns="http://www.idpf.org/2007/opf" unique-identifier="book-id" version="3.0">
                <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="book-id">urn:uuid:\(UUID().uuidString)</dc:identifier><dc:language>zh-CN</dc:language><dc:title>\(title.xml)</dc:title><meta property="dcterms:modified">\(date)</meta></metadata>
                <manifest><item id="content" href="content.xhtml" media-type="application/xhtml+xml"/>
                <item id="toc" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>\(media)</manifest>
                <spine><itemref idref="content"/></spine></package>
                """
        let sections = blocks.filter { $0.heading > 0 }
        var links = sections.enumerated().map { n, b in
            let caption = b.runs.map(\.text).joined().xml
            return "<li><a href=\"content.xhtml#s\(n+1)\">\(caption.isEmpty ? "章节 \(n+1)":caption)</a></li>"
        }.joined()
        if links.isEmpty { links = "<li><a href=\"content.xhtml\">\(title.xml)</a></li>" }
        let nav =
            xml + """
                <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="zh-CN">
                <head><title>目录</title></head><body><nav epub:type="toc"><h1>目录</h1><ol>\(links)</ol></nav></body></html>
                """
        let files = [
            ("mimetype", mime), ("META-INF/container.xml", container), ("OEBPS/book.opf", opf),
            ("OEBPS/nav.xhtml", nav), ("OEBPS/content.xhtml", xml + page),
        ]
        return try BookArchive.bundle(files.map { ($0.0, Data($0.1.utf8)) } + images)
    }
    static func decodeBook(_ data: Data) throws -> String {
        let archive = try BookArchive(data)
        let index = try XMLElement.read(archive.get("META-INF/container.xml"))
        guard let start = index.nested("rootfile").first?.prop("full-path") else { throw ZYError("电子书缺少目录文件。") }
        let pack = try XMLElement.read(archive.get(start))
        let dir = (start as NSString).deletingLastPathComponent
        var files = [String: String]()
        for item in pack.nested("item") {
            if let name = item.prop("id"), let ref = item.prop("href"),
                item.prop("media-type")?.contains("html") == true
            {
                let chapter = ref.components(separatedBy: "#")[0]
                let file = chapter.removingPercentEncoding ?? chapter
                let key = dir.isEmpty ? file : dir + "/" + file
                var path = [String]()
                for part in key.split(separator: "/") {
                    if part == ".." {
                        if !path.isEmpty { path.removeLast() }
                    } else if part != "." {
                        path.append(String(part))
                    }
                }
                files[name] = path.joined(separator: "/")
            }
        }
        var chapters = [String]()
        var length = 0
        for ref in pack.nested("itemref") {
            guard let id = ref.prop("idref"), let key = files[id] else { continue }
            let bytes = try archive.get(key)
            length += bytes.count
            if length > BookArchive.limit * 2 { throw ZYError("电子书正文过大。") }
            chapters.append(try decodeHTML(bytes, xhtml: true))
        }
        if chapters.isEmpty { throw ZYError("没有找到可导入的电子书章节。") }
        return chapters.joined(separator: "\n\n")
    }
    static func decodeHTML(_ data: Data, xhtml: Bool = false) throws -> String {
        let root = try XMLElement.read(data, html: !xhtml)
        let body = root.nested("body").first ?? root
        func convert(_ node: XMLNode, depth: Int = 0) -> String {
            if node.kind == .text { return (node.stringValue ?? "").replacingRE(#"\s+"#, " ") }
            guard let e = node as? XMLElement, depth < 100 else { return "" }
            func kids() -> String { (e.children ?? []).map { convert($0, depth: depth + 1) }.joined() }
            switch e.tag {
            case "script", "style", "nav", "iframe", "object", "form", "head", "template", "svg", "noscript":
                return ""
            case "br": return "  \n"
            case "hr": return "\n\n---\n\n"
            case "div", "section", "article", "p", "header", "footer": return "\n\n" + kids().trimmed + "\n\n"
            case "strong", "b": return "**" + kids().trimmed + "**"
            case "em", "i": return "*" + kids().trimmed + "*"
            case "s", "strike", "del": return "~~" + kids().trimmed + "~~"
            case "code", "kbd": return "`" + (e.stringValue ?? "") + "`"
            case "pre": return "\n\n```\n" + (e.stringValue ?? "").trimmingCharacters(in: .newlines) + "\n```\n\n"
            case "h1", "h2", "h3", "h4", "h5", "h6":
                return "\n\n" + String(repeating: "#", count: Int(e.tag.suffix(1)) ?? 1) + " " + kids().trimmed
                    + "\n\n"
            case "ul", "ol":
                let start = Int(e.prop("start") ?? "1") ?? 1
                let items = e.elements.filter { $0.tag == "li" }.enumerated().map { i, item in
                    let mark = e.tag == "ul" ? "- " : "\(min(1_000_000,start)+i). "
                    return mark + convert(item, depth: depth + 1).trimmed.replacingOccurrences(of: "\n", with: "\n  ")
                }.joined(separator: "\n")
                return "\n\n" + items + "\n\n"
            case "blockquote": return "\n\n> " + kids().trimmed.replacingOccurrences(of: "\n", with: "\n> ") + "\n\n"
            case "a":
                let title = kids().trimmed
                guard let href = e.prop("href"),
                    ["#", "https:", "http:", "mailto:"].contains(where: { href.lowercased().hasPrefix($0) })
                else { return title }
                return "[\(title)](\(href))"
            case "img": return "〔图片 · " + (e.prop("alt") ?? "插图") + "〕"
            case "table":
                let rows = e.nested("tr").map { row in
                    row.elements.filter { ["td", "th"].contains($0.tag) }.map {
                        convert($0, depth: depth + 1).trimmed
                    }
                }
                return markdownTable(rows)
            default: return kids()
            }
        }
        return convert(body).replacingRE(#"\n[ \t]*\n(?:[ \t]*\n)+"#, "\n\n").trimmed + "\n"
    }
}

func markdownTable(_ rows: [[String]]) -> String {
    guard let width = rows.map(\.count).max(), width > 0, width < 500 else { return "" }
    var out = [String]()
    for row in rows {
        let values =
            row.map {
                $0.trimmed.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
            } + Array(repeating: "", count: width - row.count)
        out.append("| " + values.joined(separator: " | ") + " |")
        if out.count == 1 { out.append("|" + String(repeating: " --- |", count: width)) }
    }
    return "\n\n" + out.joined(separator: "\n") + "\n\n"
}
