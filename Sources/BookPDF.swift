import AppKit
import PDFKit

enum BookPDF {
    static func render(_ blocks: [Block], title: String, file: URL?) throws -> Data {
        var outcome: Result<Data, Error>!
        NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
            outcome = Result { try makePages(blocks, title: title, file: file) }
        }
        return try outcome.get()
    }
    private static func makePages(_ blocks: [Block], title: String, file: URL?) throws -> Data {
        let sheet = NSSize(width: 595.28, height: 841.89)
        let margin = NSSize(width: 49, height: 51)
        let size = NSSize(width: sheet.width - 2 * margin.width, height: sheet.height - 2 * margin.height)
        let article = Article.compose(blocks, size: 12.5, width: size.width, file: file)
        let text = NSTextStorage(attributedString: article.value)
        let layout = NSLayoutManager()
        text.addLayoutManager(layout)
        let result = PDFDocument()
        let failure = ZYError("无法完成 PDF 分页，请检查是否有超宽的表格或图片。")
        var pages = [NSTextView]()
        var location = 0
        var bookmarks = [(Heading, Int, CGFloat)]()
        var nextHeading = 0
        repeat {
            let tc = NSTextContainer(containerSize: size)
            tc.lineFragmentPadding = 0
            layout.addTextContainer(tc)
            let view = NSTextView(frame: NSRect(origin: .zero, size: sheet), textContainer: tc)
            view.appearance = NSAppearance(named: .aqua)
            view.isEditable = false
            view.isSelectable = false
            view.drawsBackground = false
            view.isVerticallyResizable = false
            view.isHorizontallyResizable = false
            tc.widthTracksTextView = false
            tc.heightTracksTextView = false
            view.textContainerInset = margin
            tc.containerSize = size
            pages.append(view)
            layout.ensureLayout(for: tc)
            let glyphs = layout.glyphRange(for: tc)
            guard glyphs.end > location || text.length == 0 else { throw failure }
            location = glyphs.end
            while nextHeading < article.headings.count {
                let heading = article.headings[nextHeading]
                let g = layout.glyphIndexForCharacter(at: heading.offset)
                if g >= glyphs.end { break }
                let y = layout.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY
                bookmarks.append(
                    (heading, result.pageCount, min(sheet.height, sheet.height - margin.height - y + 14)))
                nextHeading += 1
            }
            let raw = view.dataWithPDF(inside: NSRect(origin: .zero, size: sheet))
            guard let pdf = PDFDocument(data: raw), let page = pdf.page(at: 0) else { throw failure }
            result.insert(page, at: result.pageCount)
        } while location < layout.numberOfGlyphs
        let root = PDFOutline()
        var parents = [(Int, PDFOutline)]()
        for (heading, index, y) in bookmarks {
            guard let page = result.page(at: index) else { throw failure }
            let entry = PDFOutline()
            entry.label = heading.title
            entry.destination = PDFDestination(page: page, at: NSPoint(x: 0, y: y))
            while let last = parents.last, last.0 >= heading.level { parents.removeLast() }
            let parent = parents.last?.1 ?? root
            parent.insertChild(entry, at: parent.numberOfChildren)
            entry.isOpen = true
            parents.append((heading.level, entry))
        }
        if !bookmarks.isEmpty { result.outlineRoot = root }
        result.documentAttributes = [
            PDFDocumentAttribute.titleAttribute: title, PDFDocumentAttribute.creatorAttribute: appTitle,
        ]
        guard let data = result.dataRepresentation() else { throw failure }
        return data
    }
    static func extract(_ data: Data) throws -> String {
        guard let doc = PDFDocument(data: data), !doc.isLocked, doc.allowsCopying else {
            throw ZYError("这份 PDF 无法读取或不允许复制，请选择可提取文字的文档。")
        }
        let plain = (0..<doc.pageCount).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n\n")
        guard !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ZYError("没有可提取的文字。扫描件需要先做文字识别。")
        }
        // PingFang shares glyphs between some ideographs and their radical variants.
        let substitutes = Dictionary(
            uniqueKeysWithValues: zip(
                "⺃⺎⺏⺐⺒⺓⺔⺕⺙⺛⺞⺟⺠⺢⺤⺦⺨⺫⺯⺱⺲⺹⺺⺾⻁⻃⻄⻅⻆⻉⻋⻌⻑⻒⻓⻔⻖⻘⻙⻚⻛⻜⻝⻟⻢⻣⻤⻥⻦⻧⻨⻩⻪⻫⻬⻭⻮⻰⻱⻲⻳".unicodeScalars,
                "乚兀尣尢巳幺彑彐攵旡歺母民氺爫丬犭罒糹罓罒耂肀艹虎覀西见角贝车辶長镸长门阝青韦页风飞食飠马骨鬼鱼鸟卤麦黄黾斉齐歯齿龙龜亀龟".unicodeScalars))
        var normalized = ""
        for scalar in plain.unicodeScalars {
            if let corrected = substitutes[scalar] {
                normalized.unicodeScalars.append(corrected)
            } else if (0x2E80...0x2FDF).contains(scalar.value) || scalar.value == 0xFF61 {
                normalized += String(scalar).precomposedStringWithCompatibilityMapping
            } else {
                normalized.unicodeScalars.append(scalar)
            }
        }
        return normalized
    }
}
