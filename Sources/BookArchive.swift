import Foundation
import zlib

// Read only the requested parts of a document. ZIP paths never become filesystem paths.
struct BookArchive {
    private struct Entry {
        let offset: Int, packed: Int, length: Int, method: Int, crc: UInt32
    }
    private var index = [String: Entry]()
    private let bytes: Data
    private let bad = ZYError("文件包不完整、已加密或使用了不支持的压缩格式。")
    static let limit = 48 * 1024 * 1024
    init(_ data: Data) throws {
        bytes = data
        guard data.count >= 22 else { throw bad }
        func number(_ i: Int, _ length: Int = 2) -> Int {
            var out = 0
            for k in 0..<length { out |= Int(data[i + k]) << (k * 8) }
            return out
        }
        guard let e = baseEnd(data) else { throw bad }
        var pos = number(e + 16, 4)
        for _ in 0..<number(e + 10) {
            guard pos + 46 <= e, number(pos, 4) == 0x0201_4b50 else { throw bad }
            let count = number(pos + 28)
            let first = pos + 46
            let next = first + count + number(pos + 30) + number(pos + 32)
            guard next <= e else { throw bad }
            let name = String(decoding: data[first..<(first + count)], as: UTF8.self)
            let local = number(pos + 42, 4)
            guard local + 30 <= e, number(local, 4) == 0x0403_4b50 else { throw bad }
            if number(pos + 8) & 1 == 0 {
                index[name] = Entry(
                    offset: local + 30 + number(local + 26) + number(local + 28), packed: number(pos + 20, 4),
                    length: number(pos + 24, 4), method: number(pos + 10), crc: UInt32(number(pos + 16, 4)))
            }
            pos = next
        }
    }
    private func baseEnd(_ data: Data) -> Int? {
        for i in stride(from: data.count - 22, through: max(0, data.count - 65557), by: -1) {
            if data[i] == 80 && data[i + 1] == 75 && data[i + 2] == 5 && data[i + 3] == 6 { return i }
        }
        return nil
    }
    func get(_ key: String) throws -> Data {
        guard let e = index[key], e.length <= Self.limit, e.packed <= Self.limit, e.offset + e.packed <= bytes.count
        else { throw bad }
        var contents = bytes.subdata(in: e.offset..<(e.offset + e.packed))
        if e.method == 8 {
            var stream = z_stream()
            guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                throw bad
            }
            defer { inflateEnd(&stream) }
            var result = Data(count: max(1, e.length))
            let status = contents.withUnsafeMutableBytes { raw -> Int32 in
                result.withUnsafeMutableBytes { out -> Int32 in
                    stream.next_in = raw.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_in = uInt(raw.count)
                    stream.next_out = out.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(out.count)
                    return inflate(&stream, Z_FINISH)
                }
            }
            guard status == Z_STREAM_END && stream.total_out == e.length else { throw bad }
            contents = result.prefix(e.length)
        } else if e.method != 0 {
            throw bad
        }
        guard contents.count == e.length, Self.checksum(contents) == e.crc else { throw bad }
        return contents
    }
    private static func checksum(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { UInt32(crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count))) }
    }
    // The first archive member must stay uncompressed for EPUB and OpenDocument.
    static func pack(_ files: [(String, String)]) throws -> Data {
        try bundle(files.map { ($0.0, Data($0.1.utf8)) })
    }
    static func bundle(_ files: [(String, Data)]) throws -> Data {
        var data = Data()
        var directory = Data()
        for (path, body) in files {
            let name = Data(path.utf8)
            guard body.count <= limit, body.count + data.count < limit * 3, name.count < 65535, files.count < 65535
            else { throw ZYError("文档过大，无法生成文件包。") }
            var header = Data()
            header.short(20)
            header.short(0x0800)
            header.short(0)
            header.short(0)
            header.short(0x5021)
            header.integer(Int(checksum(body)))
            header.integer(body.count)
            header.integer(body.count)
            header.short(name.count)
            header.short(0)
            directory.integer(0x0201_4b50)
            directory.short(20)
            directory.append(header)
            directory.short(0)
            directory.short(0)
            directory.short(0)
            directory.integer(0)
            directory.integer(data.count)
            directory.append(name)
            data.integer(0x0403_4b50)
            data.append(header)
            data.append(name)
            data.append(body)
        }
        let offset = data.count
        data.append(directory)
        data.integer(0x0605_4b50)
        data.short(0)
        data.short(0)
        data.short(files.count)
        data.short(files.count)
        data.integer(directory.count)
        data.integer(offset)
        data.short(0)
        return data
    }
}
extension Data {
    fileprivate mutating func short(_ value: Int) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
    }
    fileprivate mutating func integer(_ value: Int) {
        short(value)
        short(value >> 16)
    }
}
extension String {
    var xml: String {
        String(unicodeScalars.filter { $0.value >= 32 || [9, 10, 13].contains($0.value) }).replacingOccurrences(
            of: "&", with: "&amp;"
        ).replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&apos;")
    }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    func replacingRE(_ pattern: String, _ text: String) -> String {
        NSRegularExpression(pattern).stringByReplacingMatches(
            in: self, range: NSRange(location: 0, length: utf16.count), withTemplate: text)
    }
}
extension XMLElement {
    var tag: String { (localName ?? name ?? "").lowercased() }
    var elements: [XMLElement] { (children ?? []).compactMap { $0 as? XMLElement } }
    func child(_ key: String) -> XMLElement? { elements.first { $0.tag == key } }
    func prop(_ key: String) -> String? {
        attributes?.first { ($0.localName ?? $0.name ?? "").lowercased() == key }?.stringValue
    }
    func nested(_ key: String) -> [XMLElement] {
        if tag == key { return [self] }
        return elements.flatMap { $0.nested(key) }
    }
    static func read(_ data: Data, html: Bool = false) throws -> XMLElement {
        guard data.count <= BookArchive.limit else { throw ZYError("单份内容过大，无法导入。") }
        if String(decoding: data.prefix(65536), as: UTF8.self).range(of: "<!ENTITY", options: .caseInsensitive) != nil
        {
            throw ZYError("不支持包含自定义实体的 XML 文档。")
        }
        var options: XMLNode.Options = [.nodeLoadExternalEntitiesNever, .nodePreserveWhitespace]
        if html { options.insert(.documentTidyHTML) }
        let document: XMLDocument
        if html, let source = String(data: data, encoding: .utf8) {
            document = try XMLDocument(xmlString: source, options: options)
        } else {
            document = try XMLDocument(data: data, options: options)
        }
        guard let element = document.rootElement() else { throw ZYError("无法解析文档结构。") }
        return element
    }
}
