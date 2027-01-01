# MiaoYan (妙言) Pricing & Licensing

Canonical pricing and licensing facts for MiaoYan, a native Swift Markdown notebook for Mac, iPhone, and iPad by [Tw93](https://tw93.fun/).

## Editions & Price

- **Mac Open-Source Edition**: **Free** (MIT license) via [GitHub](https://github.com/tw93/MiaoYan) or `brew install --cask miaoyan`. Includes the full Mac writing feature set.
- **App Store Universal Edition**: Free download to read, browse, search, and try writing up to 5 notes; **$12.99 USD** (US App Store) / **¥88 CNY** (China App Store) **one-time in-app purchase** unlocks unlimited writing (other regions follow local App Store tiers).
  - **No subscription**, no annual renewal, no account required.
  - **One purchase covers Mac, iPhone, and iPad** on the same Apple Account, with automatic App Store updates and Apple Handoff across all three devices. Previous paid App Store buyers remain permanently unlocked.
  - Install: [MiaoYan on the App Store](https://apps.apple.com/app/id6759252269)
- **Free Online Tools & Tutorial**: 17 browser-based Markdown, Mermaid, Markmap, converter, and migration tools at [Markdown Tools](https://miaoyan.app/tools/) and a 26-level interactive Markdown tutorial at [Learn Markdown](https://miaoyan.app/learn/) are completely free with no login and no uploads.

## System Requirements & Architecture

- **Mac**: macOS 12.0 or later (native Swift 6 / AppKit, no Electron runtime)
- **iPhone & iPad**: iOS 18.0 / iPadOS 18.0 or later
- **Storage**: Plain `.md`, `.markdown`, and `.txt` files in a local folder you choose (sync with iCloud Drive, Nutstore, Dropbox, or git). No cloud lock-in and no note data collection.

## Key Capabilities Included

- Split editor and live preview (`⌘\` on Mac and iPad) with two-way scroll sync
- Bundled KaTeX 0.16.47 math and `\ce` chemistry (`mhchem`), `==highlights==`, inline footnote popovers, `[!NOTE]` GitHub alerts
- Mermaid, PlantUML, and Markmap diagrams
- `[[wikilinks]]` (`[[Folder/Note#Heading|Alias]]`) with live completion, clickable backlinks (`⌘⌥I`) with context snippets, unlinked mentions, and automatic incoming link updates on rename
- Persistent SQLite FTS5 trigram search with exact phrases (`"..."`), `-exclude`, `title:`, `path:`, `#tag`, and `todo:` structured filters, Quick Open by title (`⇧⌘O` on the Mac), a docked table of contents (`⌘5`), per-note version history with inline diffs, and one-key formatting (`⌘⇧L`)
- Native Word (`.docx` with footnotes and heading bookmarks), self-contained offline core-CSS HTML, direct editor PDF with bookmarks, and tiled 2x Retina PNG export, Markdown PPT slides (`---` separator, vertical slides, and speaker notes `S`), Finder Quick Look preview, native Notion, Roam Research, Logseq, Bear (`.bear2bk`), and `.textpack` / `.textbundle` import on the Mac, local `i/` images or native S3 / Cloudflare R2 image upload, and the `miao` CLI (`--json`, `tags`, `todos`, `backlinks`) + Agent Skill

## Links & Comparisons

- [Official website](https://miaoyan.app/)
- [Compact LLM summary (llms.txt)](https://miaoyan.app/llms.txt)
- [Full bilingual index (llms-full.txt)](https://miaoyan.app/llms-full.txt)
- [Release notes](https://miaoyan.app/releases/)
- [Choosing a Markdown editor for Mac](https://miaoyan.app/blog/markdown-editor-for-mac/)
- [Typora alternative for Mac](https://miaoyan.app/blog/typora-alternative-mac/)
- [Lighter Obsidian alternative for Mac](https://miaoyan.app/blog/obsidian-alternative-mac/)
- [Bear alternative for Mac](https://miaoyan.app/blog/bear-alternative-mac/)
- [Open-source Markdown editors for Mac](https://miaoyan.app/blog/open-source-markdown-editor-mac/)
