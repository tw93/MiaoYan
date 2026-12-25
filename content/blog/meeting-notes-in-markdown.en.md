Keep each meeting in its own plain `.md` file named with a leading ISO date and topic, such as `2026-11-29-design-review.md`, write `[[Project]]` links to connect recurring work, and record follow-ups as `- [ ]` tasks with an owner and date. That convention sorts chronologically in Finder and MiaoYan, builds an automatic meeting log inside each project's backlinks panel, and lets `todo:` or `#project` filters pull unfinished action items across months of calls. You trade away simultaneous multi-cursor editing during the meeting for fast local files that work offline and export cleanly to PDF, Word, or an image afterward.

## Name files so alphabetical order matches calendar order

Meeting notes become hard to scan when named `Design sync.md` or `Tuesday notes.md`. Prefixing every file name with `YYYY-MM-DD` makes alphabetical and chronological order identical in every file browser while giving every meeting a unique title across your library.

Two folder structures hold up past a few hundred meetings:

```text
MiaoYan/
  Meetings/
    2026-11-22-api-pagination.md
    2026-11-29-design-review.md
  Projects/
    Design system.md
    API v2.md
```

One shared `Meetings/` folder works well when calls span multiple projects, since `[[Design system]]` and `#design` already connect them by topic. Per-project subfolders fit better when you hand a whole client folder to someone else.

In MiaoYan on Mac, open `View > Sort by` and pick `Title` with `Descending`. Modification-date sorting reshuffles history whenever you tick an old task, whereas title sorting keeps `2026-11-29` above `2026-11-22` permanently. The same naming pattern powers [daily notes in Markdown](/blog/daily-notes-markdown/).

## Keep the meeting template down to four blocks

Templates with ten empty headings quickly go unused. Four short blocks capture what people actually read a week later:

```markdown
---
date: 2026-11-29
tags: [design, checkout]
---

Attendees: Lin, Maya, Sam
Project: [[Design system]]

## Context
- Checkout button contrast failed audit on mobile Safari.

## Decisions
- Adopt the darker green token across primary buttons before Friday.

## Action items
- [ ] @maya: Update token values in Figma and CSS (2026-12-02)
- [ ] @sam: Re-run contrast check on iOS simulator (2026-12-03)
```

MiaoYan hides leading YAML front matter in its preview and PDF or image exports while indexing `tags: [design, checkout]` for `#design` and `#checkout` searches. Keeping `@maya` and the due date on the `- [ ]` line itself preserves context when that line appears in search results.

## Quick blocks with Tab and starter templates in MiaoYan

In MiaoYan's Mac editor, `Format > Quick Input` lists nine built-in slash commands expanded with `Tab`. Four are handy during live calls:

- `/time` (or bare `time` at line start) plus `Tab` inserts the current timestamp as `yyyy-MM-dd HH:mm:ss`.
- `/task` plus `Tab` inserts starter checkboxes with the first placeholder selected. Pressing `Return` continues the next `- [ ] ` item, and a second `Return` on an empty box returns to a plain paragraph.
- `/table` plus `Tab` creates a three-column table where `Tab` and `⇧Tab` step across cells while MiaoYan visually aligns column pipes.
- `/fold` plus `Tab` inserts a `<details>` block to tuck raw logs or chat transcripts below decisions.

`Quick Input` ships those nine fixed built-in snippets rather than custom user-defined templates. For a reusable full meeting layout, keep a `Meeting template` note, press `⌘D` (`File > Duplicate`) before a call, and press `⌘R` to rename it, or add a `;meet` snippet in macOS `System Settings > Keyboard > Text Replacements`.

## How wikilinks turn a project note into an automatic meeting log

Writing `[[Design system]]` at the top of each meeting note links cross-cutting discussions without duplicating files. Typing `[[` in MiaoYan opens a live completion popup of note titles across your library, accepted with `Return` or `Tab`. `[[Design system#Tokens]]` targets a heading and `[[Design system|tokens doc]]` sets custom label text.

Underneath, MiaoYan builds an in-memory wikilink index from your `.md` files at launch and updates it on every save. Open `Design system.md` and press `⌥⌘I` on Mac (`Show Info`, or `Note Info` on iPhone and iPad): below word and reading-time counts, `Backlinks` lists every meeting that linked to `[[Design system]]`. Clicking any row opens that meeting, and renaming `Design system` inside MiaoYan rewrites incoming `[[Design system]]` links across old meetings automatically. More details are in [Wikilinks and backlinks](/blog/wikilinks-and-backlinks/).

## Track open action items across every meeting

Press `⌘/` on Mac (or open the Search tab on iPhone and iPad) to pull unfinished tasks from across your folder:

- `todo:` lists every note carrying at least one unchecked `- [ ]` item outside code blocks and front matter.
- `todo: #checkout` scopes that list to `#checkout` meetings with open work.
- `todo: @maya` ranks meetings higher when `@maya` sits inside an open `- [ ]` line and scrolls straight to that checkbox.

Clicking a checkbox in MiaoYan's Mac preview or tapping it in the iPhone and iPad reader rewrites `[ ]` to `[x]` on disk without entering edit mode; see [Markdown task lists](/blog/markdown-task-lists/).

## Share minutes as PDF, Word, or a single image

When teammates want formatted minutes instead of raw `.md` files, three exports cover the handoff:

1. Choose `File > Export > PDF` (`⌃⇧P` from the note list) on Mac to print a clean PDF in `Downloads` with front matter stripped and Mermaid diagrams rendered.
2. For an editable file, choose `File > Export > Word` (`⌃⇧W`) to save a `.docx` with headings, tables, code blocks and images. Without the Mac app, MiaoYan's browser-based [Markdown to Word](/tools/markdown-to-word/) converter builds one locally, with Word heading styles, clickable checkboxes, and crisp Mermaid images.
3. Use `File > Export > Image` (`⌃⇧I`) on Mac or paste into [Markdown to image](/tools/markdown-to-image/) to save one long PNG (`375px` phone width at `3x`, or `760px` desktop width) for Slack or WeChat.

## What goes wrong and when another tool fits better

- Clicking a `[[wikilink]]` opens search instead of a note when two folders hold identical file names like `Retro.md`. Date prefixes keep meeting titles unique.
- Tasks inside `>` blockquotes (`> - [ ] Follow up`) render as literal brackets in `cmark-gfm` rather than clickable checkboxes; keep tasks in normal lists.
- Preview and HTML or PDF exports turn `[[Project]]` into `miaoyan://goto/Project` links, so replace internal wikilinks with plain text before sending PDFs externally.

When five people need to type into one agenda simultaneously or record live call transcripts into a shared database, Google Docs, Notion, or Feishu fits better during the meeting. Plain Markdown wins when one writer captures clear decisions that stay searchable locally years later. MiaoYan for Mac is open source on [GitHub](https://github.com/tw93/MiaoYan), and the [App Store](https://apps.apple.com/app/id6759252269) version covers Mac, iPhone, and iPad.

## FAQ

### Should I keep one file per meeting or one running file per recurring sync?

Use one dated file per meeting for multi-topic reviews and postmortems. For short weekly 1-on-1s with three bullets, one `1-on-1 Lin.md` file with `## 2026-11-29` headings newest-first keeps context on one screen.

### Can I register a custom `/meeting` template inside Quick Input?

No. `Quick Input` holds the nine built-in commands (`/time`, `/table`, `/img`, `/video`, `/markmap`, `/mermaid`, `/plantuml`, `/fold`, `/task`). Duplicate a `Meeting template` note with `⌘D` or use [macOS Text Replacements](https://support.apple.com/en-us/guide/mac-help/mh35735/mac) instead.

### Do backlinks break if I move finished projects into `Archive/`?

No. Wikilinks resolve by note title across the whole library rather than relative path, so moving folders inside the library leaves links intact.

### Does ticking a checkbox on iPhone update the file on my Mac?

Yes, when synced through iCloud Drive or another cloud folder. Tapping the box rewrites `[ ]` to `[x]` on disk, and macOS file system events reload the note on Mac.
