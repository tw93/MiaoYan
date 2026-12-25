import AppKit
import MiaoYanCore

extension NSTextStorage: @retroactive @preconcurrency NSTextStorageDelegate {
    @MainActor public func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask != .editedAttributes else { return }
        EditTextView.textEdits &+= 1
        codeLines.textChanged(from: editedRange.location)
        process(textStorage: textStorage, range: editedRange, changeInLength: delta)
    }

    @MainActor private func process(textStorage: NSTextStorage, range editedRange: NSRange, changeInLength delta: Int) {
        guard let note = EditTextView.note, note.isMarkdown() else { return }
        // A whole new text is a note just opened, styled on its way in. The
        // first keys of an empty note look the same but for their length, and
        // without a pass of their own they changed face at the next key.
        let isFirstTyping = delta == textStorage.length && delta <= 16
        guard editedRange.length != textStorage.length || EditTextView.shouldForceRescan || isFirstTyping else { return }

        let isInitialLoad = editedRange.length == textStorage.length && EditTextView.shouldForceRescan

        if shouldScanCompletely(textStorage: textStorage, editedRange: editedRange) {
            if isInitialLoad {
                rescanAllAsync(textStorage: textStorage)
            } else {
                rescanAll(textStorage: textStorage)
            }
            ListHangingIndent.drawStructure(of: textStorage, editing: true)
        } else {
            rescanPartial(textStorage: textStorage, delta: delta, editedRange: editedRange)
            // The lines the highlighter just went over, so a table beside
            // the edited paragraph is drawn again as well.
            let paragraphs = textStorage.mutableString.paragraphRange(for: editedRange)
            TableColumnAligner.align(around: expandedSyntaxContextRange(for: paragraphs, in: textStorage), in: textStorage)
            ListHangingIndent.apply(in: paragraphs, of: textStorage)
        }

        loadImages(in: textStorage, checkRange: editedRange)

        EditTextView.shouldForceRescan = false
        EditTextView.lastRemoved = nil
    }

    @MainActor private func shouldScanCompletely(textStorage: NSTextStorage, editedRange: NSRange) -> Bool {
        if editedRange.length == textStorage.length { return true }

        // Performance: Avoid full scan for inline backticks; still honor forced rescans.
        if EditTextView.shouldForceRescan {
            return true
        }

        let paragraphRange = textStorage.mutableString.paragraphRange(for: editedRange)
        let paragraph = textStorage.mutableString.substring(with: paragraphRange)
        let trimmed = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)

        // Full scan only when a fenced code block marker changes.
        if trimmed.hasPrefix("```") {
            return true
        }
        if EditTextView.lastRemoved == "`", trimmed.hasPrefix("``") {
            return true
        }

        return false
    }

    @MainActor private func rescanAll(textStorage: NSTextStorage) {
        guard let note = EditTextView.note else { return }

        NotesTextProcessor.checkPerformanceLevel(attributedString: textStorage, note: note)

        removeAttribute(.backgroundColor, range: NSRange(0..<textStorage.length))
        removeAttribute(.codeBlock, range: NSRange(0..<textStorage.length))
        removeAttribute(.codeLanguage, range: NSRange(0..<textStorage.length))

        if NotesTextProcessor.shouldUseSimplifiedHighlighting {
            NotesTextProcessor.highlightBasicMarkdown(attributedString: textStorage, note: note)
        } else {
            NotesTextProcessor.highlightMarkdown(attributedString: textStorage, note: note)
        }

        if !NotesTextProcessor.shouldSkipCodeHighlighting {
            NotesTextProcessor.highlightFencedAndIndentCodeBlocks(attributedString: textStorage)
        }
    }

    @MainActor private func rescanAllAsync(textStorage: NSTextStorage) {
        guard let note = EditTextView.note else { return }

        NotesTextProcessor.checkPerformanceLevel(attributedString: textStorage, note: note)

        removeAttribute(.backgroundColor, range: NSRange(0..<textStorage.length))
        removeAttribute(.codeBlock, range: NSRange(0..<textStorage.length))
        removeAttribute(.codeLanguage, range: NSRange(0..<textStorage.length))

        let fullRange = NSRange(0..<textStorage.length)
        textStorage.addAttribute(.font, value: NotesTextProcessor.font, range: fullRange)
        textStorage.addAttribute(.foregroundColor, value: NotesTextProcessor.fontColor, range: fullRange)

        // Apply highlighting synchronously to prevent color flashing when switching notes
        if NotesTextProcessor.shouldUseSimplifiedHighlighting {
            NotesTextProcessor.highlightBasicMarkdown(attributedString: textStorage, note: note)
        } else {
            NotesTextProcessor.highlightMarkdown(attributedString: textStorage, note: note)
        }

        if !NotesTextProcessor.shouldSkipCodeHighlighting {
            NotesTextProcessor.highlightFencedAndIndentCodeBlocks(attributedString: textStorage)
        }
    }

    @MainActor private func rescanPartial(textStorage: NSTextStorage, delta: Int, editedRange: NSRange) {
        if NotesTextProcessor.shouldUseSimplifiedHighlighting {
            let parRange = textStorage.mutableString.paragraphRange(for: editedRange)
            let contextRange = expandedSyntaxContextRange(for: parRange, in: textStorage)
            guard let note = EditTextView.note else { return }
            NotesTextProcessor.highlightBasicMarkdown(attributedString: textStorage, range: contextRange, note: note)
            return
        }

        if NotesTextProcessor.shouldSkipCodeHighlighting {
            highlightParagraph(textStorage: textStorage, editedRange: editedRange)
            return
        }

        guard delta == 1 || delta == -1 else {
            highlightMultiline(textStorage: textStorage, editedRange: editedRange)
            return
        }

        let parRange = textStorage.mutableString.paragraphRange(for: editedRange)

        if editedRange.location < textStorage.length,
            textStorage.attribute(.codeBlock, at: editedRange.location, effectiveRange: nil) != nil
        {
            let language = textStorage.attribute(.codeLanguage, at: editedRange.location, effectiveRange: nil) as? String
            NotesTextProcessor.highlightCode(attributedString: textStorage, range: parRange, language: language)
            return
        }

        if let fencedRange = NotesTextProcessor.getFencedCodeBlockRange(paragraphRange: parRange, string: textStorage) {
            textStorage.removeAttribute(.backgroundColor, range: parRange)
            textStorage.removeAttribute(.markHighlight, range: parRange)
            highlight(textStorage: textStorage, fencedRange: fencedRange, parRange: parRange, delta: delta, editedRange: editedRange)

            if delta == 1,
                textStorage.mutableString.substring(with: editedRange) == "\n",
                textStorage.length >= fencedRange.upperBound + 1,
                textStorage.attribute(.backgroundColor, at: fencedRange.upperBound, effectiveRange: nil) != nil
            {
                textStorage.removeAttribute(.backgroundColor, range: NSRange(location: fencedRange.upperBound, length: 1))
            }
        } else {
            highlightParagraph(textStorage: textStorage, editedRange: editedRange)
        }
    }

    @MainActor private func highlight(textStorage: NSTextStorage, fencedRange: NSRange, parRange: NSRange, delta: Int, editedRange: NSRange) {
        let code = textStorage.mutableString.substring(with: fencedRange)
        let language = NotesTextProcessor.getLanguage(code)
        NotesTextProcessor.highlightCode(attributedString: textStorage, range: parRange, language: language)
    }

    @MainActor private func highlight(textStorage: NSTextStorage, indentedRange: [NSRange], intersectedRange: NSRange, editedRange: NSRange) {
        let parRange = textStorage.mutableString.paragraphRange(for: editedRange)
        let checkRange = intersectedRange.length < 500 ? intersectedRange : parRange
        NotesTextProcessor.highlightCode(attributedString: textStorage, range: checkRange)
    }

    @MainActor private func highlightParagraph(textStorage: NSTextStorage, editedRange: NSRange) {
        let codeTextProcessor = CodeTextProcessor(textStorage: textStorage)
        var parRange = textStorage.mutableString.paragraphRange(for: editedRange)
        let paragraph = textStorage.mutableString.substring(with: parRange)

        if paragraph.count == 2,
            textStorage.attributedSubstring(from: parRange).attribute(.backgroundColor, at: 1, effectiveRange: nil) != nil
        {
            if let ranges = codeTextProcessor.getCodeBlockRanges(parRange: parRange) {
                let invalidateBackgroundRange =
                    ranges.count == 2
                    ? NSRange(ranges.first!.upperBound..<ranges.last!.location)
                    : parRange

                textStorage.removeAttribute(.backgroundColor, range: invalidateBackgroundRange)
                for range in ranges {
                    NotesTextProcessor.highlightCode(attributedString: textStorage, range: range)
                }
            }
        } else {
            textStorage.removeAttribute(.backgroundColor, range: parRange)
        }
        textStorage.removeAttribute(.codeBlock, range: parRange)
        textStorage.removeAttribute(.codeLanguage, range: parRange)

        // Proper paragraph scan for two line markup "==" and "--"
        let prevParagraphLocation = parRange.lowerBound - 1
        if prevParagraphLocation > 0, paragraph.starts(with: "==") || paragraph.starts(with: "--") {
            let prev = textStorage.mutableString.paragraphRange(for: NSRange(location: prevParagraphLocation, length: 0))
            parRange = NSRange(location: prev.lowerBound, length: parRange.upperBound - prev.lowerBound)
        }

        guard let note = EditTextView.note else { return }
        let contextRange = expandedSyntaxContextRange(for: parRange, in: textStorage)
        NotesTextProcessor.highlightMarkdown(attributedString: textStorage, paragraphRange: contextRange, note: note)
        NotesTextProcessor.checkBackTick(styleApplier: textStorage, paragraphRange: contextRange)
    }

    @MainActor private func highlightMultiline(textStorage: NSTextStorage, editedRange: NSRange) {
        let parRange = textStorage.mutableString.paragraphRange(for: editedRange)
        let contextRange = expandedSyntaxContextRange(for: parRange, in: textStorage)

        if NotesTextProcessor.shouldSkipCodeHighlighting {
            guard let note = EditTextView.note else { return }
            textStorage.removeAttribute(.codeBlock, range: contextRange)
            textStorage.removeAttribute(.codeLanguage, range: contextRange)
            NotesTextProcessor.highlightMarkdown(attributedString: textStorage, paragraphRange: contextRange, note: note)
            NotesTextProcessor.checkBackTick(styleApplier: textStorage, paragraphRange: contextRange)
            return
        }

        if let fencedRange = NotesTextProcessor.getFencedCodeBlockRange(paragraphRange: parRange, string: textStorage) {
            let code = textStorage.mutableString.substring(with: fencedRange)
            let language = NotesTextProcessor.getLanguage(code)
            NotesTextProcessor.highlightCode(attributedString: textStorage, range: parRange, language: language)
        } else {
            guard let note = EditTextView.note else { return }
            textStorage.removeAttribute(.codeBlock, range: contextRange)
            textStorage.removeAttribute(.codeLanguage, range: contextRange)
            NotesTextProcessor.highlightMarkdown(attributedString: textStorage, paragraphRange: contextRange, note: note)
            NotesTextProcessor.checkBackTick(styleApplier: textStorage, paragraphRange: contextRange)
        }
    }

    @MainActor private func expandedSyntaxContextRange(for range: NSRange, in textStorage: NSTextStorage) -> NSRange {
        guard textStorage.length > 0 else { return NSRange(location: 0, length: 0) }

        var lowerBound = range.location
        var upperBound = range.upperBound
        let maxParagraphExpansion = 8

        if lowerBound > 0 {
            for _ in 0..<maxParagraphExpansion {
                guard lowerBound > 0 else { break }
                let previousParagraph = textStorage.mutableString.paragraphRange(for: NSRange(location: lowerBound - 1, length: 0))
                let paragraphText = textStorage.mutableString.substring(with: previousParagraph)
                if isSyntaxBoundaryParagraph(paragraphText) {
                    break
                }
                lowerBound = previousParagraph.location
            }
        }

        if upperBound < textStorage.length {
            for _ in 0..<maxParagraphExpansion {
                guard upperBound < textStorage.length else { break }
                let nextParagraph = textStorage.mutableString.paragraphRange(for: NSRange(location: upperBound, length: 0))
                let paragraphText = textStorage.mutableString.substring(with: nextParagraph)
                if isSyntaxBoundaryParagraph(paragraphText) {
                    break
                }
                upperBound = nextParagraph.upperBound
            }
        }

        return NSRange(location: lowerBound, length: max(0, upperBound - lowerBound))
    }

    private func isSyntaxBoundaryParagraph(_ paragraph: String) -> Bool {
        let trimmed = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed.hasPrefix("```")
    }

    // Critical: Mark this function as @MainActor and remove Task dispatching
    @MainActor
    private func loadImages(in textStorage: NSTextStorage, checkRange: NSRange) {
        var start = checkRange.lowerBound
        var finish = checkRange.upperBound

        if checkRange.upperBound < textStorage.length {
            finish = checkRange.upperBound + 1
        }
        if checkRange.lowerBound > 1 {
            start = checkRange.lowerBound - 1
        }

        let affectedRange = NSRange(location: start, length: finish - start)

        textStorage.enumerateAttribute(.attachment, in: affectedRange, options: []) { value, range, _ in
            guard let attachment = value as? NSTextAttachment else { return }

            // Paragraph style: Get and set directly on main thread
            let paragraph = NSTextStorage.getParagraphStyle()
            textStorage.addAttribute(.paragraphStyle, value: paragraph, range: range)

            // Image: Call directly on main thread (assuming loadImage is @MainActor)
            let imageKey = NSAttributedString.Key(AppIdentifier.imageURLKey)
            if let url = textStorage.attribute(imageKey, at: range.location, effectiveRange: nil) as? URL {
                loadImage(attachment: attachment, url: url, range: range)
            }
        }
    }
}

extension NSTextStorage {
    @MainActor private static let codeLinesByStorage = NSMapTable<NSTextStorage, CodeLines>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    /// Where this text's fences and formulas stand, kept from one key to the
    /// next. The delegate above reports the edits, so a storage without it
    /// starts afresh; an edit still inside `beginEditing` has not reached the
    /// delegate and is taken from `editedRange`.
    @MainActor var codeLines: CodeLines {
        guard delegate === self else { return CodeLines() }
        let known = Self.codeLinesByStorage.object(forKey: self) ?? CodeLines()
        Self.codeLinesByStorage.setObject(known, forKey: self)
        if editedMask.contains(.editedCharacters) { known.textChanged(from: editedRange.location) }
        return known
    }
}
