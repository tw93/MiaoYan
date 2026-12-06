import CoreGraphics
import CoreText
import Foundation
import MiaoYanCore

/// Renders a crisp, warm-paper MiaoYan miniature page onto a CoreGraphics context
/// for macOS Finder Quick Look thumbnails. Pure CoreGraphics + CoreText so it runs
/// safely off the main thread in milliseconds with zero WebView overhead.
enum QuickLookThumbnailRenderer {
    enum Block: Equatable {
        case heading(level: Int, text: String)
        case paragraph(String)
        case quote(String)
        case alert(kind: String, title: String, body: String)
        case task(checked: Bool, text: String)
        case bullet(String)
        case code([String])
        case table([[String]])
        case rule
    }

    private struct Palette {
        static let paper = CGColor(srgbRed: 0xFD / 255.0, green: 0xFC / 255.0, blue: 0xF9 / 255.0, alpha: 1)
        static let surface = CGColor(srgbRed: 0xF5 / 255.0, green: 0xF4 / 255.0, blue: 0xED / 255.0, alpha: 1)
        static let border = CGColor(srgbRed: 0xE8 / 255.0, green: 0xE6 / 255.0, blue: 0xDC / 255.0, alpha: 1)
        static let ink = CGColor(srgbRed: 0x26 / 255.0, green: 0x26 / 255.0, blue: 0x26 / 255.0, alpha: 1)
        static let secondary = CGColor(srgbRed: 0x6B / 255.0, green: 0x6A / 255.0, blue: 0x64 / 255.0, alpha: 1)
        static let accent = CGColor(srgbRed: 0x1C / 255.0, green: 0x5D / 255.0, blue: 0x33 / 255.0, alpha: 1)
        static let quoteBar = CGColor(srgbRed: 0xDD / 255.0, green: 0xD9 / 255.0, blue: 0xCD / 255.0, alpha: 1)
        static let codeInk = CGColor(srgbRed: 0x24 / 255.0, green: 0x29 / 255.0, blue: 0x2E / 255.0, alpha: 1)

        static func alertColors(for kind: String) -> (accent: CGColor, bg: CGColor) {
            switch kind {
            case "tip":
                return (
                    CGColor(srgbRed: 0x1A / 255.0, green: 0x7F / 255.0, blue: 0x37 / 255.0, alpha: 1),
                    CGColor(srgbRed: 0x1A / 255.0, green: 0x7F / 255.0, blue: 0x37 / 255.0, alpha: 0.07)
                )
            case "important":
                return (
                    CGColor(srgbRed: 0x82 / 255.0, green: 0x50 / 255.0, blue: 0xDF / 255.0, alpha: 1),
                    CGColor(srgbRed: 0x82 / 255.0, green: 0x50 / 255.0, blue: 0xDF / 255.0, alpha: 0.07)
                )
            case "warning":
                return (
                    CGColor(srgbRed: 0x9A / 255.0, green: 0x67 / 255.0, blue: 0x00 / 255.0, alpha: 1),
                    CGColor(srgbRed: 0x9A / 255.0, green: 0x67 / 255.0, blue: 0x00 / 255.0, alpha: 0.07)
                )
            case "caution":
                return (
                    CGColor(srgbRed: 0xCF / 255.0, green: 0x22 / 255.0, blue: 0x2E / 255.0, alpha: 1),
                    CGColor(srgbRed: 0xCF / 255.0, green: 0x22 / 255.0, blue: 0x2E / 255.0, alpha: 0.07)
                )
            default:
                return (
                    CGColor(srgbRed: 0x09 / 255.0, green: 0x69 / 255.0, blue: 0xDA / 255.0, alpha: 1),
                    CGColor(srgbRed: 0x09 / 255.0, green: 0x69 / 255.0, blue: 0xDA / 255.0, alpha: 0.07)
                )
            }
        }
    }

    static func paperSize(maximumSize: CGSize, minimumSize: CGSize = .zero) -> CGSize {
        let maxW = max(16, maximumSize.width)
        let maxH = max(16, maximumSize.height)
        let aspect: CGFloat = 0.76
        var width = min(maxW, floor(maxH * aspect))
        var height = maxH
        if width < minimumSize.width {
            width = min(maxW, minimumSize.width)
        }
        if height < minimumSize.height {
            height = min(maxH, minimumSize.height)
        }
        return CGSize(width: max(16, width), height: max(16, height))
    }

    static func renderImage(markdown: String, size: CGSize, scale: CGFloat = 2) -> CGImage? {
        let pixelW = max(1, Int((size.width * scale).rounded()))
        let pixelH = max(1, Int((size.height * scale).rounded()))
        guard
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let ctx = CGContext(
                data: nil,
                width: pixelW,
                height: pixelH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }

        ctx.scaleBy(x: scale, y: scale)
        draw(markdown: markdown, in: ctx, size: size)
        return ctx.makeImage()
    }

    static func draw(markdown: String, in ctx: CGContext, size: CGSize) {
        let bounds = CGRect(origin: .zero, size: size)
        ctx.saveGState()
        ctx.setFillColor(Palette.paper)
        ctx.fill(bounds)

        // Subtle warm top edge accent on larger previews
        let unit = max(1, size.width / 220.0)
        let padX = max(4, size.width * 0.105)
        let padTop = max(5, size.height * 0.085)
        let padBottom = size.height >= 140 ? max(16, size.height * 0.095) : max(4, size.height * 0.06)
        let contentWidth = max(8, size.width - padX * 2)

        let blocks = parseBlocks(markdown, maxBlocks: 28)

        let bodyFontSize = max(4.2, min(16.5, 8.2 * unit))
        var cursorY = size.height - padTop
        let minY = padBottom

        if blocks.isEmpty {
            let fallback = makeFont(size: bodyFontSize, weight: .regular)
            _ = drawParagraphText(
                "Markdown",
                font: fallback,
                color: Palette.secondary,
                in: ctx,
                x: padX,
                topY: cursorY,
                width: contentWidth,
                minY: minY,
                maxLines: 2
            )
        } else {
            for block in blocks {
                if cursorY <= minY + bodyFontSize * 0.8 { break }
                cursorY = drawBlock(
                    block,
                    in: ctx,
                    x: padX,
                    topY: cursorY,
                    width: contentWidth,
                    minY: minY,
                    bodySize: bodyFontSize,
                    unit: unit
                )
            }
        }

        // Quiet bottom paper fade + subtle MiaoYan footer on larger Finder thumbnails
        if size.height >= 140 {
            drawFooter(in: ctx, size: size, padX: padX, unit: unit)
        }

        ctx.restoreGState()
    }

    // MARK: - Block Parsing

    static func parseBlocks(_ markdown: String, maxBlocks: Int = 28) -> [Block] {
        let body = String(Frontmatter.body(of: markdown))
        let lines = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        var blocks: [Block] = []
        var index = 0

        while index < lines.count && blocks.count < maxBlocks {
            let rawLine = lines[index]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                index += 1
                continue
            }

            // Fenced code block
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if let block = consumeCodeBlock(lines: lines, index: &index, fence: String(trimmed.prefix(3))) {
                    blocks.append(block)
                }
                continue
            }

            // Horizontal rule
            if isHorizontalRule(trimmed) {
                blocks.append(.rule)
                index += 1
                continue
            }

            // ATX Heading
            if let (level, text) = parseHeading(trimmed) {
                blocks.append(.heading(level: level, text: cleanInlineSyntax(text)))
                index += 1
                continue
            }

            // Table
            if trimmed.contains("|"), index + 1 < lines.count, isTableSeparator(lines[index + 1]) {
                blocks.append(consumeTable(lines: lines, index: &index, headerLine: trimmed))
                continue
            }

            // Blockquote / GitHub Alert
            if trimmed.hasPrefix(">") {
                if let block = consumeQuoteOrAlert(lines: lines, index: &index) {
                    blocks.append(block)
                }
                continue
            }

            // Task list item
            if let (checked, text) = parseTaskItem(trimmed) {
                blocks.append(.task(checked: checked, text: cleanInlineSyntax(text)))
                index += 1
                continue
            }

            // Bullet or ordered list item
            if let itemText = parseListItem(trimmed) {
                blocks.append(.bullet(cleanInlineSyntax(itemText)))
                index += 1
                continue
            }

            // Paragraph
            var paraLines: [String] = [trimmed]
            index += 1
            while index < lines.count && paraLines.count < 4 {
                let next = lines[index].trimmingCharacters(in: .whitespaces)
                if isParagraphBoundary(next) { break }
                paraLines.append(next)
                index += 1
            }
            let paragraph = cleanInlineSyntax(paraLines.joined(separator: " "))
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph))
            }
        }

        return blocks
    }

    private static func isParagraphBoundary(_ line: String) -> Bool {
        line.isEmpty
            || line.hasPrefix("#")
            || line.hasPrefix(">")
            || line.hasPrefix("```")
            || line.hasPrefix("~~~")
            || parseTaskItem(line) != nil
            || parseListItem(line) != nil
            || isHorizontalRule(line)
    }

    private static func consumeCodeBlock(lines: [String], index: inout Int, fence: String) -> Block? {
        index += 1
        var codeLines: [String] = []
        while index < lines.count {
            let candidate = lines[index]
            if candidate.trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                index += 1
                break
            }
            if codeLines.count < 6 { codeLines.append(candidate) }
            index += 1
        }
        return codeLines.isEmpty ? nil : .code(codeLines)
    }

    private static func consumeTable(lines: [String], index: inout Int, headerLine: String) -> Block {
        var rows: [[String]] = [splitTableRow(headerLine)]
        index += 2
        while index < lines.count && rows.count < 4 {
            let rowLine = lines[index].trimmingCharacters(in: .whitespaces)
            if rowLine.isEmpty || !rowLine.contains("|") { break }
            rows.append(splitTableRow(rowLine))
            index += 1
        }
        return .table(rows)
    }

    private static func consumeQuoteOrAlert(lines: [String], index: inout Int) -> Block? {
        var quoteLines: [String] = []
        while index < lines.count {
            let candidate = lines[index].trimmingCharacters(in: .whitespaces)
            guard candidate.hasPrefix(">") else { break }
            let body = candidate.dropFirst().trimmingCharacters(in: .whitespaces)
            if !body.isEmpty { quoteLines.append(body) }
            index += 1
        }
        if let first = quoteLines.first, let alertKind = parseAlertKind(first) {
            let body = quoteLines.dropFirst().joined(separator: " ")
            let title = alertKind.prefix(1).uppercased() + alertKind.dropFirst()
            return .alert(kind: alertKind, title: title, body: cleanInlineSyntax(body))
        }
        return quoteLines.isEmpty ? nil : .quote(cleanInlineSyntax(quoteLines.joined(separator: " ")))
    }

    // MARK: - Block Drawing

    // swiftlint:disable:next function_parameter_count
    private static func drawBlock(
        _ block: Block,
        in ctx: CGContext,
        x: CGFloat,
        topY: CGFloat,
        width: CGFloat,
        minY: CGFloat,
        bodySize: CGFloat,
        unit: CGFloat
    ) -> CGFloat {
        switch block {
        case .heading(let level, let text):
            let scale: CGFloat = level == 1 ? 1.62 : (level == 2 ? 1.28 : 1.1)
            let font = makeFont(size: bodySize * scale, weight: .semibold)
            let gapTop = level == 1 ? 0 : bodySize * 0.45
            let nextY = drawParagraphText(
                text,
                font: font,
                color: Palette.ink,
                in: ctx,
                x: x,
                topY: topY - gapTop,
                width: width,
                minY: minY,
                maxLines: 2
            )
            return nextY - bodySize * 0.45

        case .paragraph(let text):
            let font = makeFont(size: bodySize, weight: .regular)
            let nextY = drawParagraphText(
                text,
                font: font,
                color: Palette.ink,
                in: ctx,
                x: x,
                topY: topY,
                width: width,
                minY: minY,
                maxLines: 4
            )
            return nextY - bodySize * 0.55

        case .quote(let text):
            let font = makeFont(size: bodySize * 0.94, weight: .regular)
            let indent = max(5, 8 * unit)
            let endY = drawParagraphText(
                text,
                font: font,
                color: Palette.secondary,
                in: ctx,
                x: x + indent,
                topY: topY,
                width: max(8, width - indent),
                minY: minY,
                maxLines: 3
            )
            let barHeight = max(bodySize * 0.9, topY - endY - bodySize * 0.2)
            let barWidth = max(1.2, 2.0 * unit)
            let barRect = CGRect(x: x, y: topY - barHeight - bodySize * 0.1, width: barWidth, height: barHeight)
            let barPath = CGPath(
                roundedRect: barRect,
                cornerWidth: barWidth / 2,
                cornerHeight: barWidth / 2,
                transform: nil
            )
            ctx.setFillColor(Palette.quoteBar)
            ctx.addPath(barPath)
            ctx.fillPath()
            return endY - bodySize * 0.55

        case .alert(let kind, let title, let body):
            let colors = Palette.alertColors(for: kind)
            let pad = max(4, 6.5 * unit)
            let titleFont = makeFont(size: bodySize * 0.9, weight: .semibold)
            let bodyFont = makeFont(size: bodySize * 0.92, weight: .regular)
            let innerW = max(8, width - pad * 2)
            let titleH = measureTextHeight(title, font: titleFont, width: innerW, maxLines: 1)
            let bodyH = body.isEmpty ? 0 : measureTextHeight(body, font: bodyFont, width: innerW, maxLines: 2)
            let boxH = pad * 2 + titleH + (bodyH > 0 ? bodySize * 0.25 + bodyH : 0)
            guard topY - boxH >= minY else { return minY }

            let rect = CGRect(x: x, y: topY - boxH, width: width, height: boxH)
            let radius = max(2, 4 * unit)
            ctx.setFillColor(colors.bg)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.fillPath()

            let afterTitle = drawParagraphText(
                title,
                font: titleFont,
                color: colors.accent,
                in: ctx,
                x: x + pad,
                topY: topY - pad,
                width: innerW,
                minY: minY,
                maxLines: 1
            )
            if !body.isEmpty {
                _ = drawParagraphText(
                    body,
                    font: bodyFont,
                    color: Palette.ink,
                    in: ctx,
                    x: x + pad,
                    topY: afterTitle - bodySize * 0.15,
                    width: innerW,
                    minY: minY,
                    maxLines: 2
                )
            }
            return topY - boxH - bodySize * 0.6

        case .task(let checked, let text):
            let font = makeFont(size: bodySize * 0.96, weight: .regular)
            let boxSize = max(3.5, bodySize * 0.88)
            let indent = boxSize + max(3, 4.5 * unit)
            let boxRect = CGRect(x: x, y: topY - boxSize - bodySize * 0.15, width: boxSize, height: boxSize)
            let radius = max(1, boxSize * 0.25)
            let path = CGPath(roundedRect: boxRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            if checked {
                ctx.setFillColor(Palette.accent)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.saveGState()
                ctx.setStrokeColor(Palette.paper)
                ctx.setLineWidth(max(0.8, boxSize * 0.16))
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: boxRect.minX + boxSize * 0.24, y: boxRect.minY + boxSize * 0.48))
                ctx.addLine(to: CGPoint(x: boxRect.minX + boxSize * 0.44, y: boxRect.minY + boxSize * 0.28))
                ctx.addLine(to: CGPoint(x: boxRect.minX + boxSize * 0.78, y: boxRect.minY + boxSize * 0.72))
                ctx.strokePath()
                ctx.restoreGState()
            } else {
                ctx.setStrokeColor(Palette.quoteBar)
                ctx.setLineWidth(max(0.6, boxSize * 0.12))
                ctx.addPath(path)
                ctx.strokePath()
            }
            let nextY = drawParagraphText(
                text,
                font: font,
                color: Palette.ink,
                in: ctx,
                x: x + indent,
                topY: topY,
                width: max(8, width - indent),
                minY: minY,
                maxLines: 2
            )
            return nextY - bodySize * 0.28

        case .bullet(let text):
            let font = makeFont(size: bodySize * 0.96, weight: .regular)
            let dotSize = max(1.8, bodySize * 0.3)
            let indent = dotSize + max(4, 5.5 * unit)
            ctx.setFillColor(Palette.secondary)
            ctx.fillEllipse(
                in: CGRect(
                    x: x + dotSize * 0.3,
                    y: topY - bodySize * 0.72,
                    width: dotSize,
                    height: dotSize
                )
            )
            let nextY = drawParagraphText(
                text,
                font: font,
                color: Palette.ink,
                in: ctx,
                x: x + indent,
                topY: topY,
                width: max(8, width - indent),
                minY: minY,
                maxLines: 2
            )
            return nextY - bodySize * 0.28

        case .code(let lines):
            let codeFont = makeMonospaceFont(size: max(3.6, bodySize * 0.8))
            let pad = max(4, 6 * unit)
            let joined = lines.prefix(5).joined(separator: "\n")
            let innerW = max(8, width - pad * 2)
            let textH = measureTextHeight(joined, font: codeFont, width: innerW, maxLines: 5)
            let boxH = pad * 2 + textH
            guard topY - boxH >= minY else { return minY }

            let rect = CGRect(x: x, y: topY - boxH, width: width, height: boxH)
            let radius = max(2, 4 * unit)
            let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.setFillColor(Palette.surface)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(Palette.border)
            ctx.setLineWidth(max(0.5, 0.7 * unit))
            ctx.addPath(path)
            ctx.strokePath()

            _ = drawParagraphText(
                joined,
                font: codeFont,
                color: Palette.codeInk,
                in: ctx,
                x: x + pad,
                topY: topY - pad,
                width: innerW,
                minY: minY,
                maxLines: 5
            )
            return topY - boxH - bodySize * 0.6

        case .table(let rows):
            guard let header = rows.first, !header.isEmpty else { return topY }
            let colCount = min(3, header.count)
            let rowH = max(7, bodySize * 1.65)
            let shownRows = min(rows.count, 3)
            let totalH = rowH * CGFloat(shownRows)
            guard topY - totalH >= minY else { return minY }

            let tableRect = CGRect(x: x, y: topY - totalH, width: width, height: totalH)
            let headerRect = CGRect(x: x, y: topY - rowH, width: width, height: rowH)
            ctx.setFillColor(Palette.surface)
            ctx.fill(headerRect)
            ctx.setStrokeColor(Palette.border)
            ctx.setLineWidth(max(0.5, 0.6 * unit))
            ctx.stroke(tableRect)

            let colW = width / CGFloat(colCount)
            for rowIndex in 0..<shownRows {
                let rowY = topY - CGFloat(rowIndex) * rowH
                if rowIndex > 0 {
                    ctx.move(to: CGPoint(x: x, y: rowY))
                    ctx.addLine(to: CGPoint(x: x + width, y: rowY))
                    ctx.strokePath()
                }
                let font = makeFont(size: max(3.6, bodySize * 0.82), weight: rowIndex == 0 ? .semibold : .regular)
                let row = rows[rowIndex]
                for col in 0..<colCount {
                    let cellX = x + CGFloat(col) * colW
                    if rowIndex == 0 && col > 0 {
                        ctx.move(to: CGPoint(x: cellX, y: topY))
                        ctx.addLine(to: CGPoint(x: cellX, y: topY - totalH))
                        ctx.strokePath()
                    }
                    let cellText = col < row.count ? cleanInlineSyntax(row[col]) : ""
                    _ = drawParagraphText(
                        cellText,
                        font: font,
                        color: Palette.ink,
                        in: ctx,
                        x: cellX + max(2, 3.5 * unit),
                        topY: rowY - rowH * 0.22,
                        width: max(4, colW - max(4, 7 * unit)),
                        minY: minY,
                        maxLines: 1
                    )
                }
            }
            return topY - totalH - bodySize * 0.6

        case .rule:
            let y = topY - bodySize * 0.4
            ctx.setStrokeColor(Palette.border)
            ctx.setLineWidth(max(0.5, 0.7 * unit))
            ctx.move(to: CGPoint(x: x, y: y))
            ctx.addLine(to: CGPoint(x: x + width, y: y))
            ctx.strokePath()
            return y - bodySize * 0.5
        }
    }

    private static func drawFooter(in ctx: CGContext, size: CGSize, padX: CGFloat, unit: CGFloat) {
        let fadeHeight = max(18, size.height * 0.11)
        let colors =
            [
                CGColor(srgbRed: 0xFD / 255.0, green: 0xFC / 255.0, blue: 0xF9 / 255.0, alpha: 1),
                CGColor(srgbRed: 0xFD / 255.0, green: 0xFC / 255.0, blue: 0xF9 / 255.0, alpha: 0),
            ] as CFArray
        if let space = CGColorSpace(name: CGColorSpace.sRGB),
            let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])
        {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: fadeHeight * 0.35),
                end: CGPoint(x: 0, y: fadeHeight),
                options: [.drawsBeforeStartLocation]
            )
        }

        let ruleY = max(14, size.height * 0.068)
        ctx.setStrokeColor(Palette.border)
        ctx.setLineWidth(max(0.5, 0.6 * unit))
        ctx.move(to: CGPoint(x: padX, y: ruleY))
        ctx.addLine(to: CGPoint(x: size.width - padX, y: ruleY))
        ctx.strokePath()

        let brandFont = makeFont(size: max(5, min(11, 6.8 * unit)), weight: .medium)
        let brandAttrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): brandFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): Palette.accent,
        ]
        let attrStr = NSAttributedString(string: "MiaoYan", attributes: brandAttrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: size.width - padX - lineWidth, y: ruleY - max(8, 10 * unit))
        CTLineDraw(line, ctx)
    }

    // MARK: - CoreText Helpers

    // swiftlint:disable:next function_parameter_count
    private static func drawParagraphText(
        _ text: String,
        font: CTFont,
        color: CGColor,
        in ctx: CGContext,
        x: CGFloat,
        topY: CGFloat,
        width: CGFloat,
        minY: CGFloat,
        maxLines: Int
    ) -> CGFloat {
        guard !text.isEmpty, topY > minY else { return topY }
        let attrString = makeAttributedString(text, font: font, color: color)
        let framesetter = CTFramesetterCreateWithAttributedString(attrString)
        let availableHeight = max(1, topY - minY)
        let frameRect = CGRect(x: x, y: minY, width: width, height: availableHeight)
        let framePath = CGPath(rect: frameRect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), framePath, nil)

        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        guard !lines.isEmpty else { return topY }

        let lineCount = min(lines.count, maxLines)
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        ctx.saveGState()
        ctx.textMatrix = .identity
        var lowestY = topY
        for idx in 0..<lineCount {
            let origin = origins[idx]
            let drawY = minY + origin.y
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            CTLineGetTypographicBounds(lines[idx], &ascent, &descent, &leading)
            ctx.textPosition = CGPoint(x: x + origin.x, y: drawY)
            CTLineDraw(lines[idx], ctx)
            lowestY = min(lowestY, drawY - descent)
        }
        ctx.restoreGState()
        return lowestY
    }

    private static func measureTextHeight(_ text: String, font: CTFont, width: CGFloat, maxLines: Int) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let attrString = makeAttributedString(text, font: font, color: Palette.ink)
        let framesetter = CTFramesetterCreateWithAttributedString(attrString)
        let framePath = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 10000), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), framePath, nil)
        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        guard !lines.isEmpty else { return 0 }
        let count = min(lines.count, maxLines)
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        var descent: CGFloat = 0
        CTLineGetTypographicBounds(lines[count - 1], nil, &descent, nil)
        return max(CTFontGetSize(font) * 1.4, 10000 - origins[count - 1].y + descent)
    }

    private static func makeAttributedString(_ text: String, font: CTFont, color: CGColor) -> CFAttributedString {
        var lineSpacing = CTFontGetSize(font) * 0.34
        let paragraphStyle = withUnsafePointer(to: &lineSpacing) { ptr -> CTParagraphStyle in
            var setting = CTParagraphStyleSetting(
                spec: .lineSpacingAdjustment,
                valueSize: MemoryLayout<CGFloat>.size,
                value: ptr
            )
            return CTParagraphStyleCreate(&setting, 1)
        }
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraphStyle,
        ]
        return NSAttributedString(string: text, attributes: attrs)
    }

    private enum FontWeight {
        case regular
        case medium
        case semibold
    }

    private static func makeFont(size: CGFloat, weight: FontWeight) -> CTFont {
        let name: CFString
        switch weight {
        case .regular: name = "PingFangSC-Regular" as CFString
        case .medium: name = "PingFangSC-Medium" as CFString
        case .semibold: name = "PingFangSC-Semibold" as CFString
        }
        return CTFontCreateWithName(name, size, nil)
    }

    private static func makeMonospaceFont(size: CGFloat) -> CTFont {
        CTFontCreateWithName("Menlo-Regular" as CFString, size, nil)
    }

    // MARK: - Markdown Line Helpers

    private static func parseHeading(_ line: String) -> (Int, String)? {
        var hashes = 0
        for ch in line {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : (hashes, title)
    }

    private static func parseAlertKind(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("[!"), let close = trimmed.firstIndex(of: "]") else { return nil }
        let token = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<close]).lowercased()
        let allowed = ["note", "tip", "important", "warning", "caution"]
        return allowed.contains(token) ? token : nil
    }

    private static func parseTaskItem(_ line: String) -> (Bool, String)? {
        for prefix in ["- [x] ", "- [X] ", "* [x] ", "* [X] "] where line.hasPrefix(prefix) {
            return (true, String(line.dropFirst(prefix.count)))
        }
        for prefix in ["- [ ] ", "* [ ] "] where line.hasPrefix(prefix) {
            return (false, String(line.dropFirst(prefix.count)))
        }
        return nil
    }

    private static func parseListItem(_ line: String) -> String? {
        for prefix in ["- ", "* ", "+ "] where line.hasPrefix(prefix) {
            return String(line.dropFirst(prefix.count))
        }
        if let dotIdx = line.firstIndex(of: "."), dotIdx > line.startIndex {
            let numPart = line[..<dotIdx]
            let afterDot = line.index(after: dotIdx)
            if numPart.allSatisfy(\.isNumber), afterDot < line.endIndex, line[afterDot] == " " {
                return String(line[line.index(after: afterDot)...])
            }
        }
        return nil
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3 else { return false }
        return compact.allSatisfy { $0 == "-" }
            || compact.allSatisfy { $0 == "*" }
            || compact.allSatisfy { $0 == "_" }
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-") && trimmed.contains("|") else { return false }
        return trimmed.allSatisfy { $0 == "|" || $0 == "-" || $0 == ":" || $0 == " " }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func cleanInlineSyntax(_ text: String) -> String {
        var result = text
        // Replace Markdown images ![alt](url) with alt text
        if let regex = try? NSRegularExpression(pattern: #"!\[([^\]]*)\]\([^)]+\)"#) {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1")
        }
        // Replace Markdown links [label](url) with label
        if let regex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]+\)"#) {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1")
        }
        // Strip bold/italic/highlight/strikethrough/inline-code markers cleanly
        for marker in ["**", "__", "==", "~~", "`", "*"] {
            result = result.replacingOccurrences(of: marker, with: "")
        }
        return result.trimmingCharacters(in: .whitespaces)
    }
}
