import AppKit
import ImageIO
import JavaScriptCore

let appTitle = "折页"
typealias Attributes = [NSAttributedString.Key: Any]

struct TextFile {
    var text = ""
    var separator = "\n"
    var bom = false
    init() {}
    init(bytes: Data) throws {
        bom = bytes.starts(with: [0xef, 0xbb, 0xbf])
        guard let raw = String(data: bytes.dropFirst(bom ? 3 : 0), encoding: .utf8), !raw.utf8.contains(0) else {
            throw NSError(
                domain: "Zheye", code: 10,
                userInfo: [
                    NSLocalizedDescriptionKey: "无法读取这个文件。",
                    NSLocalizedRecoverySuggestionErrorKey: "请确认它是 UTF-8 编码的 Markdown 文本。原文件没有被修改。",
                ])
        }
        if raw.contains("\r\n") {
            separator = "\r\n"
        } else if raw.contains("\r") && !raw.contains("\n") {
            separator = "\r"
        }
        text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
    func bytes(for value: String) -> Data {
        let content = separator == "\n" ? value : value.replacingOccurrences(of: "\n", with: separator)
        var data = Data()
        if bom { data.append(contentsOf: [0xef, 0xbb, 0xbf]) }
        data.append(contentsOf: content.utf8)
        return data
    }
}

struct Heading {
    var title: String
    var level: Int
    var line: Int
    var offset: Int
}
struct Run: Decodable {
    var text: String
    var bold, italic, strike, code: Bool?
    var href, image: String?
    var displayWidth: Int?
}
struct Block: Decodable {
    var line: Int
    var type: String
    var heading, quote, indent: Int
    var marker: String
    var runs: [Run]
    var done, header: Bool?
    var taskOffset: Int?
    var row, col, cols: Int?
    var alignment: String?
}

final class Markdown {
    static let shared = Markdown()
    private static let indexer = Markdown()
    private static let jobs: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    // The indexer owns a separate JSContext, serialized away from UI rendering.
    static func prepare(_ snapshot: String, done: @escaping ([Block]?, Int) -> Void) -> Operation {
        let work = BlockOperation()
        work.addExecutionBlock { [weak work] in
            guard let work = work, !work.isCancelled else { return }
            let words = Format.bodyCount(snapshot)
            if work.isCancelled { return }
            let parsed = Markdown.indexer.parse(snapshot)
            DispatchQueue.main.async { if !work.isCancelled { done(parsed, words) } }
        }
        jobs.addOperation(work)
        return work
    }
    private let context = JSContext()!
    private let parser: JSValue?
    private init() {
        context.exceptionHandler = { _, error in
            #if SELFTEST
                print("Markdown parser error", error?.toString() ?? "")
            #endif
        }
        for name in ["markdown-it.min", "parse", "convert"] {
            if let path = Bundle.main.url(forResource: name, withExtension: "js"),
                let script = try? String(contentsOf: path, encoding: .utf8)
            {
                context.evaluateScript(script, withSourceURL: path)
            }
        }
        parser = context.objectForKeyedSubscript("readMarkdown")
    }
    func convert(_ function: String, _ input: String, _ parameter: Any) throws -> String {
        guard let value = context.objectForKeyedSubscript(function)?.call(withArguments: [input, parameter]),
            value.isString, let text = value.toString()
        else {
            throw ZYError("转换失败，请检查文档格式。")
        }
        return text
    }
    func parse(_ value: String) -> [Block]? {
        guard let json = parser?.call(withArguments: [value])?.toString() else { return nil }
        return try? JSONDecoder().decode([Block].self, from: Data(json.utf8))
    }
}

enum Ink {
    private static let paper = color(0xffffff, 0x1d1e22)
    private static let warm = color(0xfcf7ee, 0x1d1e22)
    static var page: NSColor { Prefs.theme == 2 ? warm : paper }
    static func bodyFont(_ size: CGFloat) -> NSFont {
        let name = Prefs.get("font", "")
        if !name.isEmpty,
            let f = NSFont(name: name, size: size)
                ?? NSFontManager.shared.font(withFamily: name, traits: [], weight: 5, size: size)
        {
            return f
        }
        return font(size)
    }
    static let panel = color(0xf7f8fb, 0x222329)
    static let text = color(0x25272d, 0xe3e4e9)
    static let title = color(0x181b23, 0xf5f6fb)
    static let muted = color(0x646b77, 0xa2a8b6)
    static let dim = color(0x878d9a, 0x9396a1)
    static let accent = color(0x315fc7, 0x86afff)
    static let quote = color(0x9ab4eb, 0x607ead)
    static let hairline = color(0xe4e7ec, 0x383a42)
    static let wash = color(0xeaf0fd, 0x2c3852)
    static let mono = color(0x99405d, 0xf1a4bf)
    static let block = color(0xf4f5f8, 0x292b33)
    static func color(_ light: Int, _ dark: Int) -> NSColor {
        func rgb(_ n: Int) -> NSColor {
            NSColor(
                srgbRed: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255, blue: CGFloat(n & 255) / 255,
                alpha: 1)
        }
        let a = rgb(light)
        let b = rgb(dark)
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? b : a }
    }
    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: weight)
    }
    static func heading(_ level: Int, _ size: CGFloat) -> NSFont {
        let factor: [CGFloat] = [1, 1.94, 1.48, 1.23, 1.1, 1.02, 1]
        return font(size * factor[min(level, 6)], level <= 2 ? .bold : .semibold)
    }
    static func para(_ size: CGFloat, spacing: CGFloat = 0) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = max(1, size * [0.10, 0.24, 0.45][Prefs.get("lines", 1)])
        p.paragraphSpacing =
            spacing > 0 ? spacing * [0.55, 1, 1.55][Prefs.get("spacing", 1)] : [0, 0, 4][Prefs.get("spacing", 1)]
        p.minimumLineHeight = round(size * 1.54)
        p.lineBreakMode = .byWordWrapping
        return p
    }
}

extension NSRegularExpression {
    convenience init(_ pattern: String) {
        try! self.init(pattern: pattern, options: [])
    }
    func first(_ string: String) -> NSTextCheckingResult? {
        firstMatch(in: string, range: NSRange(location: 0, length: (string as NSString).length))
    }
    func all(_ string: String) -> [NSTextCheckingResult] {
        matches(in: string, range: NSRange(location: 0, length: (string as NSString).length))
    }
}
extension NSRange {
    func shifted(_ n: Int) -> NSRange { NSRange(location: location + n, length: length) }
    var end: Int { NSMaxRange(self) }
}
struct Edit {
    var range: NSRange
    var value: String
    var selection: NSRange
    init(_ range: NSRange, _ value: String, _ selection: NSRange? = nil) {
        self.range = range
        self.value = value
        self.selection = selection ?? NSRange(location: range.location + (value as NSString).length, length: 0)
    }
}
enum Format {
    static let marker = NSRegularExpression(
        #"^(\s*)(?:(\d{1,8})([.)])|([-+*])(?:[ \t]+\[([ xX])\])?|(>+))([ \t]+)(.*)$"#)
    static let prefix = NSRegularExpression(#"^([ \t]*)(?:#{1,6}|[-*+](?:[ \t]+\[[ xX]\])?|\d{1,8}[.)]|>+)[ \t]+"#)
    static let words = NSRegularExpression(
        #"[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]|[\p{Latin}\p{N}][\p{Latin}\p{N}\p{M}_'’-]*|[\p{L}&&[^\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]]+"#
    )
    private static let hiddenWords = NSRegularExpression(
        #"(?m)(?<=\])\((?:[^()\n]|\([^()\n]*\))*\)|^[ \t]*(?:[-*+][ \t]+\[[xX ]\]|\d+[.)])(?=[ \t]+)"#)
    static func bodyCount(_ text: String) -> Int {
        if !text.contains("]") && !text.contains(". ") && !text.contains(") ") { return count(text) }
        let prose = hiddenWords.stringByReplacingMatches(
            in: text, range: NSRange(location: 0, length: text.utf16.count), withTemplate: "")
        return count(prose)
    }
    static func count(_ text: String) -> Int {
        words.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }
    static func newline(_ text: NSString, _ selection: NSRange) -> Edit? {
        guard selection.length == 0 else { return nil }
        let line = text.lineRange(for: selection)
        let before = text.substring(
            with: NSRange(location: line.location, length: selection.location - line.location))
        guard let m = marker.first(before) else { return nil }
        func part(_ i: Int) -> String {
            m.range(at: i).location == NSNotFound ? "" : (before as NSString).substring(with: m.range(at: i))
        }
        if part(8).trimmingCharacters(in: .whitespaces).isEmpty
            && text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
                == before.trimmingCharacters(in: .whitespacesAndNewlines)
        {
            return Edit(NSRange(location: line.location, length: selection.location - line.location), "")
        }
        var next = part(1)
        if let n = Int(part(2)) {
            next += "\(n+1)" + part(3)
        } else if part(4) != "" {
            next += part(4) + (part(5).isEmpty ? "" : " [ ]")
        } else {
            next += part(6)
        }
        return Edit(selection, "\n" + next + " ")
    }
    static func command(_ tag: String, _ text: NSString, _ sel: NSRange) -> Edit? {
        let chosen = text.substring(with: sel)
        func wrap(_ start: String, _ end: String, _ placeholder: String) -> Edit {
            let a = (start as NSString).length
            let b = (end as NSString).length
            if tag != "code", let remove = FormatContext(text, selection: sel).removing(tag, in: text, selection: sel) {
                return remove
            }
            // A single "*" next to "**" adds emphasis. It is not an italic pair to strip.
            let nextToStrong =
                tag == "italic" && sel.location >= 2 && sel.end + 2 <= text.length
                && text.substring(with: NSRange(location: sel.location - 2, length: 2)) == "**"
                && text.substring(with: NSRange(location: sel.end, length: 2)) == "**"
            if !nextToStrong, sel.location >= a, sel.end + b <= text.length,
                text.substring(with: NSRange(location: sel.location - a, length: a)) == start,
                text.substring(with: NSRange(location: sel.end, length: b)) == end
            {
                return Edit(NSRange(location: sel.location - a, length: a + sel.length + b), chosen, sel.shifted(-a))
            }
            let part = chosen.isEmpty ? placeholder : chosen
            return Edit(
                sel, start + part + end, NSRange(location: sel.location + a, length: (part as NSString).length))
        }
        switch tag {
        case "bold": return wrap("**", "**", "粗体")
        case "italic": return wrap("*", "*", "斜体")
        case "strike": return wrap("~~", "~~", "删除线")
        case "inline": return wrap("`", "`", "代码")
        case "link":
            let label = chosen.isEmpty ? "链接" : chosen
            return Edit(
                sel, "[\(label)](https://)",
                NSRange(location: sel.location + (label as NSString).length + 3, length: 8))
        case "code":
            if let block = Syntax.fencedRanges(text, at: sel.location), sel.end <= block.outer.end {
                var body = block.content
                if body.length > 0 && text.character(at: body.end - 1) == 10 { body.length -= 1 }
                let start = min(body.length, max(0, sel.location - body.location))
                let end = min(body.length, max(start, sel.end - body.location))
                return Edit(
                    block.outer, text.substring(with: body),
                    NSRange(location: block.outer.location + start, length: end - start))
            }
            let pad = sel.location > 0 && text.character(at: sel.location - 1) != 10 ? "\n" : ""
            let suffix = sel.end < text.length && text.character(at: sel.end) != 10 ? "\n" : ""
            return wrap(pad + "```\n", "\n```" + suffix, "代码")
        case "rule":
            let insertion = NSRange(location: sel.end, length: 0)
            let gap = sel.end > 0 && text.character(at: sel.end - 1) != 10 ? "\n\n" : ""
            return Edit(insertion, gap + "---\n\n")
        case "table":
            let pad = sel.location > 0 && text.character(at: sel.location - 1) != 10 ? "\n\n" : ""
            return Edit(
                sel, pad + "| 项目 | 内容 |\n| --- | --- |\n| 示例 | 说明 |\n\n",
                NSRange(location: sel.location + pad.count + 2, length: 2))
        default: break
        }
        let map = [
            "body": "", "h1": "# ", "h2": "## ", "h3": "### ", "h4": "#### ", "h5": "##### ", "h6": "###### ",
            "ul": "- ", "ol": "1. ", "task": "- [ ] ", "quote": "> ",
        ]
        guard let mark = map[tag] else { return nil }
        var range = text.lineRange(for: sel)
        if range.length > 0 && text.character(at: range.end - 1) == 10 { range.length -= 1 }
        let lines = text.substring(with: range).components(separatedBy: "\n")
        let toggle =
            !mark.isEmpty
            && lines.allSatisfy { line in
                if tag == "ol", let match = marker.first(line) { return match.range(at: 2).location != NSNotFound }
                return line.trimmingCharacters(in: .whitespaces).hasPrefix(mark)
            }
        let values = lines.enumerated().map { index, line -> String in
            if tag == "task", let m = marker.first(line), m.range(at: 5).location != NSNotFound,
                !toggle
            {
                return line
            }
            let p = prefix.first(line)
            let insert = toggle ? "" : (tag == "ol" ? "\(index+1). " : mark)
            let start =
                (line as NSString).length
                - (line.drop(while: { $0 == " " || $0 == "\t" }).description as NSString).length
            let indent = (line as NSString).substring(to: start)
            let content = (line as NSString).substring(from: p?.range.end ?? start)
            return indent + insert + content
        }
        let result = values.joined(separator: "\n")
        let length = (result as NSString).length
        // A subsequent inline command must not wrap the newly added heading or list prefix.
        if sel.length > 0, lines.count == 1 {
            let contentStart = range.location + (prefix.first(lines[0])?.range.end ?? 0)
            let lower = min(range.end, max(contentStart, sel.location))
            let upper = min(range.end, max(lower, sel.end))
            let offset = min(length, max(0, lower - range.location + length - range.length))
            return Edit(
                range, result, NSRange(location: range.location + offset, length: min(length - offset, upper - lower)))
        }
        let cursor = min(range.location + length, max(range.location, sel.location + length - range.length))
        return Edit(
            range, result,
            sel.length > 0 ? NSRange(location: range.location, length: length) : NSRange(location: cursor, length: 0))
    }
}
