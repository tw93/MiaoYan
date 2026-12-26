import AppKit
import PDFKit

/// The PDF export's last step: the printed pages are drawn again into a
/// new PDF by CoreGraphics, which adds the page numbers as text in the page,
/// the headings as bookmarks, the document's title, and keeps every link,
/// turning an in-page link into a jump within the PDF.
///
/// Until 2026-12-01 PDFKit did this. Its page numbers were FreeText
/// annotations, whose generated appearance embedded a font stream with no
/// `/Length` (poppler, and so `pdftoppm` and many web viewers, reported a
/// broken file on every page), which Preview let a reader drag or delete;
/// PDFKit wrote no outline at all, so the headings never became bookmarks;
/// and an in-page link still pointed at the temporary HTML file the page
/// was printed from. `drawPDFPage` keeps each page's text as text and its
/// pictures as they were. Last, `PdfTextRepair` makes the Chinese copy as
/// the ideographs it shows, not the radicals that share their glyphs.
enum PdfFinisher {
    /// `finish` off the main thread: a 150 MB PDF takes about 1.5s.
    static func finishInBackground(
        pdfData: Data, title: String, marks: MPreviewView.HeadingExtractResult, page: URL?, pageNumbers: Bool
    ) async -> Data {
        await Task.detached(priority: .userInitiated) {
            finish(pdfData: pdfData, title: title, marks: marks, page: page, pageNumbers: pageNumbers)
        }.value
    }

    /// `page` is the address the PDF was printed from: a link back to it is
    /// an in-page link.
    static func finish(pdfData: Data, title: String, marks: MPreviewView.HeadingExtractResult, page: URL?, pageNumbers: Bool) -> Data {
        guard let provider = CGDataProvider(data: pdfData as CFData), let source = CGPDFDocument(provider),
            source.numberOfPages > 0, let reader = PDFDocument(data: pdfData)
        else { return pdfData }
        let pageCount = source.numberOfPages

        let headings = locate(marks.items.map { (text: $0.text, y: $0.y) }, totalHeight: marks.totalHeight, in: reader)
        // A link to a heading lands where the heading did; any other target
        // (a footnote, an element with an id) is looked for on its own.
        var anchorPlaces: [String: Place] = [:]
        var others: [MPreviewView.PdfAnchor] = []
        for anchor in marks.anchors {
            if let at = marks.items.firstIndex(where: { abs($0.y - anchor.y) < 1 && $0.text.hasPrefix(anchor.text) }) {
                anchorPlaces[anchor.id] = headings[at]
            } else {
                others.append(anchor)
            }
        }
        let found = locate(
            others.map { (text: $0.text, y: $0.y) }, totalHeight: marks.totalHeight, in: reader, headings: false,
            known: zip(marks.items, headings).map { (y: $0.y, place: $1) })
        for (anchor, place) in zip(others, found) { anchorPlaces[anchor.id] = place }
        // Every named place in the PDF: headings, the targets of in-page
        // links, and the pages a link already in the PDF jumps to.
        var names: [String: Place] = [:]
        for (number, place) in headings.enumerated() { names[headingName(number)] = place }
        for (id, place) in anchorPlaces { names[anchorName(id)] = place }
        let links = (0..<pageCount).map { pageLinks(on: reader.page(at: $0), in: reader, printedFrom: page, names: &names) }

        let output = NSMutableData()
        var box = source.page(at: 1)?.getBoxRect(.mediaBox) ?? .zero
        let info: [CFString: Any] = [kCGPDFContextTitle: title, kCGPDFContextCreator: "MiaoYan"]
        guard let consumer = CGDataConsumer(data: output), let context = CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary)
        else { return pdfData }

        for index in 0..<pageCount {
            guard let page = source.page(at: index + 1) else { continue }
            var media = page.getBoxRect(.mediaBox)
            let boxData = NSData(bytes: &media, length: MemoryLayout<CGRect>.size)
            context.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
            context.saveGState()
            context.drawPDFPage(page)
            context.restoreGState()
            for (name, place) in names where place.page == index {
                context.addDestination(name as CFString, at: CGPoint(x: media.minX, y: place.y))
            }
            for link in links[index] {
                switch link.target {
                case .url(let url): context.setURL(url as CFURL, for: link.bounds)
                case .name(let name): context.setDestination(name as CFString, for: link.bounds)
                }
            }
            if pageNumbers { drawPageNumber(index + 1, of: pageCount, in: media, on: context) }
            context.endPDFPage()
        }
        if let outline = outline(marks.items, places: headings) {
            CGPDFContextSetOutline(context, outline as CFDictionary)
        }
        context.closePDF()
        return output.length > 0 ? PdfTextRepair.repair(output as Data) : pdfData
    }

    /// Where a heading or a link's target is: a page index and the height
    /// of its top edge in that page's space.
    struct Place: Equatable {
        let page: Int
        let y: CGFloat
    }

    private static func headingName(_ number: Int) -> String { "miaoyan-heading-\(number)" }
    private static func anchorName(_ id: String) -> String { "miaoyan-anchor-\(id)" }

    private enum Target {
        case url(URL)
        case name(String)
    }

    /// The page's links, each with where it leads in the new PDF. WebKit
    /// prints `href="#id"` as the printed HTML file plus the fragment: it
    /// leads to that id's place in this PDF, or it is left out, since the
    /// file is gone once the export ends. A link to one of the note's own
    /// files is left out too: only MiaoYan answers that address, and only
    /// while the note is open.
    private static func pageLinks(
        on page: PDFPage?, in reader: PDFDocument, printedFrom source: URL?, names: inout [String: Place]
    ) -> [(bounds: CGRect, target: Target)] {
        guard let page else { return [] }
        let pageIndex = reader.index(for: page)
        var result: [(bounds: CGRect, target: Target)] = []
        for (number, link) in page.annotations.enumerated() where link.type == "Link" {
            if let url = link.url {
                if isAttachmentLink(url) { continue }
                if isLink(url, backTo: source) {
                    let id = url.fragment?.removingPercentEncoding ?? ""
                    if names[anchorName(id)] != nil { result.append((link.bounds, .name(anchorName(id)))) }
                } else {
                    result.append((link.bounds, .url(url)))
                }
            } else if let destination = link.destination, let target = destination.page {
                let name = "miaoyan-jump-\(pageIndex)-\(number)"
                names[name] = Place(page: reader.index(for: target), y: destination.point.y)
                result.append((link.bounds, .name(name)))
            }
        }
        return result
    }

    /// A link back to the file the PDF was printed from, which WebKit
    /// writes for `href="#id"`; a link to another local file, `other.md#x`,
    /// keeps its own address.
    static func isLink(_ url: URL, backTo source: URL?) -> Bool {
        guard let source, url.isFileURL, source.isFileURL else { return false }
        return url.standardizedFileURL.resolvingSymlinksInPath().path == source.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// The preview writes `/files/report.pdf` as `miaoyan://attachment/…`.
    static func isAttachmentLink(_ url: URL) -> Bool {
        url.scheme == AppDelegate.HandledSchemes.miaoyan.rawValue && url.host == AppDelegate.MiaoYanRoutes.attachment.rawValue
    }

    /// The page number at the foot of the page, centred, as real text.
    private static func drawPageNumber(_ number: Int, of count: Int, in media: CGRect, on context: CGContext) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 8.5, weight: .regular),
            .foregroundColor: NSColor(calibratedWhite: 0.48, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(number) / \(count)", attributes: attributes))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.saveGState()
        context.textMatrix = .identity
        // 20.2pt up puts the digits' foot where the old annotation drew it.
        context.textPosition = CGPoint(x: media.midX - width / 2, y: media.minY + 20.2)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    /// The bookmark tree: each heading sits under the nearest heading of a
    /// higher level before it.
    private static func outline(_ headings: [MPreviewView.PdfHeading], places: [Place]) -> [String: Any]? {
        guard !headings.isEmpty, headings.count == places.count else { return nil }
        final class Node {
            let level: Int
            var entry: [String: Any]
            var children: [Node] = []
            init(level: Int, entry: [String: Any]) {
                self.level = level
                self.entry = entry
            }
            var dictionary: [String: Any] {
                var result = entry
                if !children.isEmpty { result["Children"] = children.map(\.dictionary) }
                return result
            }
        }
        let root = Node(level: 0, entry: [:])
        var stack = [root]
        for (heading, place) in zip(headings, places) {
            let rect = CGRect(x: 0, y: place.y, width: 0, height: 0)
            let node = Node(
                level: heading.level,
                entry: ["Title": heading.text, "Destination": place.page + 1, "DestinationRect": rect.dictionaryRepresentation])
            while stack.count > 1, let last = stack.last, last.level >= heading.level { stack.removeLast() }
            stack.last?.children.append(node)
            stack.append(node)
        }
        return root.children.isEmpty ? nil : root.dictionary
    }
}

// MARK: - Finding a heading on its page

extension PdfFinisher {
    /// Places each mark (a heading or a link's target, with its offset `y`
    /// in the page that was printed) on its printed page. The offset alone
    /// only estimates the page: pictures, tables and blocks kept whole break
    /// pages unevenly, so the estimate runs on from the last mark found, and
    /// each mark's text is looked for in document order on that page and
    /// its neighbours. A heading (`headings`) starts a line, and ends it
    /// when its text is short enough to be matched whole, so `总结` is not
    /// found in `总结与展望` or in a sentence that wraps through it. Among the
    /// matches left, the one whose first letter is tallest wins: the heading
    /// rather than the same words in a paragraph; the first letter alone, so
    /// a match broken over two lines does not count as tall. A mark whose
    /// text is not found is placed between the marks around it that were.
    static func locate(
        _ marks: [(text: String, y: Double)], totalHeight: Double, in reader: PDFDocument, headings: Bool = true,
        known: [(y: Double, place: Place)] = []
    ) -> [Place] {
        let pageCount = reader.pageCount
        guard pageCount > 0, !marks.isEmpty else { return [] }
        let pages = (0..<pageCount).map { reader.page(at: $0) }
        let texts = pages.map { Array(($0?.string ?? "").utf16) }
        let heights = pages.map { $0?.bounds(for: .mediaBox).height ?? 842 }
        let tops = pages.map { $0?.bounds(for: .mediaBox).maxY ?? 842 }
        let pagesPerPoint = totalHeight > 0 ? Double(pageCount) / totalHeight : 0
        // A place as pages from the top of the first: 2.5 is half way down page 3.
        func position(_ place: Place) -> Double {
            Double(place.page) + Double((tops[place.page] - place.y) / max(1, heights[place.page]))
        }
        func place(at position: Double) -> Place {
            let clamped = max(0, min(Double(pageCount) - 0.001, position))
            let page = Int(clamped)
            return Place(page: page, y: tops[page] - CGFloat(clamped - Double(page)) * heights[page])
        }

        let order = marks.indices.sorted { marks[$0].y < marks[$1].y }
        var result = [Place?](repeating: nil, count: marks.count)
        var cursor = (page: 0, offset: 0)
        var last: (y: Double, position: Double)?

        for index in order {
            let mark = marks[index]
            let guess =
                last.map { $0.position + (mark.y - $0.y) * pagesPerPoint }
                ?? (totalHeight > 0 ? max(0, min(1, mark.y / totalHeight)) * Double(pageCount) : 0)
            let estimate = max(0, min(pageCount - 1, Int(guess.rounded(.down))))
            var lower = max(cursor.page, estimate - 1)
            var upper = min(pageCount - 1, max(estimate + 1, cursor.page + 1))
            if lower > upper { (lower, upper) = (cursor.page, min(pageCount - 1, cursor.page + 1)) }

            let wanted = needle(mark.text)
            let whole = wanted.count == fullLength(mark.text)
            var strict: [Candidate] = []
            var loose: [Candidate] = []
            if wanted.count >= 1 {
                for pageIndex in lower...upper {
                    guard let page = pages[pageIndex] else { continue }
                    let units = texts[pageIndex]
                    var from = pageIndex == cursor.page ? cursor.offset : 0
                    while let range = match(wanted, in: units, from: from) {
                        from = range.location + 1
                        let ownLine = headings && startsLine(range, in: units) && (!whole || endsLine(range, in: units))
                        // Single-character headings (e.g. "# 序", "# 一") must stand on their own line
                        // so they do not match the first matching character inside body prose.
                        if wanted.count == 1, !ownLine { continue }
                        // Text is cheap to scan, a selection is not: measure at most 64 of each kind.
                        if ownLine ? strict.count >= 64 : loose.count >= 64 {
                            if ownLine || !headings { break }
                            continue
                        }
                        guard let glyph = page.selection(for: NSRange(location: range.location, length: 1))?.bounds(for: page),
                            !glyph.isEmpty, let bounds = page.selection(for: range)?.bounds(for: page)
                        else { continue }
                        let candidate = Candidate(page: pageIndex, range: range, top: bounds.maxY, size: glyph.height)
                        if ownLine { strict.append(candidate) } else { loose.append(candidate) }
                    }
                }
            }
            let candidates = strict.isEmpty ? loose : strict
            if let tallest = candidates.map(\.size).max(),
                let chosen = candidates.first(where: { $0.size >= tallest * 0.85 })
            {
                let found = Place(page: chosen.page, y: min(tops[chosen.page], chosen.top + 6))
                result[index] = found
                cursor = (chosen.page, chosen.range.location + 1)
                last = (mark.y, position(found))
            }
        }

        // The marks not found go between the found ones around them, by
        // their offsets, or on from the nearest one at the printed scale.
        var anchors = known.map { (y: $0.y, position: position($0.place)) }
        for index in marks.indices { if let found = result[index] { anchors.append((marks[index].y, position(found))) } }
        anchors.sort { $0.y < $1.y }
        for index in marks.indices where result[index] == nil {
            let y = marks[index].y
            let before = anchors.last { $0.y <= y }
            let after = anchors.first { $0.y > y }
            let guess: Double
            switch (before, after) {
            case let (.some(a), .some(b)) where b.y > a.y:
                guess = a.position + (b.position - a.position) * (y - a.y) / (b.y - a.y)
            case let (.some(a), _): guess = a.position + (y - a.y) * pagesPerPoint
            case let (nil, .some(b)): guess = b.position - (b.y - y) * pagesPerPoint
            default: guess = y * pagesPerPoint
            }
            result[index] = place(at: guess)
        }
        return result.map { $0 ?? Place(page: 0, y: tops[0]) }
    }

    private struct Candidate {
        let page: Int
        let range: NSRange
        let top: CGFloat
        let size: CGFloat
    }

    /// Nothing but spaces between the line's start and the match.
    private static func startsLine(_ range: NSRange, in units: [UInt16]) -> Bool {
        var index = range.location - 1
        while index >= 0, units[index] == 0x20 || units[index] == 0x09 || units[index] == 0xA0 || units[index] == 0x3000 { index -= 1 }
        return index < 0 || units[index] == 0x0A || units[index] == 0x0D
    }

    /// Nothing but spaces between the match and the line's end.
    private static func endsLine(_ range: NSRange, in units: [UInt16]) -> Bool {
        var index = range.location + range.length
        while index < units.count, units[index] == 0x20 || units[index] == 0x09 || units[index] == 0xA0 || units[index] == 0x3000 { index += 1 }
        return index >= units.count || units[index] == 0x0A || units[index] == 0x0D
    }

    /// How many letters the mark's first line has, spaces left out.
    private static func fullLength(_ text: String) -> Int {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        return line.utf16.lazy.filter { !isSpace($0) }.count
    }

    /// The first characters of a mark, without spaces, folded as the page
    /// text is.
    private static func needle(_ text: String) -> [UInt16] {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        return Array(line.utf16.lazy.filter { !isSpace($0) }.map(fold).prefix(12))
    }

    /// Where `needle` first appears in `text` at or after `start` (UTF-16
    /// offsets, as `PDFPage.selection(for:)` takes them). Spaces and line
    /// breaks in either are skipped, since a heading wraps and PDF text
    /// puts its own breaks; the radicals PDFKit reads for some of
    /// PingFang's ideographs match the ideograph.
    static func match(_ needle: String, in text: String, from start: Int = 0) -> NSRange? {
        match(Self.needle(needle), in: Array(text.utf16), from: start)
    }

    private static func match(_ wanted: [UInt16], in units: [UInt16], from start: Int) -> NSRange? {
        guard !wanted.isEmpty, start < units.count else { return nil }
        var first = max(0, start)
        while first < units.count {
            if isSpace(units[first]) {
                first += 1
                continue
            }
            var position = first
            var matched = 0
            var last = first
            while matched < wanted.count, position < units.count {
                let unit = units[position]
                if isSpace(unit) {
                    position += 1
                    continue
                }
                guard same(fold(unit), wanted[matched]) else { break }
                matched += 1
                last = position
                position += 1
            }
            if matched == wanted.count { return NSRange(location: first, length: last - first + 1) }
            first += 1
        }
        return nil
    }

    private static let wildcard: UInt16 = 0xFFFF

    private static func isSpace(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x0A || unit == 0x0D || unit == 0x09 || unit == 0xA0 || unit == 0x3000
    }

    /// A Kangxi radical (U+2F00 to U+2FD5) becomes its ideograph through
    /// NFKC; a supplementary radical (U+2E80 to U+2EFF) has no such
    /// mapping, so it matches any ideograph.
    private static func fold(_ unit: UInt16) -> UInt16 {
        if (0x2F00...0x2FD5).contains(unit), let scalar = Unicode.Scalar(unit) {
            let folded = String(scalar).precomposedStringWithCompatibilityMapping.utf16
            return folded.count == 1 ? folded.first ?? unit : unit
        }
        if (0x2E80...0x2EFF).contains(unit) { return wildcard }
        return unit
    }

    private static func same(_ page: UInt16, _ wanted: UInt16) -> Bool {
        if page == wanted { return true }
        if page == wildcard { return (0x3400...0x9FFF).contains(wanted) || (0xF900...0xFAFF).contains(wanted) }
        return false
    }
}
