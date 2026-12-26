import AppKit

/// The line mapping of the split view's scroll sync in
/// `ViewController+Editor`, kept free of views so it can be tested.
enum SplitViewMath {
    /// The character index each line starts at.
    static func lineStarts(of text: String) -> [Int] {
        let ns = text as NSString
        var starts = [0]
        let all = NSRange(location: 0, length: ns.length)
        ns.enumerateSubstrings(in: all, options: [.byLines, .substringNotRequired]) { _, _, enclosing, _ in
            let next = NSMaxRange(enclosing)
            if next < ns.length { starts.append(next) }
        }
        return starts
    }

    /// The 1-based line of the body (the numbering the preview's
    /// data-sourcepos uses, without the frontmatter) holding `index`.
    static func bodyLine(atCharacter index: Int, lineStarts starts: [Int], frontmatterLines: Int) -> Int {
        guard !starts.isEmpty else { return 1 }
        var low = 0
        var high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= index { low = mid } else { high = mid - 1 }
        }
        return max(low + 1 - frontmatterLines, 1)
    }

    /// The 0-based buffer line a preview position (1-based body line plus a
    /// fraction) falls on, and how far into that line.
    static func bufferLine(forPreviewLine line: CGFloat, frontmatterLines: Int) -> (line: Int, fraction: CGFloat) {
        let whole = Int(line)
        return (whole - 1 + frontmatterLines, line - CGFloat(whole))
    }

    /// The preview position of a point `fraction` down buffer line `line`.
    /// The preview has no frontmatter, so all of it reads as the top of the
    /// body's first line.
    static func previewLine(bufferLine line: Int, fraction: CGFloat, frontmatterLines: Int) -> CGFloat {
        let body = line + 1 - frontmatterLines
        return body < 1 ? 1 : CGFloat(body) + max(0, min(fraction, 0.999))
    }

    /// How near its end the editor is: 0 until its last screenful, 1 at the
    /// end. The preview uses it to reach its own end together with the
    /// editor when the note's tail is taller there than in the source.
    static func endPull(offset: CGFloat, maxOffset: CGFloat, viewport: CGFloat) -> CGFloat {
        guard maxOffset > 0 else { return 0 }
        let zone = min(max(viewport, 1), maxOffset)
        return max(0, min(1 - (maxOffset - offset) / zone, 1))
    }
}

/// Where a source line sits in the editor, for the split view's scroll
/// sync. A line is a line of the file: a paragraph that wraps to ten rows is
/// one line ten rows tall, and a position inside it is a fraction.
extension EditTextView {
    /// The 0-based buffer line under `y` (in the document view) and how far
    /// down that line `y` is.
    func sourceLine(atDocumentY y: CGFloat, lineStarts starts: [Int]) -> (line: Int, fraction: CGFloat)? {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage, !starts.isEmpty else { return nil }
        let inContainer = max(y - textContainerOrigin.y, 0)
        let index = layout.characterIndex(for: NSPoint(x: 8, y: inContainer), in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        let line = SplitViewMath.bodyLine(atCharacter: min(index, storage.length), lineStarts: starts, frontmatterLines: 0) - 1
        guard let rect = sourceLineRect(line, lineStarts: starts), rect.height > 0 else { return (line, 0) }
        return (line, max(0, min((y - rect.minY) / rect.height, 0.999)))
    }

    /// The document-view y of the point `fraction` down buffer line `line`.
    func documentY(ofSourceLine line: Int, fraction: CGFloat, lineStarts starts: [Int]) -> CGFloat? {
        // After invalidation TextKit estimates a distant paragraph's origin
        // with noncontiguous layout. Resolve the prefix only for an explicit
        // jump to a source line, never on fill or when reading the viewport.
        if let layout = layoutManager, layout.allowsNonContiguousLayout, starts.indices.contains(line) {
            let end = line + 1 < starts.count ? starts[line + 1] : textStorage?.length ?? 0
            layout.ensureLayout(forCharacterRange: NSRange(0..<min(end, textStorage?.length ?? 0)))
        }
        guard let rect = sourceLineRect(line, lineStarts: starts) else { return nil }
        return rect.minY + max(0, min(fraction, 1)) * rect.height
    }

    /// The box of a whole source line, every row it wraps to, in the document view.
    private func sourceLineRect(_ line: Int, lineStarts starts: [Int]) -> NSRect? {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage, !starts.isEmpty else { return nil }
        let index = max(0, min(line, starts.count - 1))
        let start = min(starts[index], storage.length)
        let end = index + 1 < starts.count ? min(starts[index + 1], storage.length) : storage.length
        let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: start, length: max(end - start, 0)), actualCharacterRange: nil)
        var rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
        // The empty line after a final line break has no glyph of its own.
        if rect.height <= 0, start == storage.length { rect = layout.extraLineFragmentRect }
        guard rect.height > 0 else { return nil }
        return rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }
}
