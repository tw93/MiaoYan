import CoreText
import Foundation

/// Makes an exported PDF's Chinese copy and search as the ideographs the
/// page shows. PingFang, Hiragino and other CJK fonts draw a Kangxi radical
/// (U+2F00 ⼀) and its ideograph (U+4E00 一) with one glyph, and the PDF
/// writer in CoreGraphics names each glyph by the lower code point, so
/// 一, 用, 页 and 长 in an exported note copied and searched as ⼀, ⽤, ⻚ and
/// ⻓ (2026-12-01). Each font's text map (its `/ToUnicode` CMap) is read,
/// a radical it names is replaced by the ideograph the same font draws
/// with that glyph, and the maps are written back as an incremental update
/// at the end of the file, so not one byte of the page changes. The Mac app
/// and the iPhone and iPad app in MiaoYan-Pro both compile this file.
enum PdfTextRepair {
    private static let toUnicodeToken = Data("/ToUnicode".utf8)
    private static let startXrefToken = Data("startxref".utf8)

    static func repair(_ data: Data) -> Data {
        guard data.range(of: toUnicodeToken) != nil else { return data }
        guard let xrefInfo = parseXrefAndTrailer(in: data) else { return data }
        var replaced: [(number: Int, stream: Data)] = []
        var done = Set<Int>()
        var searchStart = data.startIndex
        while searchStart < data.endIndex,
            let tokenRange = data.range(of: toUnicodeToken, in: searchStart..<data.endIndex)
        {
            searchStart = tokenRange.upperBound
            let winStart = max(0, tokenRange.lowerBound - 4096)
            let winEnd = min(data.count, tokenRange.upperBound + 4096)
            guard let window = String(data: data.subdata(in: winStart..<winEnd), encoding: .isoLatin1) else { continue }
            let winNS = window as NSString
            let localOffset = tokenRange.lowerBound - winStart
            let tailRange = NSRange(location: localOffset, length: winNS.length - localOffset)
            guard let refRegex = try? NSRegularExpression(pattern: #"^/ToUnicode\s+(\d+)\s+0\s+R"#),
                let refMatch = refRegex.firstMatch(in: window, options: .anchored, range: tailRange),
                let number = Int(winNS.substring(with: refMatch.range(at: 1))),
                done.insert(number).inserted,
                let streamBytes = stream(number, in: data, objects: xrefInfo.objects),
                let cmap = String(data: streamBytes, encoding: .isoLatin1)
            else { continue }
            let font = baseFont(around: localOffset, in: winNS)
            guard let fixed = rewrite(cmap, using: { ideograph(for: $0, font: font) }),
                let encoded = fixed.data(using: .isoLatin1)
            else { continue }
            replaced.append((number, encoded))
        }
        guard !replaced.isEmpty, let appended = update(replaced, after: data, xrefInfo: xrefInfo) else { return data }
        return data + appended
    }

    // MARK: - The CMap

    /// The CMap with every radical target swapped, or nil when it names
    /// none. A range whose targets run through a radical is written out
    /// as the array form, one target per code.
    static func rewrite(_ cmap: String, using lookup: (UInt32) -> UInt32?) -> String? {
        var changed = false
        func swap(_ hex: String) -> String {
            guard hex.count == 4, let value = UInt32(hex, radix: 16), let to = lookup(value) else { return hex }
            changed = true
            return String(format: "%04x", to)
        }
        let source = cmap as NSString
        var output = ""
        var cursor = 0
        for section in matches(#"begin(bfchar|bfrange)(.*?)end\1"#, in: cmap, options: .dotMatchesLineSeparators) {
            let body = section.range(at: 2)
            output += source.substring(with: NSRange(location: cursor, length: body.location - cursor))
            let content = source.substring(with: body)
            output += source.substring(with: section.range(at: 1)) == "bfchar" ? chars(content, swap) : ranges(content, swap, lookup)
            cursor = body.location + body.length
        }
        output += source.substring(from: cursor)
        return changed ? output : nil
    }

    private static func chars(_ content: String, _ swap: (String) -> String) -> String {
        replace(#"(<[0-9A-Fa-f]+>\s*)<([0-9A-Fa-f]+)>"#, in: content) { groups in "\(groups[1])<\(swap(groups[2]))>" }
    }

    private static func ranges(_ content: String, _ swap: (String) -> String, _ lookup: (UInt32) -> UInt32?) -> String {
        let pattern = #"<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*(?:<([0-9A-Fa-f]+)>|\[([^\]]*)\])"#
        return replace(pattern, in: content) { groups in
            let (low, high) = (groups[1], groups[2])
            if !groups[4].isEmpty || groups[3].isEmpty {
                let list = replace(#"<([0-9A-Fa-f]+)>"#, in: groups[4]) { "<\(swap($0[1]))>" }
                return "<\(low)><\(high)>[\(list)]"
            }
            let target = groups[3]
            guard let first = UInt32(low, radix: 16), let last = UInt32(high, radix: 16),
                first <= 0xFFFF, last <= 0xFFFF, last >= first,
                target.count == 4, let start = UInt32(target, radix: 16),
                UInt64(start) + UInt64(last - first) <= 0xFFFF
            else { return "<\(low)><\(high)><\(target)>" }
            if first == last { return "<\(low)><\(high)><\(swap(target))>" }
            let values = (0...(last - first)).map { start + $0 }
            guard values.contains(where: { lookup($0) != nil }) else { return "<\(low)><\(high)><\(target)>" }
            let list = values.map { "<\(swap(String(format: "%04x", $0)))>" }.joined(separator: " ")
            return "<\(low)><\(high)>[\(list)]"
        }
    }

    // MARK: - Radicals and the fonts that draw them

    private static let radicals: [ClosedRange<UInt32>] = [0x2E80...0x2EFF, 0x2F00...0x2FDF, 0x31C0...0x31EF]

    /// The ideograph `font` draws with the glyph of `value`, when `value` is
    /// a radical or a stroke. The font's own map decides, since fonts differ
    /// (Hiragino's ⿊ is 黒, PingFang's 黑), and a radical it draws with its
    /// own glyph is already named right; only a font that cannot be found
    /// falls back on PingFang SC, the system's Chinese face, then on
    /// Unicode's compatibility mapping, which covers the Kangxi block only.
    static func ideograph(for value: UInt32, font name: String?) -> UInt32? {
        guard radicals.contains(where: { $0.contains(value) }) else { return nil }
        if let name, let map = shared(in: name) { return map[value] }
        if let found = shared(in: "PingFangSC-Regular")?[value] { return found }
        guard (0x2F00...0x2FD5).contains(value), let scalar = Unicode.Scalar(value) else { return nil }
        let folded = String(scalar).precomposedStringWithCompatibilityMapping.unicodeScalars
        return folded.count == 1 ? folded.first.map(\.value) : nil
    }

    /// Each font's map is read once; exports run off the main thread too.
    private final class Maps: @unchecked Sendable {
        let lock = NSLock()
        var byFont: [String: [UInt32: UInt32]?] = [:]
    }
    private static let maps = Maps()

    /// Radical to ideograph, for each radical `name` draws with an
    /// ideograph's glyph; nil when the font cannot be found.
    private static func shared(in name: String) -> [UInt32: UInt32]? {
        maps.lock.lock()
        defer { maps.lock.unlock() }
        if let known = maps.byFont[name] { return known }
        guard let font = font(named: name) else {
            maps.byFont[name] = .some(nil)
            return nil
        }
        var result: [UInt32: UInt32] = [:]
        var byGlyph: [CGGlyph: UInt32] = [:]
        for block in [0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF] as [ClosedRange<UInt32>] {
            for value in block {
                var unit = [UniChar(value)]
                var glyph: [CGGlyph] = [0]
                if CTFontGetGlyphsForCharacters(font, &unit, &glyph, 1), glyph[0] != 0, byGlyph[glyph[0]] == nil {
                    byGlyph[glyph[0]] = value
                }
            }
        }
        for block in radicals {
            for value in block {
                var unit = [UniChar(value)]
                var glyph: [CGGlyph] = [0]
                if CTFontGetGlyphsForCharacters(font, &unit, &glyph, 1), glyph[0] != 0, let ideograph = byGlyph[glyph[0]] {
                    result[value] = ideograph
                }
            }
        }
        maps.byFont[name] = result
        return result
    }

    /// The font a PDF names, without its subset tag (`AAAAAC+`). The system
    /// UI's private names, which CoreText will not open by name, stand for
    /// the public face they share a file with: `.PingFangUITextSC-Bold` for
    /// PingFang in the same region (every weight maps the same characters),
    /// `.HiraKakuInterface-W4` for Hiragino Sans and
    /// `.HiraginoSansGBInterface-W3` for Hiragino Sans GB at that weight.
    private static func font(named base: String) -> CTFont? {
        var name = base
        if let plus = name.firstIndex(of: "+"), name.distance(from: name.startIndex, to: plus) == 6 {
            name = String(name[name.index(after: plus)...])
        }
        if name.hasPrefix(".") {
            if let region = matches(#"^\.PingFangUI(?:Text|Display)?([A-Z]{2})"#, in: name).first {
                name = "PingFang\((name as NSString).substring(with: region.range(at: 1)))-Regular"
            } else if let face = matches(#"^\.(HiraKaku|HiraginoSansGB)Interface-(W\d)$"#, in: name).first {
                let family = (name as NSString).substring(with: face.range(at: 1)) == "HiraKaku" ? "HiraginoSans" : "HiraginoSansGB"
                name = "\(family)-\((name as NSString).substring(with: face.range(at: 2)))"
            } else {
                return nil
            }
        }
        let font = CTFontCreateWithName(name as CFString, 12, nil)
        return CTFontCopyPostScriptName(font) as String == name ? font : nil
    }

    // MARK: - Reading the PDF

    /// The `/BaseFont` of the dictionary holding a `/ToUnicode` reference.
    private static func baseFont(around location: Int, in text: NSString) -> String? {
        let before = text.range(of: " obj", options: .backwards, range: NSRange(location: 0, length: location))
        let after = text.range(of: "endobj", range: NSRange(location: location, length: text.length - location))
        guard before.location != NSNotFound, after.location != NSNotFound else { return nil }
        let object = text.substring(with: NSRange(location: before.location, length: after.location - before.location))
        guard let found = matches(#"/BaseFont\s*/([^\s/<>\[\]()]+)"#, in: object).first else { return nil }
        return (object as NSString).substring(with: found.range(at: 1))
    }

    private struct XrefInfo {
        let objects: [Int: Int]
        let previousXref: Int
        let trailerBody: String
    }

    /// Reads only the PDF's cross-reference table and trailer slice rather than
    /// converting the entire binary PDF (images, fonts) into Strings.
    private static func parseXrefAndTrailer(in data: Data) -> XrefInfo? {
        let tailStart = max(0, data.count - 65_536)
        guard let startToken = data.range(of: startXrefToken, options: .backwards, in: tailStart..<data.count),
            let tailText = String(data: data.subdata(in: startToken.lowerBound..<data.count), encoding: .isoLatin1),
            let startMatch = matches(#"startxref\s+(\d+)"#, in: tailText).last,
            let tableOffset = Int((tailText as NSString).substring(with: startMatch.range(at: 1))),
            tableOffset >= 0, tableOffset < data.count
        else { return nil }
        guard let xrefSlice = String(data: data.subdata(in: tableOffset..<data.count), encoding: .isoLatin1) else {
            return nil
        }
        let text = xrefSlice as NSString
        guard text.length >= 4, text.substring(with: NSRange(location: 0, length: 4)) == "xref" else { return nil }
        let trailerPos = text.range(of: "trailer")
        guard trailerPos.location != NSNotFound else { return nil }
        let lines = text.substring(with: NSRange(location: 4, length: trailerPos.location - 4))
            .components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var result: [Int: Int] = [:]
        var number = 0
        for line in lines {
            let parts = line.split(separator: " ")
            if parts.count == 2, let first = Int(parts[0]) {
                number = first
            } else if parts.count == 3, let offset = Int(parts[0]) {
                if parts[2] == "n" { result[number] = offset }
                number += 1
            }
        }
        guard let trailerMatch = matches(#"trailer\s*<<(.*?)>>\s*startxref"#, in: xrefSlice, options: .dotMatchesLineSeparators).last else {
            return nil
        }
        return XrefInfo(
            objects: result,
            previousXref: tableOffset,
            trailerBody: text.substring(with: trailerMatch.range(at: 1)))
    }

    /// Object `number`'s dictionary and where its stream starts, read at
    /// the object's own offset.
    private static func header(_ number: Int, in data: Data, objects: [Int: Int]) -> (dictionary: String, body: Int)? {
        guard let offset = objects[number], offset >= 0, offset < data.count else { return nil }
        let sliceEnd = min(data.count, offset + 8192)
        guard let slice = String(data: data.subdata(in: offset..<sliceEnd), encoding: .isoLatin1) else { return nil }
        let sliceNS = slice as NSString
        let pattern = #"\#(number)\s+0\s+obj\s*<<(.*?)>>\s*(stream\r?\n)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .dotMatchesLineSeparators),
            let found = regex.firstMatch(
                in: slice, options: .anchored, range: NSRange(location: 0, length: sliceNS.length))
        else { return nil }
        return (sliceNS.substring(with: found.range(at: 1)), offset + found.range.location + found.range.length)
    }

    /// Object `number`'s stream, inflated when it is Flate encoded.
    private static func stream(_ number: Int, in data: Data, objects: [Int: Int]) -> Data? {
        guard let (dictionary, start) = header(number, in: data, objects: objects),
            let lengthMatch = matches(#"/Length\s+(\d+)(\s+0\s+R)?"#, in: dictionary).first,
            var length = Int((dictionary as NSString).substring(with: lengthMatch.range(at: 1)))
        else { return nil }
        if lengthMatch.range(at: 2).location != NSNotFound {
            guard let offset = objects[length], offset >= 0, offset < data.count,
                let line = String(data: data.subdata(in: offset..<min(data.count, offset + 64)), encoding: .isoLatin1),
                let found = matches(#"^\d+\s+0\s+obj\s*(\d+)"#, in: line).first,
                let value = Int((line as NSString).substring(with: found.range(at: 1)))
            else { return nil }
            length = value
        }
        guard length > 0, start >= 0, start + length <= data.count else { return nil }
        let raw = data.subdata(in: start..<(start + length))
        guard dictionary.contains("/Filter") else { return raw }
        guard dictionary.contains("/FlateDecode"), !dictionary.contains("/DecodeParms"), raw.count > 2 else { return nil }
        // Flate streams carry zlib's two-byte header, which the raw
        // inflater does not read.
        guard let inflated = try? (raw.dropFirst(2) as NSData).decompressed(using: .zlib) else { return nil }
        return inflated as Data
    }

    /// The new maps, under their own object numbers, with a cross-reference
    /// section and a trailer that point back to the file's own.
    private static func update(_ objects: [(number: Int, stream: Data)], after data: Data, xrefInfo: XrefInfo) -> Data? {
        let old = xrefInfo.trailerBody
        guard let size = matches(#"/Size\s+(\d+)"#, in: old).first, let root = matches(#"/Root\s+\d+\s+\d+\s+R"#, in: old).first else { return nil }
        let oldTrailer = old as NSString
        var keys = [oldTrailer.substring(with: size.range), oldTrailer.substring(with: root.range)]
        for key in [#"/Info\s+\d+\s+\d+\s+R"#, #"/ID\s*\[[^\]]*\]"#] {
            if let found = matches(key, in: old).first { keys.append(oldTrailer.substring(with: found.range)) }
        }
        keys.append("/Prev \(xrefInfo.previousXref)")

        let lastByte = data.last
        var output = Data(lastByte == 0x0A || lastByte == 0x0D ? [] : [0x0A])
        var offsets: [(Int, Int)] = []
        for object in objects.sorted(by: { $0.number < $1.number }) {
            offsets.append((object.number, data.count + output.count))
            output += Data("\(object.number) 0 obj\n<< /Length \(object.stream.count) >>\nstream\n".utf8)
            output += object.stream
            output += Data("\nendstream\nendobj\n".utf8)
        }
        let table = data.count + output.count
        var xref = "xref\n0 1\n0000000000 65535 f \n"
        for (number, offset) in offsets {
            xref += "\(number) 1\n" + String(format: "%010d 00000 n \n", offset)
        }
        xref += "trailer\n<< \(keys.joined(separator: " ")) >>\nstartxref\n\(table)\n%%EOF\n"
        output += Data(xref.utf8)
        return output
    }

    // MARK: - Helpers

    private static func matches(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) -> [NSTextCheckingResult] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        return regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    /// `text` with each match replaced by `make(groups)`; an unmatched group is "".
    private static func replace(_ pattern: String, in text: String, _ make: ([String]) -> String) -> String {
        let source = text as NSString
        var output = ""
        var cursor = 0
        for match in matches(pattern, in: text) {
            output += source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let groups = (0..<match.numberOfRanges).map { index -> String in
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }
            output += make(groups)
            cursor = match.range.location + match.range.length
        }
        return output + source.substring(from: cursor)
    }
}
