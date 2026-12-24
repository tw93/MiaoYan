---
name: bug-guard
description: >-
  Pre-merge and pre-release historical bug-class check for MiaoYan, distilled from
  150+ real incidents in `docs/incidents.md`. Use when reviewing a fix or risky
  feature, triaging a regression, turning a recurring defect into a permanent
  `scripts/test_source_gates.py` or XCTest catcher, or auditing whether all
  surface siblings of a change were updated together. Not for open-ended whole-repo
  cleanup (`weekly-audit`) or initial root-cause debugging (`/hunt`).
when_to_use: "防复发, 历史bug检查, 同类问题检查, 回归检查, 补测试case, bug guard, regression guard, check bug classes"
metadata:
  version: "1.0.0"
---

# Bug Guard: Historical Defect Prevention & Regression Catchers

MiaoYan's `docs/incidents.md` records every defect that reached a release or daily build. Almost every regression fell into one of **nine recurring bug classes** documented in [references/bug-classes.md](references/bug-classes.md). Run this skill to verify a change against those classes or to lock a defect permanently so no future edit can reintroduce it.

## Workflow

### 1. Map Touched Files to Recurring Bug Classes

Run `git diff --name-only` (and `python3 scripts/risk_tier.py <paths>`) and open the matching sections of [references/bug-classes.md](references/bug-classes.md):

| Touched area | Mandatory bug classes to check |
|---|---|
| `Business/Storage*`, `Business/Note*`, `Business/Pin*`, `Packages/MiaoYanCore/` | **Class 1** (Unloaded notes, `.icloud` placeholders, symlinks, Trash, `diskState`) |
| `Business/Markdown*`, `Helpers/*Highlighter*`, `Resources/DownView.bundle/`, `Business/HtmlManager*`, `Helpers/WordExport*`, `MiaoYanQuickLook/` | **Class 2** (8-surface Markdown/preview parity) + **Class 3** (Export readiness & offline assets) |
| `Views/EditTextView*`, `Controllers/ViewController+Editor*`, `Helpers/ShortcutTemplate*` | **Class 4** (`publishStorage` owner, `undoManager` brackets, `!hasMarkedText()`, UTF-16 ranges) |
| `Controllers/AppDelegate*`, `Controllers/MainWindow*` | **Class 5** (Cold launch, Handoff, preview/PPT split autosave races) + **Class 7** (macOS version chrome, menu actions) |
| `Views/LocalMedia*`, `Helpers/S3*`, `Helpers/ClipboardManager*`, `Info.plist` | **Class 6** (App Sandbox `file://` confinement, custom schemes, attachment-kind guards) |
| Keystroke / mouse-move / regex / media sizing paths | **Class 8** (O(1) local guard before document scan, atomic regexes, image/video box reservation) |
| `Resources/Localization/`, `Helpers/Localization*`, `project.pbxproj`, `.github/RELEASE_NOTES.md` | **Class 9** (4-locale `.lproj` symmetry, bundle-locale plural formatting, `MARKETING_VERSION == CURRENT_PROJECT_VERSION == tag`) |

If a sibling `MiaoYan-Pro` checkout sits beside this repository and has `.claude/skills/bug-guard/references/mobile-bug-classes.md`, read that file too when checking `MiaoYanMobile/` or shared `Packages/MiaoYanCore/` changes; never quote private mobile paths in this public repository.

### 2. Sibling-Surface Sweep (Never Fix One Site Alone)

Before signing off on any fix, grep for every parallel surface that shares the same assumption:
- **Markdown / Preview**: `EditTextView` highlighter, initial `MiaoYanCommon.renderPage()`, live split patch `MiaoYanCommon.renderBlocks()`, `showNoteInPlace`, `ppt.html`, exported HTML (`cdn.miaoyan.app` compatibility), Word export and Finder Quick Look.
- **Mac Window**: The storyboard main menu and the context menus, `ViewController.handleKeyDown`, and the sidebar (`SidebarProjectView`). There is one main window; the SwiftUI one was removed on 2026-12-24.
- **Storage Walks**: Root notes, unopened nested subfolders (up to `maxDepth = 15`), symlinked library roots (`/tmp` vs `/private/tmp`), `.Name.md.icloud` placeholders, and `Trash` exclusion.
- **Localization**: All 4 translated `.lproj` folders (`zh-Hans`, `zh-Hant`, `ja`, `es`) plus `PBXVariantGroup` entries in `project.pbxproj`.

### 3. Promote Every Real Bug to a Permanent Catcher

Prose rules drift; executable catchers run on every push in 2 seconds. Choose the earliest layer that can fail deterministically on `<Fixed>^`:

1. **Pure logic / text / path / frontmatter / CJK / attachments**: Add a unit test in `Packages/MiaoYanCore/Tests/` (`swift test --package-path Packages/MiaoYanCore`).
2. **Mac model / storage / preview / UI layout**: Add an XCTest in `MiaoYanTests/` (registering any new file at all 4 `project.pbxproj` sites, and running with `PRODUCT_BUNDLE_IDENTIFIER=com.tw93.miaoyan.qa` when `/Applications/MiaoYan.app` is open).
3. **Cross-file wiring / bundle JS-CSS-Swift contracts / locale symmetry / AppKit responder chains**: Add a syntax-aware gate in `scripts/test_source_gates.py` (match code statements or evaluate JS in `node`, never bare commentable substrings). When **two or more incidents** share one structural cause, gate the whole repo rather than one function.
4. **Red-Green Proof & Ledger**:
   - Prove the new test **fails on `<Fixed>^`** (via a detached worktree `git worktree add --detach /tmp/rg-<id> <Fixed>^`) and **passes on `HEAD`**.
   - If the defect reached a release or `/Applications/MiaoYan.app`, add its row to `docs/incidents.md` and run `python3 scripts/check_incidents.py` + `python3 scripts/check_guidance_budget.py` + `python3 -m unittest discover -s scripts -p 'test_*.py'`.
