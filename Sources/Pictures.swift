import AppKit
import ImageIO
import UniformTypeIdentifiers

enum Pictures {
    static let formats = ["png", "jpg", "jpeg", "heic", "webp", "gif", "tiff", "tif"]
    static let pattern = NSRegularExpression(#"^!\[([^\]\n]*)\]\(([^)\s]+)(?:\s+"width=([0-9]{1,5})")?\)[ \t]*$"#)
    static func fileData(_ url: URL) -> Data? {
        guard url.isFileURL, formats.contains(url.pathExtension.lowercased()),
            let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 32_000_000
        else { return nil }
        return try? Data(contentsOf: url)
    }
    static func from(_ board: NSPasteboard) -> Data? {
        if let data = board.data(forType: .png) { return data }
        if let url = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?
            .first
        {
            return fileData(url)
        }
        return board.data(forType: .tiff)
    }
    static func store(_ data: Data, near file: URL) throws -> String {
        guard data.count < 32_000_000,
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = props[kCGImagePropertyPixelWidth] as? Int,
            let height = props[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0, height <= 48_000_000 / width
        else { throw ZYError("无法读取这张图片，请选择小于 32 MB、4800 万像素以内的图片。") }
        let png: Data
        if CGImageSourceGetType(source) as String? == "public.png" {
            png = data
        } else {
            let options =
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(width, height),
                ] as CFDictionary
            guard let img = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
                let encoded = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]),
                encoded.count < 32_000_000
            else { throw ZYError("图片转为 PNG 后过大，请压缩后再试。") }
            png = encoded
        }
        let root = file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let name = Prefs.get("assets", 0) == 1 ? "assets" : file.deletingPathExtension().lastPathComponent + ".assets"
        let dir = root.appendingPathComponent(name, isDirectory: true)
        guard dir.resolvingSymlinksInPath().standardizedFileURL.path == dir.standardizedFileURL.path else {
            throw ZYError("图片目录是符号链接，请在设置里更换保存位置。")
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let leaf = "image-" + UUID().uuidString.lowercased().prefix(12) + ".png"
        let escaped =
            String(name).addingPercentEncoding(
                withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._"))) ?? "assets"
        try png.write(to: dir.appendingPathComponent(String(leaf)), options: .withoutOverwriting)
        return escaped + "/" + leaf
    }
    static func markdown(_ path: String, alt: String = "图片", width: Int? = nil) -> String {
        let title = width.map { " \"width=\($0)\"" } ?? ""
        return "![\(alt)](\(path)\(title))"
    }
    static func insertion(_ path: String, into text: NSString, at r: NSRange) -> Edit {
        let pad = r.location > 0 && text.character(at: r.location - 1) != 10 ? "\n\n" : ""
        let tail = r.end < text.length && text.character(at: r.end) == 10 ? "\n" : "\n\n"
        return Edit(r, pad + markdown(path) + tail)
    }
}

final class Illustration: NSObject {
    let image: NSImage
    let target: String
    let label: String
    init(_ image: NSImage, _ target: String, _ label: String) {
        self.image = image
        self.target = target
        self.label = label
    }
    func box(_ row: NSRect) -> NSRect {
        NSRect(x: row.minX, y: row.minY + 7, width: image.size.width, height: image.size.height)
    }
    func draw(_ row: NSRect) {
        let r = box(row)
        image.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSColor.white.setFill()
        let handle = NSBezierPath(
            roundedRect: NSRect(x: r.maxX - 12, y: r.maxY - 12, width: 12, height: 12), xRadius: 3, yRadius: 3)
        handle.fill()
        Ink.accent.setStroke()
        handle.stroke()
    }
}
extension NSAttributedString.Key {
    static let illustration = Self("local.chale.Zheye.pic")
}
extension Writer {
    func paintPicture(_ line: String, _ range: NSRange, _ storage: NSTextStorage) -> Bool {
        guard let file = mediaFile, let match = Pictures.pattern.first(line), let container = textContainer else {
            return false
        }
        let raw = line as NSString
        let width =
            match.range(at: 3).location == NSNotFound ? 750 : Int(raw.substring(with: match.range(at: 3))) ?? 750
        let limit = min(max(40, container.containerSize.width - 6), max(40, CGFloat(width)))
        let target = raw.substring(with: match.range(at: 2))
        guard let image = Article.picture(target, file, limit) else { return false }
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = image.size.height + 14
        let pic = Illustration(image, target, raw.substring(with: match.range(at: 1)))
        storage.setAttributes(
            [
                .font: Ink.font(0.1), .foregroundColor: NSColor.clear, .paragraphStyle: p,
                .illustration: pic, NSAttributedString.Key("cn.zheye.decoration"): "picture",
            ], range: range)
        return true
    }
    func beginResize(_ event: NSEvent, _ point: NSPoint) -> Bool {
        guard !sourceMode, !hasMarkedText(), let lm = layoutManager, let tc = textContainer, let store = textStorage
        else { return false }
        let glyph = lm.glyphIndex(for: point, in: tc)
        guard glyph < lm.numberOfGlyphs else { return false }
        let idx = lm.characterIndexForGlyph(at: glyph)
        guard idx < store.length,
            let pic = store.attribute(.illustration, at: idx, effectiveRange: nil) as? Illustration
        else { return false }
        let r = pic.box(lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil))
        guard abs(r.maxX - point.x) < 18, abs(r.maxY - point.y) < 18, let window = window else { return false }
        let initial = event.locationInWindow.x
        var width = r.width
        let overlay = NSImageView(frame: r.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y))
        overlay.image = pic.image
        overlay.imageScaling = .scaleAxesIndependently
        overlay.alphaValue = 0.88
        addSubview(overlay)
        defer { overlay.removeFromSuperview() }
        while let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            if next.type == .leftMouseUp { break }
            width = max(42, min(tc.containerSize.width - 6, r.width + next.locationInWindow.x - initial))
            overlay.setFrameSize(NSSize(width: width, height: r.height * width / max(1, r.width)))
        }
        if abs(width - r.width) > 1 {
            var range = store.mutableString.lineRange(for: NSRange(location: idx, length: 0))
            if range.length > 0 && store.mutableString.character(at: range.end - 1) == 10 { range.length -= 1 }
            let value = Pictures.markdown(pic.target, alt: pic.label, width: Int(width.rounded()))
            let after = range.end < store.length ? value : value + "\n"
            performEdit(
                Edit(range, after, NSRange(location: range.location + value.utf16.count + 1, length: 0)), scroll: false)
        }
        return true
    }
}
extension Desk {
    @objc func choosePicture(_ sender: Any?) {
        guard let window = window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "插入"
        panel.beginSheetModal(for: window) { [weak self] choice in
            guard choice == .OK, let url = panel.url else { return }
            guard let data = Pictures.fileData(url) else {
                NSApp.presentError(ZYError("请选择可读取且小于 32 MB 的本地图片。"))
                return
            }
            self?.insertPicture(data)
        }
    }
    func insertPicture(_ data: Data) {
        guard let note = document as? Note, let win = window, !canvas.editor.hasMarkedText() else {
            NSSound.beep()
            return
        }
        if canvas.mode == .read { canvas.switchMode(.write) }
        let e = canvas.editor
        let range = e.selectedRange()
        let revision = note.saving.revision
        func commit(_ url: URL) {
            guard document as? Note === note, note.saving.revision == revision, !e.hasMarkedText() else { return }
            do {
                let path = try Pictures.store(data, near: url)
                win.makeFirstResponder(e)
                e.performEdit(Pictures.insertion(path, into: e.string as NSString, at: range))
            } catch { NSApp.presentError(error) }
        }
        if let url = note.fileURL {
            commit(url)
            return
        }
        let panel = NSSavePanel()
        panel.message = "请先保存文稿，图片会放在文稿旁边的文件夹中。"
        panel.nameFieldStringValue = "未命名.md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        let folder = Prefs.get("saveDir", "")
        if !folder.isEmpty { panel.directoryURL = URL(fileURLWithPath: folder) }
        panel.beginSheetModal(for: win) { choice in
            guard choice == .OK, let url = panel.url else { return }
            note.save(to: url, ofType: "net.daringfireball.markdown", for: .saveAsOperation) { error in
                if let error = error { NSApp.presentError(error) } else { commit(url) }
            }
        }
    }
}
