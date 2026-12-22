# MiaoYan Agent Guide

> Claude Code and Codex (and any other agent reading `AGENTS.md`) share this
> single file; there is no `CLAUDE.md`.
>
> Claude-specific assets:
> - 全局规则: `~/.claude/CLAUDE.md`
> - Swift 通用规则: `~/.claude/rules/swift.md` (项目级补充 `.claude/rules/swift.md`)
> - 项目 skill: `.claude/skills/weekly-audit` (全面体检, 记录在 `docs/weekly-audit.md`), `.claude/skills/bug-guard` (历史缺陷防复发与门禁沉淀); 发版规则见 `.claude/rules/release.md`

## Project

MiaoYan is a lightweight Markdown editor built with Swift. This open-source repository is the only Mac codebase and is actively developed (maintainer, 2026-10-11, reversing the 2026-09-28 maintenance-only split): every Mac feature and fix lands here first. The Mac app is moving from an AppKit shell to a SwiftUI one while keeping its AppKit editor and preview. The iPhone and iPad app and the App Store packaging live in the private `tw93/MiaoYan-Pro`, which merges this repository's `main` to build the App Store Mac app; nothing is pushed from that repository to this one. The App Store edition is the recommended one: a free download with five free notes to write, then one unlock for iPhone, iPad and Mac; the Mac app stays free and unlimited here.

## Repository Map

- `Controllers/` - view controllers and window controllers.
- `Views/` - UI components.
- `Business/` - models and business logic.
- `Helpers/` - utilities and services.
- `Extensions/` - Swift extensions.
- `MiaoYanQuickLook/` - the Finder Quick Look extension, with its own Markdown renderer.
- `Resources/` - bundled resources.
- `Shell/` - the SwiftUI main window in progress (`-MiaoYanShell YES`), see `.claude/rules/shell.md`.
- `MiaoYan.xcodeproj/` - Xcode project and version settings.
- `Package.swift` - a reference list of the Swift package dependencies; no Xcode project reads it, the real package references live in `project.pbxproj`.
- `Packages/MiaoYanCore/` - local Swift package with the logic the Mac app and the iPhone app in MiaoYan-Pro must agree on (frontmatter, search matching, note text decoding, list-row and card previews, list row dates, the first-run guide, the keys that edit a list or a table, line kinds and block inserts for the iPhone insert bar, where a dropped file lands, pins through iCloud, CJK emphasis, attachment names and links, the attachment links Clean Unused Attachments keeps, version history files and line changes), with its own tests (`swift test --package-path Packages/MiaoYanCore`). It imports Foundation only; a change here reaches the iPhone app when Pro merges `main`, so keep its API stable.
- `scripts/` - local build, release, and project maintenance scripts.
- `scripts/release-ci/` - release note rendering, appcast, notarization, and package helpers.
- `skills/miaoyan/` - published Agent Skill (tracked) describing MiaoYan's Markdown, PPT, and `miao` CLI surfaces to outside agents; it restates product syntax, so it drifts when those surfaces change. `.claude-plugin/marketplace.json` lists it as a Claude Code plugin (`/plugin install miaoyan --marketplace tw93/MiaoYan`, checked with `claude plugin validate .`); it names no version, so an install follows the repository's commits rather than a number that goes stale between releases.
- `.github/RELEASE_NOTES.md` - public release note source for GitHub release and appcast body generation.
- `.github/workflows/` - holds `ci.yml` only; release builds are not driven by a tracked release workflow.
- `vercel.json` - `main` is also deployed as static files to `cdn.miaoyan.app` (Vercel project `miao-yan`, team Faberon), because exported HTML sets `<base href>` to `https://cdn.miaoyan.app/Resources/DownView.bundle/` (`HtmlManager.cdnBaseURL`), and YouTube frames in the live preview load `PreviewMedia.youTubeRelay` (`DownView.bundle/youtube.html`) from the same host; keep those paths stable. The file only adds `X-Robots-Tag: noindex`, since search engines were indexing that host's listing of this repository.

## Commands

```bash
xcodebuild -project MiaoYan.xcodeproj -scheme MiaoYan -configuration Debug build
xcodebuild clean
xcodebuild test -project MiaoYan.xcodeproj -scheme MiaoYan -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO
swiftlint lint --strict
swift-format lint --recursive . --strict   # --strict is what CI runs; without it a local pass can still fail CI
swift test --package-path Packages/MiaoYanCore
python3 scripts/check_incidents.py      # docs/incidents.md rows hold
python3 scripts/check_guidance_budget.py # guidance sizes, rule globs and routing hold
python3 scripts/risk_tier.py [path ...]  # extra gates a change needs, from its paths
bash scripts/build.sh
python3 scripts/ui_script.py run|compare ...   # scripted runs and captures of a Debug build, see scripts/ui_scripts/README.md
ruby scripts/add_tests_target.rb     # only when re-wiring MiaoYanTests after pbxproj reset
```

Use the narrowest relevant command first. Full app builds are the default verification for Swift or project changes.

The Xcode project uses classic pbxproj groups (no filesystem-synchronized
groups). Adding a new source file requires manual registration at 4 sites in
`MiaoYan.xcodeproj/project.pbxproj`: a `PBXBuildFile` entry, a
`PBXFileReference` entry, the owning group's `children` list, and the target's
`PBXSourcesBuildPhase` files list. Mimic an existing sibling entry and use a
fresh unique 24-hex ID for each new object.

## CI

`.github/workflows/ci.yml` runs on every PR and push to `main`, except one that touches only the README files, the agent guides, `skills/**`, `.claude/**` or the other docs in its `paths-ignore` (a README-only push starts no run; a tag push always runs):

- macOS Debug build, then `xcodebuild test` for the unit suite (no signing required), then `swift test` for `Packages/MiaoYanCore`
- SwiftLint and swift-format, both `--strict`, so any warning is a merge gate
- Release-notes rendering smoke (`scripts/release-ci/notes_to_html.sh` and
  `render_release_body.sh`) so a broken `.github/RELEASE_NOTES.md` is caught
  before release time, not during it
- The same job checks that the Chinese and English release-note lists have
  the same number of items, and runs `bash -n` plus `shellcheck -S error` on
  `scripts/*.sh`, `scripts/release-ci/*.sh` and `scripts/miaoyan`. ShellCheck
  does not flag a helper called before its definition (the install.sh `warn`
  bug), so keep script helpers at the top.
- Review gates: `scripts/check_incidents.py` on full history, plus
  `python3 -m unittest discover -s scripts -p 'test_*.py'`, which runs every
  `scripts/test_*.py` (the unit tests of `check_incidents.py`, `risk_tier.py`
  and the other scripts; `test_guidance_budget.py` runs `check_guidance_budget.py`:
  every rule under a 140k cap, AGENTS.md held to a ceiling that only moves
  down, every `paths:` glob live, every rule named here). CI skips a push that
  changes only AGENTS.md or `.claude/**`, so run the gate before committing
  guidance; the next code push checks the whole tree again
- On tag pushes (`V*`): version-triplet consistency check
  (`MARKETING_VERSION == CURRENT_PROJECT_VERSION == tag`) to prevent the
  V3.5.1 / #524 incident recurrence

CI runs on macOS 15, where AppKit lays some views out differently from the
local macOS 27: a test that measures a system layout (an `NSAlert` accessory)
guards with `#available` and `XCTSkip` for the system it was measured on, as
`testTheSheetsFieldsStartWhereItsTextStarts` does after failing there once.
CI builds with Xcode 16.3 (Swift 6.1), whose concurrency checks are stricter
than the local Xcode 27: reading a main-actor static from a nonisolated
override, sending `self` into `Task.detached`, or a test calling a helper of a
type inferred `@MainActor` (anything conforming to `WKScriptMessageHandler`)
builds locally and fails there. After every push, read the run's result with
`gh run view`; CI failed unnoticed for a whole batch in 2026-10. A test of the
1.5s save debounce must let the timer fire on its own: `flushPendingSave`
writes current content and hides a queued stale write.

CI does NOT run the notarization or Sparkle signing scripts; those need
maintainer-managed signing keys and run only on the maintainer's machine.

## Error Reporting

`AppDelegate.trackError` is the single funnel for runtime errors:

- DEBUG: still prints to stdout (kept for Xcode console workflow).
- RELEASE: routes through `Helpers/Diagnostics.swift`, which writes a
  `.fault` os_log entry plus a JSON-line ring buffer at
  `~/Library/Logs/MiaoYan/diagnostics.log` (50 entries max).
- Users can attach the diagnostics log to bug reports without us running an
  analytics SDK (local-first stance).

When wiring a new failure path, call `AppDelegate.trackError(error, context:)`
rather than `print(...)` or silently swallowing with `try?`. The `context`
string is the only breadcrumb the maintainer has when triaging.

## 产品偏好

- **付费用户视角**: 默认按 App Store 付费版的精致度做。每次视觉 / 交互改动思考"对得起付费用户吗"。能精致一分就精致一分。
- **设计参考**: UI / CSS 抄不出来时去看 `~/www/weekly` 和 `~/www/tw93.github.io`, 那里有维护者已经满意的样式。不要凭空发挥。
- **目标视觉风格**: macOS 26 风格的 sidebar (玻璃态、透明、SF Symbols 最新一代) 是长期方向, 不是经典 Big Sur 风格。
- **不要再提议整套 macOS 26 / Liquid Glass 重设计**。一次实机改造 (侧栏换原生 `.sidebar` 半透明材质 + 选中态改强调色玻璃 pill + 图标整体迁 SF Symbols + 自绘 pill `ChromeToolbarButton`) 已被维护者否决, 原话"还不如之前好看, 不强求这个"。要打磨侧栏 / 按钮就在现有不透明设计上做小步增量: 间距、对齐、hover、focus、字重。不要整体换材质或换图标体系, 除非维护者在当前回合明确要求。
- **cmd-数字快捷键已占满 0-5**, 不要冲突: 1 侧栏, 2 笔记列表, 3 Toggle Preview, 4 Toggle Presentation, 5 TOC, 0 Actual Size。`⌘\` 只给 Toggle Split View, 用户已经记住了, 不要改; Window 菜单的 Main Window 原先也绑 `⌘\`, 被分栏抢先从来触发不了, 2026-10-11 改为 `⌥⌘0`。新增前先 `grep 'keyEquivalent="N"' Resources/Localization/Base.lproj/Main.storyboard` 核对, 绑定只存在于 storyboard, 代码里没有 keyBindings 表。

## Working Rules

- Prefer `AppEnvironment.current.<service>` over direct singleton access in
  new code. The SwiftLint `no_direct_singleton_in_new_code` rule is `severity: warning`
  in `.swiftlint.yml`, but CI runs `swiftlint lint --strict`, which promotes it
  to a merge gate. Existing call sites are grandfathered.
- Keep file writes scoped to user documents or app-controlled locations.
- Do not add network calls, shell execution, or broad file access without clear user need.

## Investigation Order

When scope is incomplete, start with `ARCHITECTURE.md`, the real top-level dependency map.

## Where the detail lives

Claude Code loads each `.claude/rules/*.md` when a file matching its `paths:` is read. On another runtime, read the matching file before working there. A session started here never loads the guide or rules of the sibling `MiaoYan-Pro` checkout, so read its `AGENTS.md` and the rule for the area by hand before iPhone, iPad, App Store or price work. A new rule goes in the file for its area, and this file only takes what a conversation can trigger without reading a file.

- `.claude/rules/testing.md`: read before adding a test; a green exit code does not prove the new test ran, and a local test command needs extra flags.
- `.claude/rules/shell.md`: SwiftUI shell, sidebar, colour.
- `.claude/rules/storage.md`: read before changing anything that moves or deletes a note, folder or attachment.
- `.claude/rules/preview.md`: preview, Mermaid, PDF and PNG export, frontmatter, fonts.
- `.claude/rules/editor.md`: editor, key handling, search, menus, `.lproj`, where a dropped file lands, image upload (the S3 / R2 network path and its Keychain secret).
- `.claude/rules/visual.md`: read before changing the app icon, the settings window, a confirmation dialog or the README's first picture.
- `.claude/rules/release.md`: read before any release or release note, including the version-triplet rule (V3.5.1 / #524) that the CI tag check cites.

## Verification

- UI or interaction fixes: launch the built app and exercise the changed flow before reporting done; `scripts/ui_script.py` does it on a scratch library without the mouse or focus, and `compare` checks two builds capture for capture (two builds that share the `com.tw93.miaoyan.qa` bundle id share the `wkPreview` copy of `DownView.bundle`, which is refreshed only from a newer file, so clear that folder when switching between them, or the page runs the other build's scripts); a green build is not visual proof. If the first fix attempt does not hold, stop guessing and add `#if DEBUG` runtime logging to capture evidence before the next code change.
- Handing a change to the maintainer to test (maintainer, 2026-10-25): replace the installed `/Applications/MiaoYan.app` with the new build without asking, because that copy is both the maintainer's daily app and the test build. Build Release with the project's own signing (`xcodebuild -project MiaoYan.xcodeproj -scheme MiaoYan -configuration Release -derivedDataPath <scratch> build`), check it with `codesign --verify --deep --strict`, quit the running copy through `osascript -e 'tell application id "com.tw93.miaoyan" to quit'` (its normal quit saves notes; never kill it), move the old bundle to the Trash under a distinct name so it can be restored, `ditto` the new one in, reopen it, and report the commit it was built from. The build is Developer ID signed but not notarized, which is fine on this Mac because a local copy carries no quarantine flag; notarized packages for users still come from `scripts/build.sh`.
- Release or signing changes: verify version alignment and inspect the relevant repository script; do not assume a tracked `release.yml` exists.
- Release note changes: inspect `.github/RELEASE_NOTES.md` and the affected `scripts/release-ci/` renderer.
- Export changes: verify Mermaid, images, PDF pagination, and async readiness behavior together.
- Incidents and risk: a fix for a defect that reached users in a release or the maintainer's daily build (`/Applications/MiaoYan.app`) adds its `docs/incidents.md` row in the same commit (or the docs commit right after it, when the row has to name the fix's own hash), naming the earliest layer that should have caught it and the test or CI job that catches it now; `scripts/check_incidents.py` fails a row whose commits, layer or catcher do not hold, and a defect with no catcher gets a test red on the old code or stays out of the table. The verification a change needs follows its paths, not its author: `scripts/risk_tier.py` names the extra gates for release, installer, note-writing, sync, export and shared-core paths (pass your own files when the worktree holds other work), and a commit in the release or notes tier says in its body how it was verified and how to revert it.
