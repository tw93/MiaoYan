# MiaoYan Recurring Bug Classes (`docs/incidents.md` I-01..I-159)

Distilled from every recorded incident in `tw93/MiaoYan`. Check the matching class whenever a change touches its files.

## Class 1: Storage, Unloaded Notes, `.icloud` Placeholders, Symlinks & Trash
*Representative incidents: I-04, I-05, I-06, I-26, I-27, I-63, I-77, I-78, I-88, I-90, I-96, I-109, I-115, I-121, I-128, I-144, I-149, I-150, I-151, I-154*
- **Unloaded bodies & nested folders**: `note.content` is empty until a note is opened. Any library-wide feature (Clean Unused Attachments, wikilink/backlink scan, rename link rewrite, guide seed check) must read unloaded files from disk off the main thread rather than trusting `note.content`, and must walk nested subfolders (without requiring a parent folder to have its own `i/`).
- **Fail closed on unreadable / iCloud state**: A note with `loadFailed == true` must never save an empty buffer over disk. Placeholder files are named `.Name.md.icloud` / `.img.png.icloud` (leading dot): treat them as existing notes/attachments during collision checks and abort destructive cleanups when any note or folder cannot be read.
- **Symlinks & path matching**: Normalize `registeredPaths` and `rootPrefix` with `resolvingSymlinksInPath().path`, check `isSymbolicLinkKey` directly when distinguishing links from real children under a symlinked library root, and never test Trash membership with `path.contains("Trash")`.
- **Save & move safety**: Flush pending 1.5s debounced saves before moving/renaming a note or folder; preserve `Note.diskState` (`FileStamp` taken *before* reading bytes) so external edits are backed up to `.miaoyan-conflicts` rather than overwritten; never retain unopened saved notes in the resident set.

## Class 2: Eight-Surface Markdown & Preview Parity
*Representative incidents: I-12, I-22, I-23, I-41, I-51, I-52, I-53, I-64, I-67, I-97, I-105, I-114, I-120, I-125, I-129, I-141, I-155*
- MiaoYan processes Markdown across **8 surfaces**: (1) `MarkdownRuleHighlighter` in the editor, (2) initial `MiaoYanCommon.renderPage()`, (3) live split patch `MPreviewView.buildUpdateScript` + `MiaoYanCommon.renderBlocks()`, (4) `showNoteInPlace`, (5) `ppt.html`, (6) exported HTML (`cdn.miaoyan.app`), (7) Word export and (8) Finder Quick Look, which has its own renderer.
- Every post-render step added to `renderPage()` must also be wired in `renderBlocks(nodes)` (`LivePreviewAndSandboxConfinementGateTests`).
- Never delete or rename a global method on `MiaoYanCommon`, `ThemeConfig`, `ThemeColors`, `DiagramHandler`, or `MiaoYanTOC` without checking `index.html`, `ppt.html`, Swift `evaluateJavaScript` callers, and exported HTML backward compatibility (`PreviewAndBundleContractGateTests`).
- Task lists (`ul.cb`) strip default bullets: plain `- item` siblings inside a task list need `li.cb-plain` so their disc and text indent stay intact (`I-155`).

## Class 3: Export & Offscreen WebKit Readiness, Theme Isolation & PDF Post-Processing
*Representative incidents: I-03, I-14, I-24, I-32, I-34, I-38, I-39, I-40, I-66, I-83, I-99, I-101, I-106, I-108, I-134, I-135, I-136, I-137, I-138, I-139*
- Offscreen export `WKWebView`s do not tick `requestAnimationFrame` reliably and render `<video>` elements blank unless swapped to a first-frame poster first (`VideoPoster`).
- Never wait a fixed sleep before PDF/PNG capture: poll explicit DOM readiness attributes (images decoded, Mermaid/Markmap/PlantUML `data-diagram-pending` cleared, fonts ready), and omit still-loading remote images at deadline rather than printing a grey loading box.
- Force light appearance (`NSAppearance(named: .aqua)`) on export views so dark mode never bleeds onto exported paper.
- Never interpolate Swift strings into JS backtick template literals (`` `\( ``); quote via `HtmlManager.jsStringLiteral`. Isolate CSS `:has()` in its own rule so older WebKit does not drop sibling selectors.
- After touching PDF export, verify well-formed streams, clickable internal/external links, outline bookmarks, and CJK `ToUnicode` copy-paste (`⼀⻚` Kangxi radical trap).

## Class 4: Editor Buffer Ownership, Undo Registration & UTF-16 / IME Safety
*Representative incidents: I-02, I-10, I-21, I-36, I-37, I-56, I-69, I-70, I-71, I-87, I-91, I-117, I-118, I-122, I-124, I-126, I-143, I-157*
- Wholesale buffer loads go exclusively through `EditTextView.publishStorage(_:owner:)` (and clear `undoManager` on disk reload); saves check `storageNote` via `saveTextStorageContent(to:)` (`EditorBufferOwnershipAndUndoGateTests`).
- Programmatic text edits must never mutate `textStorage` while `hasMarkedText()` is true (breaks CJK IME composition) and must wrap `replaceCharacters` in `shouldChangeText(in:replacementString:)` + `didChangeText()`.
- Compute all `NSRange` offsets on `NSString.length` (UTF-16), never `String.count` or lowercased strings whose UTF-16 length can change (`İ`).

## Class 5: Cold Launch, Mode Transitions, Handoff & Split-View Autosave Races
*Representative incidents: I-09, I-11, I-29, I-61, I-68, I-72, I-73, I-81, I-82, I-89, I-92, I-111, I-130, I-147, I-152, I-153, I-158*
- Clear transient modes (`singleMode`) before loading the library at launch and on quit (`SingleModeGateTests`), and never let `NSSplitView` autosave collapsed presentation/preview pane widths across quit.
- Size preview views from `previewScrollView ?? editAreaScroll` (`PreviewFrameGateTests`), restore editor scroll *after* `refillEditArea` (`PreviewRoundTripGateTests`), and gate preview scroll commands behind `runWhenShowing(note)` (`PreviewShowsTheNoteGateTests`).
- Cold-launch Finder opens, `miaoyan://` URL routes, and Handoff continuations must resolve nested folders, keep `+` literal in paths while decoding `+` as space only in title/query parameters, and avoid showing an empty window before the target note is selected.

## Class 6: App Sandbox Confinement, Offline Assets & Uploader Boundaries
*Representative incidents: I-25, I-30, I-35, I-43, I-44, I-58, I-79, I-98, I-100, I-102, I-107, I-110, I-127, I-145, I-146, I-148*
- Never pass `"/"` to `loadFileURL(..., allowingReadAccessTo:)` or emit raw `file://` media URLs into preview HTML; serve local media through `miaoyan-file://` confined to `Storage.libraryRoot` (falling back to default storage root when `UserDefaults` has no custom `storageUrl`).
- Bundled CSS/JS (`DownView.bundle`) must stay 100% offline with zero external font or script CDN URLs (`PreviewAndBundleContractGateTests`).
- Guard `UInt`/`Int` byte-range math against `0 - 1` underflow on 0-byte files, and route non-image files (`AttachmentFile`) around image-only uploaders.

## Class 7: AppKit / macOS Version Chrome & Storyboard-to-Shell Parity
*Representative incidents: I-07, I-08, I-13, I-15, I-28, I-42, I-46, I-50, I-54, I-55, I-57, I-65, I-74, I-80, I-119, I-131, I-132, I-133, I-142, I-156, I-159*
- Every `Main.storyboard` menu action must be handled in both the Storyboard window and `ShellWindowController` (`MenuParityAndSwiftPunctuationGateTests`).
- Local `NSEvent` key monitors must end by returning `event` (`KeyMonitorGateTests`).
- Use `NotesTextProcessor.markupFont` (`en` system font) for `[` `]` delimiters (`MarkupFontGateTests`), keep scrollers `.overlay` when external mice attach, and escape full-width punctuation as `\u{FF0C}` etc. in production Swift literals.

## Class 8: Keystroke / Hover Hot Paths & Media Box Stability
*Representative incidents: I-16, I-17, I-18, I-19, I-62, I-75, I-84, I-93, I-94, I-103, I-104, I-116*
- Run O(1) line/character checks before scanning document prefixes on keystrokes or mouse moves, bound regex quantifiers so long runs of `/` or `../` stay linear, never read video/image bytes synchronously on the main thread, and delay pending-image grey placeholders so cached images never flash.

## Class 9: Localization Symmetry, Plural Locale & Release Triplet
*Representative incidents: I-01, I-60, I-76, I-113, I-123, I-140*
- Never call `String.localizedStringWithFormat` or discard region preferences with `Locale(identifier:)`; use `I18n.str` / `I18n.count` (`CountedStringLocaleGateTests`).
- Keep `zh-Hans`, `zh-Hant`, `ja`, and `es` `.lproj` key sets and `project.pbxproj` `PBXVariantGroup` entries in lockstep (`LocalizationSymmetryGateTests`).
- Keep `MARKETING_VERSION == CURRENT_PROJECT_VERSION == V-tag` across all targets.
