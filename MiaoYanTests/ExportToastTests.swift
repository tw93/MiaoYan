import XCTest

@testable import MiaoYan

/// The print-operation PDF export hands its file to `saveToDownloadsWithFilename`,
/// which reports the outcome itself once the write has finished. The export's own
/// completion must not report success a second time, before the file exists.
final class ExportToastTests: XCTestCase {
    @MainActor
    func testSuccessfulPrintExportLeavesTheResultToastToTheSave() {
        let host = RecordingExportHost()
        MPreviewView.finishPrintExport(success: true, viewController: host)
        XCTAssertEqual(host.exportStatuses, [])
        XCTAssertEqual(host.dismissCount, 1)
    }

    @MainActor
    func testFailedPrintExportReportsFailureOnce() {
        let host = RecordingExportHost()
        MPreviewView.finishPrintExport(success: false, viewController: host)
        XCTAssertEqual(host.exportStatuses, [false])
    }

    /// A note removed while an export waits leaves the host no note to
    /// export. Each export used to return silently, so nothing told the
    /// host it had ended.
    @MainActor
    func testExportsWithoutANoteFailAndEnd() {
        let host = RecordingExportHost()
        let previousHost = ExportHosts.current
        ExportHosts.current = { host }
        defer { ExportHosts.current = previousHost }
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("miaoyan-export-\(UUID().uuidString)")
        let note = Note(url: dir.appendingPathComponent("gone.md"), with: Project(url: dir, label: "export", isRoot: true))
        let preview = NoLoadPreviewView(frame: CGRect(x: 0, y: 0, width: 400, height: 300), note: note, closure: nil)

        MPreviewView.exportHtml()
        preview.exportPdf()
        preview.exportImage()

        XCTAssertEqual(host.exportStatuses, [false, false, false])
    }

    /// The deck export also clears the print layout flag and leaves the
    /// slides it opened, or the next preview rendered as print pages.
    @MainActor
    func testDeckExportWithoutANoteClearsThePrintLayout() {
        let host = RecordingExportHost()
        let previousHost = ExportHosts.current
        let previousExportPPT = UserDefaultsManagement.isOnExportPPT
        ExportHosts.current = { host }
        UserDefaultsManagement.isOnExportPPT = true
        defer {
            ExportHosts.current = previousHost
            UserDefaultsManagement.isOnExportPPT = previousExportPPT
        }
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("miaoyan-export-\(UUID().uuidString)")
        let note = Note(url: dir.appendingPathComponent("gone.md"), with: Project(url: dir, label: "export", isRoot: true))
        let preview = NoLoadPreviewView(frame: CGRect(x: 0, y: 0, width: 400, height: 300), note: note, closure: nil)

        preview.exportPPTOptimized(awaitingPrintPage: false)

        XCTAssertEqual(host.exportStatuses, [false])
        XCTAssertEqual(host.finishPPTCount, 1)
        XCTAssertFalse(UserDefaultsManagement.isOnExportPPT)
    }

    /// The sandboxed build's save panel can put the file anywhere.
    @MainActor
    func testTheToastNamesDownloadsOnlyForAFileThere() throws {
        let downloads = try XCTUnwrap(FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first)
        XCTAssertEqual(ViewController.exportedMessage(for: downloads.appendingPathComponent("a.pdf")), I18n.str("Saved to Downloads"))
        XCTAssertEqual(ViewController.exportedMessage(for: URL(fileURLWithPath: "/tmp/a.pdf")), I18n.str("Saved"))
    }

    @MainActor
    func testActionToastIsOpaqueAndUsesCustomButtonHighlight() throws {
        XCTAssertEqual(ToastConfiguration.default.opacity, 1.0)
        XCTAssertEqual(Theme.toastBackgroundColor.alphaComponent, 1.0)

        var invoked = false
        let toast = ToastFactory.makeActionToast(message: "Moved to Trash", actionTitle: "Undo") {
            invoked = true
        }
        let button = try XCTUnwrap(toast.subviews.flatMap(\.subviews).compactMap { $0 as? ToastActionButton }.first)
        XCTAssertEqual((button.cell as? NSButtonCell)?.highlightsBy, [])
        button.performClick(nil)
        XCTAssertTrue(invoked)
    }
}

@MainActor
final class RecordingExportHost: ExportHost {
    var exportStatuses: [Bool] = []
    var dismissCount = 0
    var finishPPTCount = 0

    var exportNote: Note? { nil }
    var exportTitle: String { "" }
    func toastPersistent(message: String) {}
    func toastUpdate(message: String) {}
    func toastDismiss() { dismissCount += 1 }
    func toastExport(status: Bool) { exportStatuses.append(status) }
    func toastExported(to url: URL) { exportStatuses.append(true) }
    func endExport() {}
    func finishPPTExport() { finishPPTCount += 1 }
}

@MainActor
private final class NoLoadPreviewView: MPreviewView {
    override func load(note: Note, force: Bool = false, completion: (() -> Void)? = nil) {}
}
