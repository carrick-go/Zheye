import AppKit

enum ClipForm: Int, CaseIterable {
    case rich, raw, plain, image, html
    var label: String { ["富文本", "Markdown 原文", "纯文本", "图片", "HTML 源码"][rawValue] }
    func payload(_ source: String, file: URL?) throws -> [NSPasteboard.PasteboardType: Data] {
        if self == .raw { return [.string: Data(source.utf8)] }
        guard let blocks = Markdown.shared.parse(source) else { throw ZYError("无法解析所选内容。") }
        if self == .html {
            let html = try WebDoc.encode(source, blocks, title: "折页", file: file, book: false)
            return [.string: html]
        }
        if self == .plain { return [.string: try Exchange.txt.export(source, title: "", file: nil)] }
        let formatted = Article.compose(blocks, size: self == .image ? 17 : 14, width: 688, file: file).value
        if self == .image { return [.png: try picture(formatted)] }
        let r = NSRange(location: 0, length: formatted.length)
        let html = try WebDoc.encode(source, blocks, title: "折页", file: file, book: false)
        let text = try Exchange.txt.export(source, title: "", file: nil)
        var output: [NSPasteboard.PasteboardType: Data] = [.html: html, .string: text]
        if let rtf = formatted.rtf(from: r, documentAttributes: [:]) { output[.rtf] = rtf }
        return output
    }
    private func picture(_ value: NSAttributedString) throws -> Data {
        guard value.length < 45000 else { throw ZYError("所选文字过长，请分段复制为图片。") }
        let layout = NSLayoutManager()
        let storage = NSTextStorage(attributedString: value)
        storage.addLayoutManager(layout)
        let container = NSTextContainer(containerSize: NSSize(width: 688, height: 1_000_000))
        layout.addTextContainer(container)
        let v = NSTextView(frame: NSRect(x: 0, y: 0, width: 760, height: 96), textContainer: container)
        v.isRichText = true
        v.isEditable = false
        v.isSelectable = false
        v.isVerticallyResizable = true
        v.maxSize = NSSize(width: 760, height: 1_000_000)
        v.appearance = NSAppearance(named: .aqua)
        v.textContainerInset = NSSize(width: 36, height: 30)
        v.textContainer?.lineFragmentPadding = 0
        v.textContainer?.containerSize = NSSize(width: 688, height: 1_000_000)
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        layout.ensureLayout(for: container)
        v.backgroundColor = Ink.page
        v.sizeToFit()
        let h = Int(ceil(v.bounds.height))
        guard h > 0, h <= 11000,
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 1520, pixelsHigh: h * 2, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: rep)
        else { throw ZYError("图片太长，请选择较短的一段文字。") }
        v.appearance!.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.cgContext.scaleBy(x: 2, y: 2)
            Ink.page.setFill()
            NSRect(x: 0, y: 0, width: 760, height: h).fill()
            v.displayIgnoringOpacity(v.bounds, in: context)
            NSGraphicsContext.restoreGraphicsState()
        }
        guard let out = rep.representation(using: .png, properties: [:]) else { throw ZYError("没有生成图片。") }
        return out
    }
    static func menu() -> NSMenu {
        let m = NSMenu(title: "复制为")
        for form in allCases {
            let i = m.add(form.label, #selector(Desk.copyAs(_:)), form == .rich ? "c" : "", Menus.opt)
            i.tag = form.rawValue
        }
        return m
    }
}
extension Canvas {
    func clipping() -> String {
        let v = mode == .read ? reader as NSTextView : editor
        let selection = v.selectedRange()
        if selection.length == 0 { return editor.string }
        let raw = v.string as NSString
        if mode != .read { return raw.substring(with: selection) }
        // A fragment of a paragraph has no independent syntax. Preserve the
        // exact selected words rather than copying adjacent, unselected text.
        return raw.substring(with: selection).replacingOccurrences(of: "\u{2028}", with: "\n")
    }
}
extension Desk {
    @objc func copyAs(_ sender: NSMenuItem) {
        guard let kind = ClipForm(rawValue: sender.tag), !canvas.editor.hasMarkedText() else {
            NSSound.beep()
            return
        }
        let text = canvas.clipping()
        if text.isEmpty {
            NSSound.beep()
            return
        }
        do {
            let payload = try kind.payload(text, file: canvas.file)
            let board = NSPasteboard.general
            board.clearContents()
            for (format, data) in payload { board.setData(data, forType: format) }
        } catch { NSApp.presentError(error) }
    }
}
