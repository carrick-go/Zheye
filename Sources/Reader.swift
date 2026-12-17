import AppKit
import ImageIO

private extension NSAttributedString.Key {
    static let taskOffset = Self("cn.zheye.taskOffset")
}

struct LayoutMap {
    var lines = [Int]()
    var locations = [Int]()
    mutating func append(_ line: Int, _ location: Int) {
        if lines.last != line {
            lines.append(line)
            locations.append(location)
        }
    }
    private func preceding(_ value: Int, in indices: [Int]) -> Int {
        var low = 0
        var high = indices.count
        while low < high {
            let mid = low + (high - low) / 2
            if indices[mid] <= value { low = mid + 1 } else { high = mid }
        }
        return max(0, low - 1)
    }
    func source(at location: Int) -> Int {
        let i = preceding(location, in: locations)
        return lines.isEmpty ? 0 : lines[i]
    }
    func offset(_ line: Int) -> Int {
        let i = preceding(line, in: lines)
        return locations.isEmpty ? 0 : locations[i]
    }
}

struct Article {
    var value = NSMutableAttributedString()
    var map = LayoutMap()
    var headings = [Heading]()
    static func picture(_ path: String, _ file: URL?, _ width: CGFloat) -> NSImage? {
        guard let file = file, file.isFileURL, let decoded = path.removingPercentEncoding,
            !decoded.isEmpty, !decoded.contains(":"), !decoded.hasPrefix("/"), !decoded.contains("\0")
        else { return nil }
        let root = file.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        let url = root.appendingPathComponent(decoded).standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix(root.path + "/"),
            ["png", "jpg", "jpeg", "heic", "webp", "gif", "tif", "tiff"].contains(url.pathExtension.lowercased()),
            let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
            info.isRegularFile == true, (info.fileSize ?? Int.max) < 32_000_000,
            let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        else { return nil }
        let options =
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(max(120, width * 2)),
            ] as CFDictionary
        guard let img = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        let factor = min(1, width / CGFloat(max(1, img.width)), 620 / CGFloat(max(1, img.height)))
        return NSImage(
            cgImage: img, size: NSSize(width: CGFloat(img.width) * factor, height: CGFloat(img.height) * factor))
    }
    static func compose(_ blocks: [Block], size: CGFloat, width: CGFloat, file: URL?, interactive: Bool = false) -> Article {
        var page = Article()
        let text = page.value
        var table: NSTextTable?
        var images = 0
        for b in blocks {
            page.map.append(b.line, text.length)
            var font = Ink.bodyFont(size)
            var color = b.quote > 0 ? Ink.muted : Ink.text
            let p = Ink.para(size, spacing: b.indent > 0 ? 4 : 12)
            let container = NSMutableAttributedString()
            if b.heading > 0 {
                page.headings.append(
                    Heading(title: b.runs.map(\.text).joined(), level: b.heading, line: b.line, offset: text.length))
                font = Ink.heading(b.heading, size)
                p.minimumLineHeight = font.pointSize * 1.36
                p.paragraphSpacingBefore = text.length == 0 ? 0 : (b.heading <= 2 ? 16 : 10)
                p.paragraphSpacing = b.heading == 1 ? 15 : 8
                color = Ink.title
            }
            if b.quote > 0 && b.type == "text" {
                let single = NSTextTable()
                single.numberOfColumns = 1
                single.setContentWidth(99.8, type: .percentageValueType)
                let box = NSTextTableBlock(
                    table: single, startingRow: 0, rowSpan: 1, startingColumn: 0, columnSpan: 1)
                box.setBorderColor(Ink.quote, for: .minX)
                box.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
                box.setWidth(15, type: .absoluteValueType, for: .padding, edge: .minX)
                box.setWidth(4, type: .absoluteValueType, for: .padding, edge: .maxY)
                box.setWidth(4, type: .absoluteValueType, for: .padding, edge: .minY)
                box.setWidth(9, type: .absoluteValueType, for: .margin, edge: .maxY)
                p.textBlocks = [box]
                p.paragraphSpacing = 0
            }
            if b.type == "code" || b.type == "hr" {
                let single = NSTextTable()
                single.numberOfColumns = 1
                single.setContentWidth(99.8, type: .percentageValueType)
                let box = NSTextTableBlock(
                    table: single, startingRow: 0, rowSpan: 1, startingColumn: 0, columnSpan: 1)
                if b.type == "hr" {
                    box.setWidth(1, type: .absoluteValueType, for: .border, edge: .minY)
                    box.setBorderColor(Ink.hairline)
                    box.setWidth(12, type: .absoluteValueType, for: .margin, edge: .minY)
                    font = Ink.font(1)
                    p.minimumLineHeight = 1
                    p.lineSpacing = 0
                } else {
                    box.backgroundColor = Ink.block
                    box.setWidth(14, type: .absoluteValueType, for: .padding)
                    font = .monospacedSystemFont(ofSize: size * 0.86, weight: .regular)
                    p.lineBreakMode = .byCharWrapping
                    p.minimumLineHeight = size * 1.38
                }
                box.setWidth(14, type: .absoluteValueType, for: .margin, edge: .maxY)
                p.textBlocks = [box]
                p.paragraphSpacing = 0
            }
            if b.type == "cell", let row = b.row, let col = b.col, let cols = b.cols, cols > 0 {
                if row == 0 && col == 0 {
                    table = NSTextTable()
                    table?.numberOfColumns = cols
                    table?.layoutAlgorithm = .automaticLayoutAlgorithm
                    table?.collapsesBorders = true
                    table?.setContentWidth(99.8, type: .percentageValueType)
                    table?.setWidth(14, type: .absoluteValueType, for: .margin, edge: .maxY)
                }
                if let table = table {
                    let cell = NSTextTableBlock(
                        table: table, startingRow: row, rowSpan: 1, startingColumn: col, columnSpan: 1)
                    cell.setWidth(0.8, type: .absoluteValueType, for: .border)
                    cell.setWidth(7, type: .absoluteValueType, for: .padding)
                    cell.setWidth(11, type: .absoluteValueType, for: .padding, edge: .minX)
                    cell.setWidth(11, type: .absoluteValueType, for: .padding, edge: .maxX)
                    cell.setBorderColor(Ink.hairline)
                    cell.verticalAlignment = .middleAlignment
                    if b.header == true { cell.backgroundColor = Ink.block }
                    font = Ink.font(size * 0.92, b.header == true ? .semibold : .regular)
                    p.textBlocks = [cell]
                    p.minimumLineHeight = size * 1.35
                    p.paragraphSpacing = 0
                    p.alignment = b.alignment == "center" ? .center : b.alignment == "right" ? .right : .left
                }
            }
            if b.indent > 0 && b.type != "cell" {
                let margin = CGFloat(b.indent - 1) * size * 1.42
                let step = max(size * 1.48, (b.marker as NSString).size(withAttributes: [.font: font]).width + 7)
                p.firstLineHeadIndent = margin + (b.marker.isEmpty ? step : 0)
                p.headIndent = margin + step
                p.tabStops = [NSTextTab(textAlignment: .left, location: margin + step, options: [:])]
                if !b.marker.isEmpty {
                    container.append(
                        NSAttributedString(
                            string: b.marker + "\t",
                            attributes: [.foregroundColor: Ink.accent, .font: Ink.font(size, .medium)]))
                    if interactive, let offset = b.taskOffset, let done = b.done {
                        container.addAttributes(
                            [
                                .taskOffset: offset, .cursor: NSCursor.pointingHand,
                                .toolTip: done ? "标记为未完成" : "标记为完成",
                                .font: Ink.font(size * 1.23, .medium),
                            ], range: NSRange(location: 0, length: 1))
                    }
                }
                if b.done == true { color = Ink.dim }
            }
            for run in b.runs {
                var a: Attributes = [.font: font, .foregroundColor: color]
                if run.bold == true { a[.font] = Ink.font(font.pointSize, .bold) }
                if run.italic == true { a[.obliqueness] = 0.18 }
                if b.done == true || run.strike == true { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                if run.code == true {
                    a[.font] = NSFont.monospacedSystemFont(ofSize: size * 0.88, weight: .regular)
                    a[.foregroundColor] = Ink.mono
                    a[.backgroundColor] = Ink.block
                }
                if let href = run.href,
                    href.hasPrefix("#")
                        || ["https", "http", "mailto"].contains(URL(string: href)?.scheme?.lowercased() ?? "")
                {
                    a[.link] = href
                    a[.foregroundColor] = Ink.accent
                }
                if let path = run.image {
                    if images < 48, b.type != "cell",
                        let image = picture(
                            path, file,
                            min(CGFloat(max(40, run.displayWidth ?? 5000)), max(80, width - p.headIndent - 25)))
                    {
                        let attachment = NSTextAttachment()
                        attachment.attachmentCell = NSTextAttachmentCell(imageCell: image)
                        container.append(NSAttributedString(attachment: attachment))
                        images += 1
                    } else {
                        a[.foregroundColor] = Ink.muted
                        a[.backgroundColor] = Ink.block
                        container.append(NSAttributedString(string: "〔图片 · \(run.text)〕", attributes: a))
                    }
                } else {
                    container.append(NSAttributedString(string: run.text, attributes: a))
                }
            }
            if b.type == "code" { Syntax.color(container.string, in: container, start: 0) }
            container.append(NSAttributedString(string: "\n", attributes: [.font: font, .foregroundColor: color]))
            container.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: container.length))
            text.append(container)
        }
        return page
    }
}

final class ReaderText: NSTextView {
    var editAt: ((Int) -> Void)?
    var toggleTask: ((Int) -> Void)?

    // Layout manager coordinates exclude the text container inset. Test the
    // actual marker, not the nearest insertion point or the entire list row.
    func task(at point: NSPoint) -> Int? {
        guard let lm = layoutManager, let tc = textContainer, let storage = textStorage,
            storage.length > 0 else { return nil }
        let p = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = lm.glyphIndex(for: p, in: tc)
        guard glyph < lm.numberOfGlyphs else { return nil }
        for g in max(0, glyph - 1)...glyph {
            let i = lm.characterIndexForGlyph(at: g)
            guard i < storage.length, let source = storage.attribute(.taskOffset, at: i, effectiveRange: nil) as? Int
            else { continue }
            let box = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc)
            if box.insetBy(dx: -3, dy: 0).contains(p) { return source }
        }
        return nil
    }

    func replaceTask(at index: Int, source: Int, with row: NSAttributedString) -> Bool {
        guard let storage = textStorage, index + row.length <= storage.length, index < storage.length,
            storage.attribute(.taskOffset, at: index, effectiveRange: nil) as? Int == source else { return false }
        let range = NSRange(location: index, length: row.length)
        guard storage.mutableString.paragraphRange(for: NSRange(location: index, length: 0)) == range else { return false }
        storage.replaceCharacters(in: range, with: row)
        return true
    }

    override func cancelOperation(_ sender: Any?) {
        if let desk = window?.windowController as? Desk, desk.canvas.zen {
            desk.immerse(nil)
        } else {
            super.cancelOperation(sender)
        }
    }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
            let offset = task(at: convert(event.locationInWindow, from: nil)) {
            if event.clickCount == 1 {
                window?.makeFirstResponder(self)
                toggleTask?(offset)
            }
            return
        }
        if event.clickCount == 2, let editAt = editAt, !event.modifierFlags.contains(.option) {
            editAt(characterIndexForInsertion(at: convert(event.locationInWindow, from: nil)))
        } else {
            super.mouseDown(with: event)
        }
    }
}
