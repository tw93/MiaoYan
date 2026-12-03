import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WebKit

/// A picture in place of each video and YouTube player when a page goes out
/// as a PDF or an image. Paper cannot play a video, and WebKit leaves one
/// blank in a snapshot or a print more often than not: the Mac preview's
/// local videos (`miaoyan-file://`, in a window on screen) came out as empty
/// boxes in PNG export, and the iPhone's share image hid them altogether
/// (2026-12-01). The picture is the video's own poster when it has one, else
/// its first frame, which is what the preview shows before it plays, read by
/// AVFoundation in the app's process; a YouTube player gets the video's
/// thumbnail. The Mac app and the iPhone and iPad app in MiaoYan-Pro both
/// compile this file.
enum VideoPoster {
    /// Every video and frame on the page, keyed so the swap finds it again.
    static let collectScript = """
        (function () {
          var out = [];
          var absolute = function (value) {
            if (!value) return '';
            try { return new URL(value, document.baseURI).href; } catch (e) { return ''; }
          };
          document.querySelectorAll('video, iframe').forEach(function (element, index) {
            var key = 'poster-' + index;
            element.setAttribute('data-poster-key', key);
            if (element.tagName === 'VIDEO') {
              var source = element.querySelector('source');
              var src = element.currentSrc || element.getAttribute('src') || (source && source.getAttribute('src')) || '';
              out.push({ key: key, kind: 'video', src: absolute(src), poster: absolute(element.getAttribute('poster')) });
            } else {
              out.push({ key: key, kind: 'frame', src: absolute(element.getAttribute('src')), poster: '' });
            }
          });
          return JSON.stringify(out);
        })();
        """

    /// Puts each picture beside its video, with the video's own size
    /// attributes and style, and hides the video: taking a YouTube player
    /// out of the page and back reloaded it after every export.
    static func swapScript(_ pictures: [String: String]) -> String {
        let json = (try? JSONSerialization.data(withJSONObject: pictures)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return """
            (function (pictures) {
              var swapped = 0;
              Object.keys(pictures).forEach(function (key) {
                var element = document.querySelector('[data-poster-key="' + key + '"]');
                if (!element) return;
                var img = document.createElement('img');
                ['width', 'height', 'style', 'class'].forEach(function (name) {
                  if (element.hasAttribute(name)) img.setAttribute(name, element.getAttribute(name));
                });
                img.setAttribute('data-video-poster', '');
                img.alt = '';
                img.src = pictures[key];
                img.__miaoyanMedia = element;
                element.__miaoyanDisplay = [element.style.getPropertyValue('display'), element.style.getPropertyPriority('display')];
                element.parentNode.insertBefore(img, element);
                element.style.setProperty('display', 'none', 'important');
                swapped += 1;
              });
              return swapped;
            })(\(json));
            """
    }

    /// Shows the videos again, for a page that stays on screen.
    static let restoreScript = """
        (function () {
          document.querySelectorAll('img[data-video-poster]').forEach(function (img) {
            var element = img.__miaoyanMedia;
            if (element && element.__miaoyanDisplay) {
              element.style.setProperty('display', element.__miaoyanDisplay[0], element.__miaoyanDisplay[1]);
              if (!element.getAttribute('style')) element.removeAttribute('style');
              delete element.__miaoyanDisplay;
            }
            img.remove();
          });
          document.querySelectorAll('[data-poster-key]').forEach(function (element) {
            element.removeAttribute('data-poster-key');
          });
          return true;
        })();
        """

    private struct Item: Decodable {
        let key: String
        let kind: String
        let src: String
        let poster: String
    }

    /// Swaps every video and YouTube player on the page for its picture and
    /// returns how many it swapped. `localFile` turns the page's address for
    /// a note's own file (`miaoyan-file://` on the Mac, `miaoyan-asset://`
    /// on the iPhone) into the file, and answers nil for one the page may
    /// not read, so the platform's own rule on which files a note can reach
    /// holds here too; a `file://` address goes through it as well. A video
    /// whose picture cannot be had in `timeout` seconds stays as it was.
    private struct Job {
        let item: Item
        let videoFile: URL?
        let posterFile: URL?
    }

    @MainActor
    static func swap(in webView: WKWebView, timeout: TimeInterval = 6, localFile: (URL) -> URL?) async -> Int {
        guard let json = (try? await webView.evaluateJavaScript(collectScript)) as? String,
            let items = try? JSONDecoder().decode([Item].self, from: Data(json.utf8)), !items.isEmpty
        else { return 0 }
        let jobs = items.map { item -> Job in
            guard item.kind == "video" else { return Job(item: item, videoFile: nil, posterFile: nil) }
            let videoFile: URL?
            if let url = URL(string: item.src) {
                let scheme = url.scheme?.lowercased() ?? ""
                videoFile = scheme == "http" || scheme == "https" ? url : localFile(url)
            } else {
                videoFile = nil
            }
            let posterFile: URL?
            if !item.poster.isEmpty, let posterURL = URL(string: item.poster) {
                let scheme = posterURL.scheme?.lowercased() ?? ""
                if scheme == "http" || scheme == "https" || scheme == "data" {
                    posterFile = nil
                } else {
                    posterFile = localFile(posterURL)
                }
            } else {
                posterFile = nil
            }
            return Job(item: item, videoFile: videoFile, posterFile: posterFile)
        }
        let pictures = await withTaskGroup(of: (String, String?).self) { group in
            for job in jobs {
                group.addTask {
                    (job.item.key, await picture(for: job.item, file: job.videoFile, posterFile: job.posterFile, timeout: timeout))
                }
            }
            var found: [String: String] = [:]
            for await (key, picture) in group {
                if let picture { found[key] = picture }
            }
            return found
        }
        guard !pictures.isEmpty else { return 0 }
        return (try? await webView.evaluateJavaScript(swapScript(pictures))) as? Int ?? 0
    }

    private static func picture(for item: Item, file: URL?, posterFile: URL?, timeout: TimeInterval) async -> String? {
        if item.kind == "video" {
            if !item.poster.isEmpty {
                let lower = item.poster.lowercased()
                if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("data:") {
                    return item.poster
                }
                if let posterFile,
                    let type = UTType(filenameExtension: posterFile.pathExtension),
                    type.conforms(to: .image),
                    let data = try? Data(contentsOf: posterFile)
                {
                    let mime = type.preferredMIMEType ?? "image/png"
                    return "data:\(mime);base64," + data.base64EncodedString()
                }
            }
            guard let file, let data = await firstFrame(of: file, timeout: timeout) else { return nil }
            return "data:image/jpeg;base64," + data.base64EncodedString()
        }
        guard let id = youTubeID(item.src), let data = await thumbnail(youTube: id, timeout: timeout) else { return nil }
        return "data:image/jpeg;base64," + data.base64EncodedString()
    }

    /// The YouTube video a frame shows, through the relay page or YouTube's own.
    static func youTubeID(_ address: String) -> String? {
        if address.hasPrefix(PreviewMedia.youTubeRelay), let parts = URLComponents(string: address) {
            return parts.queryItems?.first { $0.name == "v" }?.value
        }
        return PreviewMedia.youTubeVideo(address)?.id
    }

    /// The video's first frame as a JPEG at most 1600px on its long side,
    /// turned the way the video plays.
    static func firstFrame(of url: URL, timeout: TimeInterval) async -> Data? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1600, height: 1600)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let result = FrameResult(generator)
        let image: CGImage? = await withCheckedContinuation { continuation in
            result.start(continuation)
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { result.cancel() }
        }
        return image.flatMap(jpeg)
    }

    /// YouTube's largest 16:9 thumbnail the video has: `maxresdefault` and
    /// `hq720` exist only for HD uploads, `mqdefault` for every video; the
    /// others are 4:3 with black bars. The three tries share one `timeout`,
    /// so a slow network holds the export for that long and no longer.
    static func thumbnail(youTube id: String, timeout: TimeInterval) async -> Data? {
        let deadline = Date().addingTimeInterval(timeout)
        for name in ["maxresdefault", "hq720", "mqdefault"] {
            let left = deadline.timeIntervalSinceNow
            guard left > 0.1 else { return nil }
            guard let url = URL(string: "https://i.ytimg.com/vi/\(id)/\(name).jpg") else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = left
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                (response as? HTTPURLResponse)?.statusCode == 200,
                CGImageSourceCreateWithData(data as CFData, nil).map({ CGImageSourceGetCount($0) > 0 }) == true
            else { continue }
            return data
        }
        return nil
    }

    private static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Resumes the frame's continuation once, from the generator or the
    /// timeout, whichever comes first. The generator is used only through
    /// its own thread-safe calls, under the lock.
    private final class FrameResult: @unchecked Sendable {
        private let lock = NSLock()
        private let generator: AVAssetImageGenerator
        private var continuation: CheckedContinuation<CGImage?, Never>?

        init(_ generator: AVAssetImageGenerator) {
            self.generator = generator
        }

        func start(_ continuation: CheckedContinuation<CGImage?, Never>) {
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: .zero)]) { [self] _, image, _, outcome, _ in
                finish(outcome == .succeeded ? image : nil)
            }
        }

        func cancel() {
            generator.cancelAllCGImageGeneration()
            finish(nil)
        }

        private func finish(_ image: CGImage?) {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(returning: image)
        }
    }
}
