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

    func testTheFinishedPdfIsWellFormedAndCarriesItsPageNumbersAsText() throws {
        let source = try printedPDF()
        XCTAssertEqual(Self.streamsWithoutLength(in: source), 0, "the fixture itself is well formed")
        let finished = PdfFinisher.finish(pdfData: source, title: "导出标题", marks: marks, pageNumbers: true)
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
        let plain = PdfFinisher.finish(pdfData: source, title: "导出标题", marks: marks, pageNumbers: false)
        XCTAssertFalse((PDFDocument(data: plain)?.page(at: 0)?.string ?? "").filter { !$0.isWhitespace }.hasSuffix("1/2"))
    }

    func testHeadingsBecomeBookmarksOnTheirOwnLine() throws {
        let doc = try XCTUnwrap(PDFDocument(data: PdfFinisher.finish(pdfData: try printedPDF(), title: "T", marks: marks, pageNumbers: true)))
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
        let doc = try XCTUnwrap(PDFDocument(data: PdfFinisher.finish(pdfData: try printedPDF(), title: "T", marks: marks, pageNumbers: true)))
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
}
