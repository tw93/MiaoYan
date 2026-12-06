import Foundation
import MiaoYanCore
import QuickLookUI
import UniformTypeIdentifiers

final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    private static let maxPreviewBytes = 5 * 1024 * 1024

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let fileURL = request.fileURL
        let rawData = try readBoundedData(from: fileURL, limit: Self.maxPreviewBytes)
        let markdown = NoteText.decode(rawData) ?? String(bytes: rawData, encoding: .utf8) ?? ""
        let title = fileURL.deletingPathExtension().lastPathComponent
        let html = QuickLookMarkdownRenderer.renderDocument(markdown: markdown, title: title)

        let reply = QLPreviewReply(
            dataOfContentType: .html,
            contentSize: CGSize(width: 820, height: 960)
        ) { replyToUpdate in
            replyToUpdate.stringEncoding = .utf8
            replyToUpdate.title = title
            return Data(html.utf8)
        }
        return reply
    }

    private func readBoundedData(from url: URL, limit: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: limit) ?? Data()
    }
}
