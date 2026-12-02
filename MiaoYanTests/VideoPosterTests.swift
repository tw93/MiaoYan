import AVFoundation
import WebKit
import XCTest

@testable import MiaoYan

/// A video goes out of PDF and PNG export as a picture (2026-12-01): a local
/// video in the preview snapshotted and printed as an empty box.
final class VideoPosterTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiaoYan Video Poster Tests \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        try super.tearDownWithError()
    }

    /// A one-second video of one colour, 160 by 90.
    private static func makeVideo(in directory: URL, red: UInt8, green: UInt8, blue: UInt8) async throws -> URL {
        let url = directory.appendingPathComponent("clip-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 90])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 90,
            ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<10 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 160, 90, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixels)).assumingMemoryBound(to: UInt8.self)
            let row = CVPixelBufferGetBytesPerRow(pixels)
            for y in 0..<90 {
                for x in 0..<160 {
                    let at = y * row + x * 4
                    (base[at], base[at + 1], base[at + 2], base[at + 3]) = (blue, green, red, 255)
                }
            }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }

    private func centre(of jpeg: Data) throws -> NSColor {
        let rep = try XCTUnwrap(NSBitmapImageRep(data: jpeg))
        return try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
    }

    func testTheFirstFrameIsTheVideosOwnPicture() async throws {
        let video = try await Self.makeVideo(in: directory, red: 224, green: 48, blue: 48)
        let jpeg = try await XCTUnwrapAsync(await VideoPoster.firstFrame(of: video, timeout: 5))
        let colour = try centre(of: jpeg)
        XCTAssertGreaterThan(colour.redComponent, 0.7, "\(colour)")
        XCTAssertLessThan(colour.greenComponent, 0.35, "\(colour)")
        let missing = await VideoPoster.firstFrame(of: directory.appendingPathComponent("none.mp4"), timeout: 5)
        XCTAssertNil(missing)
    }

    /// The preview's own address for a note's video, `miaoyan-file://`,
    /// swapped for a picture that draws in a snapshot, and put back after.
    @MainActor
    func testAPreviewVideoGoesOutAsItsFirstFrameAndComesBack() async throws {
        let video = try await Self.makeVideo(in: directory, red: 224, green: 48, blue: 48)
        let refused = directory.appendingPathComponent("refused.mp4")
        try FileManager.default.copyItem(at: video, to: refused)
        let config = WKWebViewConfiguration()
        LocalMediaSchemeHandler.install(on: config)
        let frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let webView = WKWebView(frame: frame, configuration: config)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = webView
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        let page = directory.appendingPathComponent("page.html")
        try """
        <!doctype html><html><body style="margin:0;background:#fff"><div id="write">
        <video id="clip" src="\(HtmlManager.localMediaURL(forPath: video.path))" style="width:320px" controls preload="none"></video>
        <video id="dead" src="\(HtmlManager.localMediaURL(forPath: directory.appendingPathComponent("none.mp4").path))"></video>
        <video id="refused" src="\(HtmlManager.localMediaURL(forPath: refused.path))"></video>
        <video id="plain" src="\(video.absoluteString)"></video>
        </div></body></html>
        """.write(to: page, atomically: true, encoding: .utf8)
        webView.loadFileURL(page, allowingReadAccessTo: directory)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, (try? await webView.evaluateJavaScript("document.getElementById('dead') !== null") as? Bool) != true {
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        _ = try await webView.evaluateJavaScript("window.clip = document.getElementById('clip'); true")
        // A file the platform will not let the page read stays unread, even
        // though it is there, and a `file://` address asks the platform too.
        let swapped = await VideoPoster.swap(in: webView) { url in
            LocalMediaSchemeHandler.file(for: url).flatMap { $0.lastPathComponent == "refused.mp4" ? nil : $0 }
        }
        XCTAssertEqual(swapped, 1)
        let state =
            try await webView.evaluateJavaScript(
                """
                (function () {
                  var img = document.querySelector('img[data-video-poster]');
                  var shown = Array.prototype.filter.call(document.querySelectorAll('video'), function (v) { return getComputedStyle(v).display !== 'none'; });
                  return { videos: shown.length, src: img.src.slice(0, 23), style: img.getAttribute('style'),
                           complete: img.complete && img.naturalWidth > 0, kept: window.clip.isConnected && img.nextElementSibling === window.clip };
                })();
                """) as? [String: Any]
        XCTAssertEqual(state?["videos"] as? Int, 3, "the video with no file, the refused one and the file:// one stay")
        XCTAssertEqual(state?["src"] as? String, "data:image/jpeg;base64,")
        XCTAssertEqual(state?["style"] as? String, "width:320px")
        // Hidden in place, not taken out: a YouTube player taken out and put
        // back loaded again after every export.
        XCTAssertEqual(state?["kept"] as? Bool, true)
        let snapshot = try await webView.takeSnapshot(configuration: nil)
        let rep = try XCTUnwrap(snapshot.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let scale = CGFloat(rep.pixelsWide) / frame.width
        let colour = try XCTUnwrap(rep.colorAt(x: Int(160 * scale), y: Int(90 * scale))?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(colour.redComponent, 0.7, "\(colour)")
        XCTAssertLessThan(colour.greenComponent, 0.35, "\(colour)")

        _ = try await webView.evaluateJavaScript(VideoPoster.restoreScript)
        let restored =
            try await webView.evaluateJavaScript(
                "[document.querySelectorAll('video').length, document.querySelectorAll('img').length, document.querySelectorAll('[data-poster-key]').length]"
            ) as? [Int]
        XCTAssertEqual(restored, [4, 0, 0])
        let clip =
            try await webView.evaluateJavaScript(
                "[document.getElementById('clip') === window.clip, window.clip.hasAttribute('controls'), window.clip.style.width + '|' + window.clip.style.display, document.getElementById('dead').hasAttribute('style')]"
            ) as? [Any]
        XCTAssertEqual(clip?[0] as? Bool, true)
        XCTAssertEqual(clip?[1] as? Bool, true)
        XCTAssertEqual(clip?[2] as? String, "320px|", "the video's own style comes back as it was")
        XCTAssertEqual(clip?[3] as? Bool, false)
    }

    func testAYouTubeFrameIsFoundThroughTheRelayOrYouTubeItself() {
        XCTAssertEqual(VideoPoster.youTubeID("\(PreviewMedia.youTubeRelay)?v=FCKJL-mTncY&start=90"), "FCKJL-mTncY")
        XCTAssertEqual(VideoPoster.youTubeID("https://www.youtube.com/embed/FCKJL-mTncY"), "FCKJL-mTncY")
        XCTAssertNil(VideoPoster.youTubeID("https://player.bilibili.com/player.html?bvid=BV1"))
    }
}

private func XCTUnwrapAsync<T>(_ value: @autoclosure () async throws -> T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    let result = try await value()
    return try XCTUnwrap(result, file: file, line: line)
}
