## What it cleans

Paste a note from Roam Research, Notion, Logseq or Obsidian on the left, or drop an exported `.md` file or `.zip` archive onto the workspace. Everything runs in your browser with no upload.

- **Roam Research.** Turns `{{[[TODO]]}}` and `{{[[DONE]]}}` into `- [ ]` and `- [x]`, converts `#[[multi-word tags]]` to `[[multi-word tags]]`, rewrites `^^highlights^^` as `==highlights==`, normalizes natural-language date links such as `[[January 2nd, 2026]]` into `[[2026-01-02]]`, and optionally flattens top-level outliner bullets into normal paragraphs. Opening a Roam `.zip` also renames daily note files to `YYYY-MM-DD.md`.
- **Notion.** Strips the 32-character hexadecimal IDs Notion appends to file and folder names, turns `<aside>` callouts into GitHub-style `> [!NOTE]`, `> [!TIP]` or `> [!WARNING]` blocks, and rewrites URL-encoded Notion links into clean `[[Wikilinks]]` or standard relative Markdown links. When you drop a Notion `.zip` (including Notion's nested `ExportPart-1.zip`), images inside UUID sub-folders are moved into `i/` beside each note so MiaoYan and standard Markdown viewers load them immediately.
- **Logseq and Obsidian.** Removes Logseq internal block properties (`id::`, `collapsed::`, `logseq.*::`), turns `TODO` / `DOING` / `DONE` bullets into standard checkboxes, strips `#^block-id` anchors from links, and rewrites `![[image.png]]` embeds into standard Markdown images.

Fenced code blocks and inline code spans are skipped so code examples stay untouched.

## What still needs a manual check

- **Roam cloud images.** Roam hosts uploaded images on Firebase (`firebasestorage.googleapis.com`). The status line counts any remote Firebase URLs found in your notes so you can download them locally before cancelling your Roam subscription.
- **Roam block references.** `((block-id))` references point to Roam's internal database IDs and have no plain-file equivalent. The status line counts them so you can replace the few that matter with text or a heading link.
- **Notion databases.** Notion exports database tables as `.csv` files beside the row `.md` files. ZIP cleaning keeps every `.csv` file with its UUID stripped so no data is lost.

Related guides: [Roam Research alternative for Mac](/blog/roam-research-alternative-mac/), [Logseq alternative for Mac](/blog/logseq-alternative-mac/), [Notion alternative for Mac](/blog/notion-alternative-mac/) and [Migrating notes to Markdown](/blog/migrate-notes-to-markdown/).

## FAQ

### Are my notes or ZIP archives uploaded to a server?

No. Reading the ZIP, rewriting links, moving images and packing the cleaned archive all happen locally in your browser using native Web APIs. Nothing leaves your device.

### Does it handle Notion's nested ExportPart-1.zip?

Yes. When Notion wraps one or more `ExportPart-*.zip` archives inside the outer download, the cleaner unwraps them automatically, strips the 32-character IDs from every folder and file name, moves page images into `i/` folders and gives you one clean `.zip` ready to unzip and open in MiaoYan.

### Should I keep Wikilinks on or off?

Leave `[[Wikilinks]]` on if you are moving to MiaoYan or Obsidian, where `[[Project Plan]]` opens the matching note and builds backlinks automatically. Turn it off if you want portable relative `.md` links for GitHub or a static site.

### How do I open the cleaned folder in MiaoYan?

Unzip the downloaded archive into your notes folder (for example inside iCloud Drive), open MiaoYan Settings with `⌘,`, point Note Location at that folder, and click Restart. For a single cleaned note on Mac, click Save to MiaoYan below the editor.
