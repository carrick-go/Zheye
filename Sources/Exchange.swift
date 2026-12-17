import AppKit
import UniformTypeIdentifiers

enum Exchange: String, CaseIterable {
    case pdf, html, docx, odt, epub, tex, wiki, doc, rtf, txt
    var label: String {
        switch self {
        case .pdf: return "PDF（含标题书签）"
        case .html: return "网页（HTML）"
        case .docx: return "Word 文档（DOCX）"
        case .odt: return "开放文档（ODT）"
        case .epub: return "电子书（EPUB）"
        case .tex: return "LaTeX 文稿（TEX）"
        case .wiki: return "MediaWiki 源码"
        case .doc: return "旧版 Word（DOC）"
        case .rtf: return "富文本（RTF）"
        case .txt: return "纯文本（TXT）"
        }
    }
    var extensions: [String] {
        switch self {
        case .html: return ["html", "htm", "xhtml"]
        case .tex: return ["tex", "latex"]
        case .wiki: return ["wiki", "mediawiki"]
        default: return [rawValue]
        }
    }
    var description: String {
        switch self {
        case .pdf: return "使用 A4 分页，按文档标题自动生成分级书签。"
        case .docx, .odt: return "保留常用文字样式、标题层级、表格和链接。图片用说明文字代替。"
        case .html, .epub: return "嵌入符合条件的本地图片。网络图片用说明文字代替。"
        case .tex: return "生成适合 XeLaTeX 的常用结构，复杂公式和特殊环境需自行校对。"
        case .wiki: return "导出常用标题、列表、链接、表格等标记，复杂模板需校对。"
        case .txt: return "以 UTF-8 编码导出可读正文，不含 Markdown 格式标记。"
        default: return "导出基础富文本，复杂版式可能变化。"
        }
    }
    func export(_ source: String, title: String, file: URL?) throws -> Data {
        guard let blocks = Markdown.shared.parse(source) else { throw ZYError("无法解析 Markdown 文档。") }
        switch self {
        case .pdf: return try BookPDF.render(blocks, title: title, file: file)
        case .html, .epub: return try WebDoc.encode(source, blocks, title: title, file: file, book: self == .epub)
        case .docx, .odt: return try OfficeDoc.write(blocks, odt: self == .odt)
        case .tex, .wiki: return Data(try Markdown.shared.convert("exportMarkup", source, rawValue).utf8)
        case .txt, .doc, .rtf:
            let content = Article.compose(blocks, size: 12, width: 480, file: nil).value
            if self == .txt { return Data(content.string.replacingOccurrences(of: "\u{2028}", with: "\n").utf8) }
            let kind: NSAttributedString.DocumentType = self == .doc ? .docFormat : .rtf
            return try content.data(
                from: NSRange(location: 0, length: content.length), documentAttributes: [.documentType: kind])
        }
    }
    func read(_ data: Data) throws -> String {
        let raw: String
        switch self {
        case .docx, .odt: raw = try OfficeDoc.read(data, odt: self == .odt)
        case .epub: raw = try WebDoc.decodeBook(data)
        case .html: raw = try WebDoc.decodeHTML(data)
        case .pdf: raw = try BookPDF.extract(data)
        case .wiki, .tex: raw = try Markdown.shared.convert("importMarkup", TextFile(bytes: data).text, rawValue)
        case .txt: raw = try TextFile(bytes: data).text
        case .doc, .rtf:
            let kind: NSAttributedString.DocumentType = self == .doc ? .docFormat : .rtf
            let text = try NSAttributedString(data: data, options: [.documentType: kind], documentAttributes: nil)
            raw = text.string
        }
        if raw.trimmed.isEmpty && !data.isEmpty { throw ZYError("没有识别出可导入的正文。请检查文件是否为空或受保护。") }
        return raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
    }
    static func menu() -> NSMenu {
        let items = NSMenu(title: "导出为")
        for format in allCases {
            if format == .tex || format == .doc { items.sep() }
            let item = items.add(format.label + "…", #selector(Desk.exportFile(_:)))
            item.representedObject = format.rawValue
            item.toolTip = format.description
        }
        return items
    }
}
extension Desk {
    @objc func exportFile(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, let format = Exchange(rawValue: id),
            let window = window, let doc = document as? Note
        else { return }
        if canvas.editor.hasMarkedText() { canvas.editor.unmarkText() }
        let snapshot = canvas.editor.string
        let file = doc.fileURL
        let title =
            file?.deletingPathExtension().lastPathComponent ?? Markdown.shared.parse(snapshot)?.first(where: {
                $0.heading > 0
            })?.runs.map(\.text).joined() ?? "未命名"
        let safe = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let panel = NSSavePanel()
        panel.title = "导出为" + format.label
        panel.message = format.description
        panel.nameFieldStringValue = String(safe.prefix(70)) + "." + format.rawValue
        panel.isExtensionHidden = false
        if let type = UTType(filenameExtension: format.rawValue) { panel.allowedContentTypes = [type] }
        panel.directoryURL = file?.deletingLastPathComponent()
        panel.prompt = "导出"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                if url.standardizedFileURL.resolvingSymlinksInPath()
                    == file?.standardizedFileURL.resolvingSymlinksInPath()
                {
                    throw ZYError("请选择新的导出文件，不要覆盖当前 Markdown 文档。")
                }
                let data = try format.export(snapshot, title: title, file: file)
                try data.write(to: url, options: .atomic)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch { reportConversion(error, action: "导出") }
        }
    }
}
func reportConversion(_ error: Error, action: String) {
    let info = NSAlert()
    info.messageText = action + "未完成"
    info.informativeText =
        error is ZYError ? error.localizedDescription : "请检查文件格式、访问权限和可用空间。\n" + error.localizedDescription
    info.addButton(withTitle: "好")
    info.runModal()
}
extension ApplicationDelegate {
    @objc func importFile(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.title = "导入为 Markdown"
        panel.prompt = "导入"
        panel.message = "导入为新的 Markdown 副本。PDF 仅提取文字，复杂排版和图片可能无法保留。"
        panel.allowedContentTypes = Exchange.allCases.flatMap { $0.extensions }.compactMap {
            UTType(filenameExtension: $0)
        }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        let done: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let file = panel.url else { return }
            do {
                guard
                    let kind = Exchange.allCases.first(where: {
                        $0.extensions.contains(file.pathExtension.lowercased())
                    })
                else { throw ZYError("请选择支持的文档格式。") }
                if let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                    bytes > 200 * 1024 * 1024
                {
                    throw ZYError("这份文件超过 200 MB，请先拆成较小的文档。")
                }
                let text = try kind.read(Data(contentsOf: file, options: .mappedIfSafe))
                let dc = NSDocumentController.shared
                guard let doc = try dc.openUntitledDocumentAndDisplay(false) as? Note else {
                    throw ZYError("无法新建文档。")
                }
                try doc.read(from: Data(text.utf8), ofType: "net.daringfireball.markdown")
                doc.displayName = file.deletingPathExtension().lastPathComponent + "（导入）"
                if doc.windowControllers.isEmpty { doc.makeWindowControllers() }
                doc.updateChangeCount(.changeDone)
                doc.showWindows()
            } catch { reportConversion(error, action: "导入") }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: done)
        } else {
            panel.begin(completionHandler: done)
        }
    }
}
