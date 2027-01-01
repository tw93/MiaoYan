If you use Notion mostly for personal notes, drafts and a private knowledge base, and want something faster, offline by default and stored as plain `.md` files on your own Mac, MiaoYan is a native Apple alternative. Every note is an ordinary Markdown file in a folder you choose, with split editor and preview, `[[wikilinks]]`, backlinks, `#tag` and `todo:` search, version history, Finder Quick Look and Word, PDF, HTML and PPT export. MiaoYan does not try to replace Notion's relational databases, permissions or team workspaces; it replaces the personal writing half with local files and one-time pricing.

## Why solo writers leave Notion

Notion works well for team wikis, shared roadmaps and relational databases. For personal note-taking on a Mac, five complaints come up again and again:

- **Offline reliability and startup speed.** Notion is built around a cloud workspace. [Its pricing page](https://www.notion.com/pricing) puts automatic offline downloads on paid plans, and a page you never downloaded is out of reach without a connection, while a local `.md` file is always on disk.
- **Data ownership and AI workflows.** Notes live in Notion's proprietary block format on Notion's servers. You cannot point Git, Time Machine, `ripgrep` or local coding agents such as Claude Code and Codex directly at a folder of your own notes.
- **Messy exports.** Notion's Markdown & CSV export appends 32-character hexadecimal IDs to every file and folder, writes callouts as raw `<aside>` HTML and puts images inside UUID-suffixed subfolders.
- **Block overhead when writing.** Editing long prose across hundreds of independent blocks makes selecting across paragraphs, formatting code or moving text feel heavier than plain Markdown.
- **Ongoing subscription.** Longer version history, larger uploads and automatic offline pages sit behind monthly plans, priced around $10 to $20 per member per month billed annually as of late 2026.

## What MiaoYan gives you instead

- **Plain local files on Mac, iPhone and iPad.** Notes live as `.md`, `.markdown` or `.txt` files in any folder you choose. Place the folder in iCloud Drive and the iPhone and iPad apps open the exact same notes with Handoff across devices. See [Local-first Markdown notes](/blog/local-first-markdown-notes/).
- **Native Swift speed.** No Electron wrapper and no waiting for a server round trip before typing. Press Space on any `.md` file in Finder to read it with MiaoYan's native Quick Look extension.
- **Wikilinks, backlinks and search.** Type `[[` for live title completion, rename a note and let MiaoYan rewrite incoming links automatically, view clickable backlinks in Note Info at `⌘⌥I`, and filter by `#tag` or `todo:`. See [Wikilinks and backlinks](/blog/wikilinks-and-backlinks/).
- **Built-in math, diagrams and publishing.** Split source editor and synced preview with `⌘\`, KaTeX math and `\ce` chemistry, Mermaid, PlantUML and Markmap diagrams, GitHub `> [!NOTE]` callouts, Reveal.js slides with `⌥⌘P`, and native export to `.docx` Word, PDF, HTML and image.
- **No subscription.** The Mac app is free and MIT open source on GitHub, and on the App Store you can download to read freely and try writing up to 5 notes before unlocking Mac, iPhone and iPad permanently for $12.99 USD or ¥88 CNY once.

## What Notion still does better

Stay with Notion, or keep Notion for team work while moving personal notes out, if you rely on:

- **Relational databases and multi-view trackers.** Kanban boards, calendars, rollups, formulas and filtered database views have no equivalent in a plain folder of Markdown files.
- **Live multiplayer editing and permissions.** Shared teamspaces, inline comments, guest permissions and public web publishing are where Notion is hard to beat.
- **Windows, Linux or Android apps.** MiaoYan is built natively for macOS, iOS and iPadOS only.

For a broader look at cloud workspaces versus local vaults, see [Obsidian vs Notion](/blog/obsidian-vs-notion/).

## How to export from Notion and move into MiaoYan

Exporting raw Markdown from Notion leaves behind 32-character UUIDs, broken relative links and `<aside>` HTML blocks. You can clean the entire export locally in three steps:

1. **Export Markdown & CSV from Notion.** Open a top-level page, or go to **Settings > General > Export all workspace content**, click **Export**, pick **Markdown & CSV**, enable **Include subpages**, and download the `.zip`.
2. **Import the ZIP, or clean it first.** On the Mac, choose **File > Import** in MiaoYan and pick the `.zip`: the notes land in a folder of their own with their images, and step 3 is not needed. To get cleaned files without the app, drop the `.zip` into MiaoYan's [Roam & Notion to Markdown cleaner](/tools/notes-to-markdown/); it unpacks nested `ExportPart-1.zip` files automatically and runs locally in your browser with zero uploads:
   - Strips 32-character hexadecimal UUIDs from every folder and file name.
   - Rewrites URL-encoded Notion internal links into clean `[[Wikilinks]]`, or standard relative `.md` links if you toggle Wikilinks off.
   - Converts `<aside>` callouts into standard `> [!NOTE]`, `> [!TIP]` or `> [!WARNING]` blocks.
   - Moves page images out of UUID subfolders into a clean `i/` directory beside each note and updates every image path so MiaoYan renders them right away.
   - Keeps exported database `.csv` files alongside your notes with clean names.
3. **Open the folder in MiaoYan.** Unzip the cleaned archive into your notes directory, such as inside iCloud Drive, press `⌘,` to open MiaoYan Settings, click **Change** next to **Note Location**, select the folder, and click **Restart**.

For manual shell cleanup and Evernote comparisons, see [Migrating notes to Markdown](/blog/migrate-notes-to-markdown/).

## Side by side

| | Notion | MiaoYan |
| --- | --- | --- |
| Storage | Hosted cloud block database | Local folder of plain `.md` files |
| Offline & speed | Partial offline cache, web/Electron runtime | Local offline files, native Swift 6 |
| Databases & team sharing | Relational databases, views, team permissions | None, focused on personal notes and writing |
| Links & AI tools | Cloud links, API required for tools | `[[Wikilinks]]`, backlinks, direct folder access for Git, `rg` and AI agents |
| Export | PDF, HTML, Markdown & CSV with UUIDs | Native Word `.docx`, PDF, HTML, image, PPT |
| Pricing | Free tier, Plus $10/mo, Business $20/mo billed annually | Free MIT Mac app on GitHub/Homebrew or $12.99 one-time App Store universal purchase |

Notion's pricing and export behavior reflect its public documentation checked in December 2026.

The Mac app is free and MIT open source on [GitHub](https://github.com/tw93/MiaoYan) and via `brew install --cask miaoyan`, and the [App Store](https://apps.apple.com/app/id6759252269) version lets you download to try up to 5 notes before unlocking Mac, iPhone and iPad once for $12.99 USD or ¥88 CNY with no subscription. For a wider look at Mac Markdown apps, see [Choosing a Markdown editor for Mac](/blog/markdown-editor-for-mac/).

## FAQ

### How do I remove the 32-character IDs from a Notion Markdown export?

Drop your exported Notion `.zip` directly into the browser-local [Roam & Notion to Markdown cleaner](/tools/notes-to-markdown/). It strips the 32-character hexadecimal suffix from every folder and `.md` filename, updates internal links to match and moves page images into `i/` folders without uploading anything.

### Do Notion images stay intact when moving to MiaoYan?

Yes, when you export Markdown & CSV with subpages included and run the `.zip` through the cleaner, local images from Notion's UUID subfolders are relocated into `i/` beside their notes and their Markdown links are rewritten to `i/<filename>`, which MiaoYan renders directly.

### What happens to Notion databases during export?

[Notion exports database rows](https://www.notion.com/help/export-your-content) as individual `.md` files and the table properties as a `.csv` file. MiaoYan does not render interactive Notion databases, so use plain Markdown tables or front matter for lightweight lists and keep complex trackers in Notion or a spreadsheet.

### Can I keep Notion for work and use MiaoYan for personal notes?

Yes. Many people leave shared team wikis and project databases in Notion while keeping personal notes, technical docs and drafts in MiaoYan so their own writing stays fast, offline and plain text.
