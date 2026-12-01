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
/// pictures as they were.
enum PdfFinisher {
    static func finish(pdfData: Data, title: String, marks: MPreviewView.HeadingExtractResult, pageNumbers: Bool) -> Data {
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
        let found = locate(others.map { (text: $0.text, y: $0.y) }, totalHeight: marks.totalHeight, in: reader)
        for (anchor, place) in zip(others, found) { anchorPlaces[anchor.id] = place }
        // Every named place in the PDF: headings, the targets of in-page
        // links, and the pages a link already in the PDF jumps to.
        var names: [String: Place] = [:]
        for (number, place) in headings.enumerated() { names[headingName(number)] = place }
        for (id, place) in anchorPlaces { names[anchorName(id)] = place }
        let links = (0..<pageCount).map { pageLinks(on: reader.page(at: $0), in: reader, names: &names) }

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
        return output.length > 0 ? output as Data : pdfData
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
    /// file is gone once the export ends.
    private static func pageLinks(on page: PDFPage?, in reader: PDFDocument, names: inout [String: Place]) -> [(bounds: CGRect, target: Target)] {
        guard let page else { return [] }
        let pageIndex = reader.index(for: page)
        var result: [(bounds: CGRect, target: Target)] = []
        for (number, link) in page.annotations.enumerated() where link.type == "Link" {
            if let url = link.url {
                if url.isFileURL, let id = url.fragment?.removingPercentEncoding, !id.isEmpty {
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
    /// pages unevenly. So each mark's text is looked for in document order,
    /// on the estimated page and its neighbours, and among the matches the
    /// tallest wins, which is the heading rather than the same words in a
    /// paragraph before it. A mark whose text is not found keeps the
    /// estimate, at the top of its page.
    static func locate(_ marks: [(text: String, y: Double)], totalHeight: Double, in reader: PDFDocument) -> [Place] {
        let pageCount = reader.pageCount
        guard pageCount > 0 else { return [] }
        let pages = (0..<pageCount).map { reader.page(at: $0) }
        let texts = pages.map { $0?.string ?? "" }
        let order = marks.indices.sorted { marks[$0].y < marks[$1].y }
        var result = [Place?](repeating: nil, count: marks.count)
        var cursor = (page: 0, offset: 0)

        for index in order {
            let mark = marks[index]
            let ratio = totalHeight > 0 ? max(0, min(1, mark.y / totalHeight)) : 0
            let estimate = min(pageCount - 1, Int(floor(ratio * Double(pageCount))))
            var lower = max(cursor.page, estimate - 1)
            var upper = min(pageCount - 1, max(estimate + 1, cursor.page + 1))
            if lower > upper { (lower, upper) = (cursor.page, min(pageCount - 1, cursor.page + 1)) }

            var candidates: [Candidate] = []
            if needle(mark.text).count >= 2 {
                for pageIndex in lower...upper {
                    guard let page = pages[pageIndex] else { continue }
                    var from = pageIndex == cursor.page ? cursor.offset : 0
                    while candidates.count < 24, let range = match(mark.text, in: texts[pageIndex], from: from) {
                        if let bounds = page.selection(for: range)?.bounds(for: page), !bounds.isEmpty {
                            candidates.append(Candidate(page: pageIndex, range: range, bounds: bounds))
                        }
                        from = range.location + 1
                    }
                }
            }
            if let tallest = candidates.map(\.bounds.height).max(),
                let chosen = candidates.first(where: { $0.bounds.height >= tallest * 0.85 })
            {
                let top = pages[chosen.page]?.bounds(for: .mediaBox).maxY ?? chosen.bounds.maxY
                result[index] = Place(page: chosen.page, y: min(top, chosen.bounds.maxY + 6))
                cursor = (chosen.page, chosen.range.location + 1)
            } else {
                let top = pages[estimate]?.bounds(for: .mediaBox).maxY ?? 0
                result[index] = Place(page: estimate, y: top)
            }
        }
        return result.map { $0 ?? Place(page: 0, y: 0) }
    }

    private struct Candidate {
        let page: Int
        let range: NSRange
        let bounds: CGRect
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
        let wanted = Self.needle(needle)
        let units = Array(text.utf16)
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
