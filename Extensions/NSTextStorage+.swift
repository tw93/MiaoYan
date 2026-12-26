import AppKit
import Foundation

extension NSTextStorage {

    // Read line height/spacing config, return paragraph style → UI state, main thread safe
    @MainActor
    public static func getParagraphStyle() -> NSMutableParagraphStyle {
        editorParagraphStyle(fontSize: UserDefaultsManagement.fontSize)
    }

    @MainActor
    static func editorParagraphStyle(fontSize: Int) -> NSMutableParagraphStyle {
        let paragraphStyle = NSMutableParagraphStyle()
        let editorLineHeight = UserDefaultsManagement.editorLineHeight
        let editorLineSpacing = UserDefaultsManagement.editorLineSpacing
        let lineHeight = CGFloat(editorLineHeight * CGFloat(fontSize)) + editorLineSpacing

        paragraphStyle.alignment = .left
        paragraphStyle.lineSpacing = editorLineSpacing
        paragraphStyle.lineHeightMultiple = editorLineHeight
        paragraphStyle.maximumLineHeight = lineHeight
        paragraphStyle.minimumLineHeight = lineHeight

        return paragraphStyle
    }

    // Batch apply paragraph style → modify attributed text properties, main thread
    @MainActor
    public func updateParagraphStyle() {
        guard length > 0 else { return }
        addAttribute(.paragraphStyle, value: NSTextStorage.getParagraphStyle(), range: NSRange(location: 0, length: length))
    }
}
