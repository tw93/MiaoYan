import AppKit
import PDFKit
import XCTest

@testable import MiaoYan

/// The PDF export's last step (2026-12-01): its page numbers were PDFKit
/// FreeText annotations whose embedded font streams had no `/Length`, so
/// poppler and other strict readers reported a broken file, Preview let a
/// reader drag or delete them, and PDFKit wrote no outline at all, so the
/// headings never became bookmarks. An in-page link pointed at the
/// temporary HTML file the PDF was printed from.
@MainActor
final class PdfFinisherTests: XCTestCase {
    private static let page = CGRect(x: 0, y: 0, width: 595, height: 842)
    private static let internalLink = URL(string: "file:///tmp/miaoyan-pdf-export.html#%E7%AC%AC%E4%BA%8C%E8%8A%82")!
    private static let printedFrom = URL(fileURLWithPath: "/tmp/miaoyan-pdf-export.html")

    /// Two printed pages as WebKit hands them over: text, an outside link,
    /// and an in-page link to the file the page was printed from. Page 2
    /// mentions 小结 in its body before the heading 小结.
    private func printedPDF() throws -> Data {
        let data = NSMutableData()
        var box = Self.page
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        func text(_ string: String, _ size: CGFloat, at point: CGPoint, bold: Bool = false) -> CGRect {
            let font = NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font]))
            context.textPosition = point
            CTLineDraw(line, context)
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            return CGRect(x: point.x, y: point.y - 3, width: width, height: size + 4)
        }
        context.beginPDFPage(nil)
        _ = text("第一节 小结", 20, at: CGPoint(x: 72, y: 780), bold: true)
        _ = text("正文开头一段。", 11, at: CGPoint(x: 72, y: 740))
        context.setURL(URL(string: "https://miaoyan.app/")! as CFURL, for: text("miaoyan.app", 11, at: CGPoint(x: 72, y: 700)))
        context.setURL(Self.internalLink as CFURL, for: text("跳到第二节", 11, at: CGPoint(x: 72, y: 670)))
        context.setURL(URL(string: "file:///tmp/miaoyan-pdf-export.html#fn1")! as CFURL, for: text("脚注", 11, at: CGPoint(x: 72, y: 640)))
        context.setURL(URL(string: "file:///tmp/miaoyan-pdf-export.html#gone")! as CFURL, for: text("失效", 11, at: CGPoint(x: 72, y: 610)))
        context.endPDFPage()
        context.beginPDFPage(nil)
        _ = text("第二节", 20, at: CGPoint(x: 72, y: 600), bold: true)
        _ = text("这一段正文里先提到小结两个字。", 11, at: CGPoint(x: 72, y: 560))
        _ = text("小结", 20, at: CGPoint(x: 72, y: 400), bold: true)
        _ = text("最后一段。", 11, at: CGPoint(x: 72, y: 370))
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// The headings and the in-page link's target as measured in the page
    /// that was printed, 1000pt to a printed page.
    private let marks = MPreviewView.HeadingExtractResult(
        items: [
            MPreviewView.PdfHeading(level: 2, text: "第一节 小结", y: 60),
            MPreviewView.PdfHeading(level: 2, text: "第二节", y: 1240),
            MPreviewView.PdfHeading(level: 3, text: "小结", y: 1440),
        ],
        totalHeight: 2000,
        anchors: [
            MPreviewView.PdfAnchor(id: "第二节", text: "第二节", y: 1240),
            MPreviewView.PdfAnchor(id: "fn1", text: "最后一段。", y: 1470),
        ])

    /// Every stream a reader can find has its required `/Length`.
    static func streamsWithoutLength(in data: Data) -> Int {
        // Latin-1 reads every byte, so offsets and the binary between stay whole.
        let text = String(bytes: data, encoding: .isoLatin1) ?? ""
        guard let regex = try? NSRegularExpression(pattern: #"(\d+) 0 obj\s*(<<.*?>>)\s*stream\r?\n"#, options: [.dotMatchesLineSeparators]) else { return -1 }
        let found = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        return found.filter { match in
            guard let range = Range(match.range(at: 2), in: text) else { return true }
            return text[range].range(of: #"/Length\s+\d"#, options: .regularExpression) == nil
        }.count
    }

    /// The preview writes a link to one of the note's own files as
    /// `miaoyan://attachment/…`, which leads nowhere for whoever gets the PDF.
    func testALinkToTheNotesOwnFilesIsPlainTextInThePdf() throws {
        let data = NSMutableData()
        var box = Self.page
        let context = try XCTUnwrap(CGDataConsumer(data: data).flatMap { CGContext(consumer: $0, mediaBox: &box, nil) })
        context.beginPDFPage(nil)
        let addresses = ["miaoyan://attachment/files/a.pdf", "miaoyan://goto/Note", "https://miaoyan.app/"]
        for (index, address) in addresses.enumerated() {
            context.setURL(try XCTUnwrap(URL(string: address)) as CFURL, for: CGRect(x: 72, y: 700 - index * 40, width: 90, height: 16))
        }
        context.endPDFPage()
        context.closePDF()
        let finished = PdfFinisher.finish(
            pdfData: data as Data, title: "Links", marks: MPreviewView.HeadingExtractResult(items: [], totalHeight: 0), page: nil, pageNumbers: false)
        let links = try XCTUnwrap(PDFDocument(data: finished)?.page(at: 0)).annotations.compactMap { $0.url?.absoluteString }
        XCTAssertEqual(links.sorted(), ["https://miaoyan.app/", "miaoyan://goto/Note"])
    }

    func testTheFinishedPdfIsWellFormedAndCarriesItsPageNumbersAsText() throws {
        let source = try printedPDF()
        XCTAssertEqual(Self.streamsWithoutLength(in: source), 0, "the fixture itself is well formed")
        let finished = PdfFinisher.finish(pdfData: source, title: "导出标题", marks: marks, page: Self.printedFrom, pageNumbers: true)
        XCTAssertEqual(Self.streamsWithoutLength(in: finished), 0)
        let doc = try XCTUnwrap(PDFDocument(data: finished))
        XCTAssertEqual(doc.pageCount, 2)
        for index in 0..<2 {
            let page = try XCTUnwrap(doc.page(at: index))
            let text = (page.string ?? "").filter { !$0.isWhitespace }
            XCTAssertTrue(text.hasSuffix("\(index + 1)/2"), text)
            XCTAssertEqual(page.annotations.filter { $0.type != "Link" }.count, 0, "nothing on the page a reader can drag away")
        }
        XCTAssertEqual(doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, "导出标题")
        XCTAssertEqual(doc.documentAttributes?[PDFDocumentAttribute.creatorAttribute] as? String, "MiaoYan")
        let plain = PdfFinisher.finish(pdfData: source, title: "导出标题", marks: marks, page: Self.printedFrom, pageNumbers: false)
        XCTAssertFalse((PDFDocument(data: plain)?.page(at: 0)?.string ?? "").filter { !$0.isWhitespace }.hasSuffix("1/2"))
    }

    func testHeadingsBecomeBookmarksOnTheirOwnLine() throws {
        let doc = try XCTUnwrap(PDFDocument(data: PdfFinisher.finish(pdfData: try printedPDF(), title: "T", marks: marks, page: Self.printedFrom, pageNumbers: true)))
        let root = try XCTUnwrap(doc.outlineRoot, "PDFKit writes no outline, so the headings were never bookmarks")
        XCTAssertEqual(root.numberOfChildren, 2)
        let first = try XCTUnwrap(root.child(at: 0)), second = try XCTUnwrap(root.child(at: 1))
        XCTAssertEqual(first.label, "第一节 小结")
        XCTAssertEqual(second.label, "第二节")
        XCTAssertEqual(second.numberOfChildren, 1, "an h3 sits under the h2 before it")
        let last = try XCTUnwrap(second.child(at: 0))
        XCTAssertEqual(last.label, "小结")
        func place(_ item: PDFOutline) throws -> (page: Int, y: CGFloat) {
            let destination = try XCTUnwrap(item.destination)
            return (doc.index(for: try XCTUnwrap(destination.page)), destination.point.y)
        }
        let one = try place(first), two = try place(second), three = try place(last)
        XCTAssertEqual(one.page, 0)
        XCTAssertEqual(two.page, 1)
        XCTAssertEqual(three.page, 1)
        // The heading 小结 at y 400, not the body's 小结 at 560 before it.
        XCTAssertTrue((400...440).contains(three.y), "\(three.y)")
        XCTAssertTrue((600...640).contains(two.y), "\(two.y)")
    }

    func testLinksKeepTheirTargetsAndAnInPageLinkJumpsWithinThePdf() throws {
        let doc = try XCTUnwrap(PDFDocument(data: PdfFinisher.finish(pdfData: try printedPDF(), title: "T", marks: marks, page: Self.printedFrom, pageNumbers: true)))
        let links = try XCTUnwrap(doc.page(at: 0)).annotations.filter { $0.type == "Link" }
        XCTAssertEqual(links.count, 3, "the link to an id the note does not have is left out")
        XCTAssertEqual(links.compactMap(\.url).map(\.absoluteString), ["https://miaoyan.app/"])
        let jumps = links.filter { $0.url == nil }.compactMap(\.destination).sorted { $0.point.y > $1.point.y }
        XCTAssertEqual(jumps.count, 2)
        // To the heading 第二节, and to the footnote's line near the foot.
        XCTAssertEqual(jumps.map { doc.index(for: $0.page!) }, [1, 1])
        XCTAssertTrue((600...640).contains(jumps[0].point.y), "\(jumps[0].point.y)")
        XCTAssertTrue((370...400).contains(jumps[1].point.y), "\(jumps[1].point.y)")
    }

    /// PDFKit reads some of PingFang's ideographs as radicals (一 as U+2F00,
    /// 小 as U+2F29, 页 as U+2EDA), and a heading wraps onto a new line.
    func testTextIsFoundThroughRadicalsAndLineBreaks() {
        XCTAssertEqual(PdfFinisher.match("一页", in: "第\u{2F00}\u{2EDA}内容"), NSRange(location: 1, length: 2))
        XCTAssertEqual(PdfFinisher.match("小节 3.1", in: "前文\n\u{2F29}节\n3.1"), NSRange(location: 3, length: 6))
        XCTAssertEqual(PdfFinisher.match("小结", in: "小结 小结", from: 1), NSRange(location: 3, length: 2))
        XCTAssertNil(PdfFinisher.match("大结", in: "小结"))
    }

    // MARK: - Headings among look-alikes (independent review, 2026-12-01)

    private struct Line {
        let text: String
        let size: CGFloat
        let y: CGFloat
        var link: URL?
    }

    /// A PDF of the given pages of lines, each line drawn at its own height.
    private func pdf(_ pages: [[Line]]) throws -> Data {
        let data = NSMutableData()
        var box = Self.page
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        for lines in pages {
            context.beginPDFPage(nil)
            for line in lines {
                let font = NSFont.systemFont(ofSize: line.size, weight: line.size > 14 ? .bold : .regular)
                let drawn = CTLineCreateWithAttributedString(NSAttributedString(string: line.text, attributes: [.font: font]))
                context.textPosition = CGPoint(x: 72, y: line.y)
                CTLineDraw(drawn, context)
                if let link = line.link {
                    let width = CTLineGetTypographicBounds(drawn, nil, nil, nil)
                    context.setURL(link as CFURL, for: CGRect(x: 72, y: line.y - 3, width: width, height: line.size + 4))
                }
            }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private func places(_ data: Data, _ headings: [(String, Double)], total: Double) throws -> [PdfFinisher.Place] {
        let reader = try XCTUnwrap(PDFDocument(data: data))
        return PdfFinisher.locate(headings.map { (text: $0.0, y: $0.1) }, totalHeight: total, in: reader)
    }

    /// A sentence that names the heading and wraps through it spans two
    /// lines, so its selection is taller than the one-line heading; and a
    /// wrong pick used to carry the next heading off its line too.
    func testABodySentenceWrappingThroughAHeadingsWordsIsNotTheHeading() throws {
        let data = try pdf([
            [Line(text: "开头", size: 22, y: 780)],
            [
                Line(text: "这一段正文最后讲性", size: 11, y: 760),
                Line(text: "能优化的思路和做法。", size: 11, y: 744),
                Line(text: "性能优化", size: 22, y: 600),
                Line(text: "缓存策略", size: 22, y: 300),
            ],
        ])
        let found = try places(data, [("开头", 30), ("性能优化", 1240), ("缓存策略", 1540)], total: 2000)
        XCTAssertEqual(found.map(\.page), [0, 1, 1])
        XCTAssertTrue((600...640).contains(found[1].y), "\(found[1].y)")
        XCTAssertTrue((300...340).contains(found[2].y), "\(found[2].y)")
    }

    /// `### 总结` is not the later, larger `## 总结与展望`.
    func testAHeadingIsNotTheStartOfALongerLargerOne() throws {
        let data = try pdf([
            [
                Line(text: "总结", size: 16, y: 700),
                Line(text: "正文。", size: 11, y: 670),
                Line(text: "总结与展望", size: 24, y: 400),
            ]
        ])
        let found = try places(data, [("总结", 140), ("总结与展望", 440)], total: 1000)
        XCTAssertTrue((700...730).contains(found[0].y), "\(found[0].y)")
        XCTAssertTrue((400...440).contains(found[1].y), "\(found[1].y)")
    }

    /// A changelog: every page repeats the heading's word at the start of
    /// forty lines before the heading itself, which used to fill the
    /// candidates before the heading was ever reached.
    func testARepeatedHeadingIsFoundPastManyLinesThatStartTheSame() throws {
        var pages: [[Line]] = []
        var headings: [(String, Double)] = []
        for number in 0..<12 {
            var lines = (0..<40).map { Line(text: "Fixed item \(number)-\($0)", size: 9, y: 800 - CGFloat($0) * 15) }
            lines.append(Line(text: "Fixed", size: 20, y: 150))
            pages.append(lines)
            headings.append(("Fixed", Double(number) * 1000 + 700))
        }
        let found = try places(try pdf(pages), headings, total: 12000)
        XCTAssertEqual(found.map(\.page), Array(0..<12))
        XCTAssertTrue(found.allSatisfy { (150...190).contains($0.y) }, "\(found.map(\.y))")
    }

    /// A target too short to look for goes between the headings around it,
    /// not to the top of a page estimated from the whole note's height.
    func testATargetTooShortToFindLiesBetweenTheHeadingsFoundAroundIt() throws {
        let data = try pdf([
            [Line(text: "第一章", size: 22, y: 780)],
            [Line(text: "第二章", size: 22, y: 780)],
            [Line(text: "第三章", size: 22, y: 780), Line(text: "1", size: 9, y: 420), Line(text: "第四章", size: 22, y: 100)],
        ])
        let reader = try XCTUnwrap(PDFDocument(data: data))
        // The printed page ran longer than the PDF's three: the estimate
        // alone would put the target on page 1.
        let headings = PdfFinisher.locate(
            [(text: "第一章", y: 0), (text: "第二章", y: 3000), (text: "第三章", y: 6000), (text: "第四章", y: 6800)], totalHeight: 9000, in: reader)
        XCTAssertEqual(headings.map(\.page), [0, 1, 2, 2])
        let target = PdfFinisher.locate(
            [(text: "1", y: 6400)], totalHeight: 9000, in: reader, headings: false,
            known: zip([0.0, 3000, 6000, 6800], headings).map { (y: $0, place: $1) })
        XCTAssertEqual(target.first?.page, 2)
        XCTAssertTrue((380...480).contains(target.first?.y ?? 0), "\(String(describing: target.first?.y))")
    }

    /// Only a link back to the printed page is in-page; `other.md#x` keeps
    /// its own address.
    func testALinkToAnotherLocalFileKeepsItsAddress() throws {
        let other = URL(string: "file:///tmp/notes/other.md#part")!
        let data = try pdf([
            [
                Line(text: "标题", size: 22, y: 780),
                Line(text: "别的笔记", size: 11, y: 700, link: other),
                Line(text: "回到标题", size: 11, y: 670, link: URL(string: "file:///tmp/miaoyan-pdf-export.html#%E6%A0%87%E9%A2%98")!),
            ]
        ])
        let marks = MPreviewView.HeadingExtractResult(
            items: [MPreviewView.PdfHeading(level: 1, text: "标题", y: 40)], totalHeight: 1000,
            anchors: [MPreviewView.PdfAnchor(id: "标题", text: "标题", y: 40), MPreviewView.PdfAnchor(id: "part", text: "别的笔记", y: 140)])
        let doc = try XCTUnwrap(PDFDocument(data: PdfFinisher.finish(pdfData: data, title: "T", marks: marks, page: Self.printedFrom, pageNumbers: false)))
        let links = try XCTUnwrap(doc.page(at: 0)).annotations.filter { $0.type == "Link" }
        XCTAssertEqual(links.compactMap(\.url), [other])
        XCTAssertEqual(links.filter { $0.url == nil }.count, 1)
    }

    // MARK: - Chinese text reads as its ideographs

    /// PingFang draws 一 and the radical ⼀ with one glyph, and the PDF
    /// writer named the glyph by the radical: an exported note copied and
    /// searched as ⼀⻚⻓⽤ (2026-12-01).
    func testChineseInTheFinishedPdfCopiesAsItsIdeographs() throws {
        let words = "一页长用文字"
        let data = NSMutableData()
        var box = Self.page
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        // WebKit prints glyphs alone, as here, and the writer works out
        // their text from the font, choosing the lower code point; a line
        // drawn from a string hands it the characters and comes out right.
        let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, 14, nil)
        var units = Array(words.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        XCTAssertTrue(CTFontGetGlyphsForCharacters(font, &units, &glyphs, units.count))
        let positions = (0..<glyphs.count).map { CGPoint(x: 72 + CGFloat($0) * 16, y: 700) }
        CTFontDrawGlyphs(font, glyphs, positions, glyphs.count, context)
        context.endPDFPage()
        context.closePDF()
        let isRadical: (Character) -> Bool = { $0.unicodeScalars.contains { (0x2E80...0x2FDF).contains($0.value) } }
        let printed = (PDFDocument(data: data as Data)?.page(at: 0)?.string ?? "").filter { !$0.isWhitespace }
        XCTAssertTrue(printed.contains(where: isRadical), "the writer still names the glyphs by radicals: \(printed)")

        let finished = PdfFinisher.finish(
            pdfData: data as Data, title: "T", marks: MPreviewView.HeadingExtractResult(items: [], totalHeight: 0), page: nil, pageNumbers: false)
        let text = (PDFDocument(data: finished)?.page(at: 0)?.string ?? "").filter { !$0.isWhitespace }
        XCTAssertEqual(text, words)
        XCTAssertEqual(Self.streamsWithoutLength(in: finished), 0)
    }

    func testEveryFormOfTheTextMapIsRewritten() throws {
        let cmap = """
            2 beginbfchar
            <01> <2f00>
            <02> <0041>
            endbfchar
            3 beginbfrange
            <03><03><2eda>
            <04><06><2f00>
            <07><08>[<2f64> <4e2d>]
            endbfrange
            """
        let lookup: (UInt32) -> UInt32? = { PdfTextRepair.ideograph(for: $0, font: "PingFangSC-Regular") }
        let fixed = try XCTUnwrap(PdfTextRepair.rewrite(cmap, using: lookup))
        XCTAssertTrue(fixed.contains("<01> <4e00>"), fixed)
        XCTAssertTrue(fixed.contains("<02> <0041>"), fixed)
        XCTAssertTrue(fixed.contains("<03><03><9875>"), "⻚ is 页 in PingFang SC: \(fixed)")
        XCTAssertTrue(fixed.contains("<04><06>[<4e00> <4e28> <4e36>]"), fixed)
        XCTAssertTrue(fixed.contains("<07><08>[<7528> <4e2d>]"), fixed)
        XCTAssertNil(PdfTextRepair.rewrite("1 beginbfchar\n<01> <4e00>\nendbfchar", using: lookup), "a map with no radical is left alone")
        // A radical the font draws with its own glyph is already named right: PingFang SC's ⼇ is not 亠.
        XCTAssertNil(PdfTextRepair.ideograph(for: 0x2F07, font: "PingFangSC-Regular"))
        XCTAssertEqual(PdfTextRepair.ideograph(for: 0x2F07, font: "NoSuchFont-Regular"), 0x4EA0, "a font not found falls back")
        // Hiragino's UI faces are read as Hiragino, whose ⿊ is 黒, not PingFang's 黑.
        XCTAssertEqual(PdfTextRepair.ideograph(for: 0x2FCA, font: "HiraginoSans-W4"), 0x9ED2)
        XCTAssertEqual(PdfTextRepair.ideograph(for: 0x2FCA, font: "ABCDEF+.HiraKakuInterface-W4"), 0x9ED2)
        XCTAssertEqual(PdfTextRepair.ideograph(for: 0x2FCA, font: ".HiraKakuInterface-W6"), 0x9ED2)
        XCTAssertEqual(PdfTextRepair.ideograph(for: 0x2FCA, font: ".HiraginoSansGBInterface-W3"), PdfTextRepair.ideograph(for: 0x2FCA, font: "HiraginoSansGB-W3"))
        XCTAssertEqual(PdfTextRepair.ideograph(for: 0x2FCA, font: ".NoSuchInterface-W3"), 0x9ED1, "an unknown UI face falls back on PingFang SC")
        let overflowRange = "1 beginbfrange\n<00000000><ffffffff><2f00>\nendbfrange"
        XCTAssertNil(PdfTextRepair.rewrite(overflowRange, using: lookup), "out-of-BMP bfrange bounds must not overflow or expand")
    }

    func testSingleCharacterHeadingMatchesItsOwnLineNotBodyProse() throws {
        let data = try pdf([
            [
                Line(text: "这一段讲的是序言的背景介绍。", size: 11, y: 760),
                Line(text: "序", size: 22, y: 600),
                Line(text: "正文第一段。", size: 11, y: 560),
                Line(text: "一", size: 20, y: 400),
            ]
        ])
        let found = try places(data, [("序", 240), ("一", 440)], total: 1000)
        XCTAssertEqual(found.map(\.page), [0, 0])
        XCTAssertTrue((600...640).contains(found[0].y), "Expected heading 序 around y=600, got \(found[0].y)")
        XCTAssertTrue((400...440).contains(found[1].y), "Expected heading 一 around y=400, got \(found[1].y)")
        XCTAssertTrue(MPreviewView.pdfHeadingExtractionScript.contains("h1, h2, h3, h4, h5, h6"))
    }
}
