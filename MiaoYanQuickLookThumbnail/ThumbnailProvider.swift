import Foundation
import MiaoYanCore
import QuickLookThumbnailing

final class ThumbnailProvider: QLThumbnailProvider {
    private static let maxThumbnailBytes = 64 * 1024

    override func provideThumbnail(
        for request: QLFileThumbnailRequest,
        _ handler: @escaping (QLThumbnailReply?, (any Error)?) -> Void
    ) {
        let fileURL = request.fileURL
        let rawData = (try? readPrefix(from: fileURL, limit: Self.maxThumbnailBytes)) ?? Data()
        let markdown = NoteText.decode(rawData) ?? String(bytes: rawData, encoding: .utf8) ?? ""
        let contextSize = QuickLookThumbnailRenderer.paperSize(
            maximumSize: request.maximumSize,
            minimumSize: request.minimumSize
        )

        let reply = QLThumbnailReply(contextSize: contextSize) { context in
            QuickLookThumbnailRenderer.draw(markdown: markdown, in: context, size: contextSize)
            return true
        }
        handler(reply, nil)
    }

    private func readPrefix(from url: URL, limit: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: limit) ?? Data()
    }
}
