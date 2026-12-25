import Cocoa

/// When `exportFile` last started an export.
@MainActor private var exportFileStartedAt: Date?

// MARK: - Export and Toast Surface
extension ViewController {
    func exportFile(type: String) {
        // A second export while one runs is refused here, before it resets
        // the running one's state: `toastExport` would end that export too
        // and lose its preview restore. After 30s, as `claimExport` allows,
        // a path that never ended cannot refuse every export until relaunch.
        if sessionIsExporting, Date().timeIntervalSince(exportFileStartedAt ?? Date()) < 30 {
            toast(message: I18n.str("Export failed"), style: .failure)
            return
        }
        exportFileStartedAt = Date()
        sessionIsExporting = true
        shouldRestorePreviewAfterExport = false

        if type == "Html" {
            sessionIsExportingHTML = true
            MPreviewView.exportHtml()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self.sessionIsExporting = false
                self.sessionIsExportingHTML = false
            }
            return
        }

        if type == "Word" {
            MPreviewView.exportWord()
            return
        }

        if type == "PDF", !shouldShowPreview, let note = exportNote {
            exportPdfOffscreen(note)
            return
        }

        if !shouldShowPreview {
            enablePreview()
            shouldRestorePreviewAfterExport = true
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            // With no preview nothing would end the export, and every later
            // one would be refused above.
            guard let preview = self.editArea.markdownView else {
                self.toastExport(status: false)
                return
            }
            switch type {
            case "Image":
                preview.exportImage()
            case "PDF":
                preview.exportPdf()
            default:
                break
            }
        }
    }

    /// From the editor the PDF is made from a page of its own, so the window
    /// no longer turns to the preview and back.
    private func exportPdfOffscreen(_ note: Note) {
        toastPersistent(message: "\(I18n.str("Exporting...")) 0%")
        let frame = NSRect(x: 0, y: 0, width: 900, height: 900)
        let window = PdfExportController.makeOffscreenWindow(contentRect: frame)
        let page = MPreviewView(frame: frame, note: note, closure: nil)
        window.contentView = page
        offscreenExport = window
        page.runWhenShowing(note) { [weak page] in page?.exportPdf() }
        page.load(note: note, force: true)
        // A page that never loads would leave the export running for good.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self, weak window] in
            guard let self, let window, self.offscreenExport === window, !MPreviewView.isExporting else { return }
            self.toastDismiss()
            self.toastExport(status: false)
        }
    }

    public func toastExport(status: Bool) {
        toast(message: I18n.str(status ? "Saved" : "Export failed"), style: status ? .success : .failure)
        endExport()
    }

    func toastExported(to url: URL) {
        toast(message: Self.exportedMessage(for: url), actionTitle: I18n.str("Show in Finder")) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        endExport()
    }

    /// Names Downloads only for a file that is there: the sandboxed build's
    /// save panel can put it anywhere.
    static func exportedMessage(for url: URL) -> String {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        let isInDownloads = url.deletingLastPathComponent().standardizedFileURL.path == downloads?.standardizedFileURL.path
        return I18n.str(isInDownloads ? "Saved to Downloads" : "Saved")
    }

    public func endExport() {
        sessionIsExporting = false
        sessionIsExportingPPT = false
        sessionIsExportingHTML = false
        shouldDisablePPTAfterExport = false
        offscreenExport = nil
        if shouldRestorePreviewAfterExport {
            disablePreview()
            shouldRestorePreviewAfterExport = false
        }
    }

    public func toastNoTitle() {
        toast(message: I18n.str("No note has this title"), style: .failure)
    }

    public func toastMoreTitle() {
        toast(message: I18n.str("Several notes share this title. Showing search results"), style: .failure)
    }

    public func toastImageSet(name: String) {
        toast(message: String(format: I18n.str("Install and set up %@ first"), name), style: .failure)
    }
}

extension ViewController: ExportHost {
    var exportNote: Note? { notesTableView.getSelectedNote() }
    var exportTitle: String { titleLabel.stringValue }

    func finishPPTExport() {
        guard shouldDisablePPTAfterExport else { return }
        disableMiaoYanPPT()
        shouldDisablePPTAfterExport = false
    }
}
