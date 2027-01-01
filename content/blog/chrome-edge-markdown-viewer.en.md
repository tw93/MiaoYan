Opening a local `.md` file or a raw GitHub Markdown URL in Chrome or Edge normally shows unstyled plain text. Installing a lightweight offline Markdown viewer extension turns those pages into readable typography immediately without sending your drafts to any server.

## What makes a safe Markdown viewer extension

Many browser Markdown viewers ask for broad `<all_urls>` permission, which lets an extension read every website you visit. When picking one, check its `manifest.json` scope first.

The open-source MiaoYan Markdown Viewer extension (MIT, [Chrome Web Store](https://chromewebstore.google.com/detail/miaoyan-markdown-viewer-r/jfbhohfabjdpiinkigocnlgkhaopnaee), [Microsoft Edge Add-ons](https://microsoftedge.microsoft.com/addons/detail/miaoyan-markdown-viewer-/bpglhpjabingekgeidcdngbadjlijnki), [source on GitHub](https://github.com/tw93/miaoyan-chrome)) restricts its `host_permissions` and `content_scripts` strictly to Markdown file patterns:

- `file://*/*.md`, `.markdown`, `.mdown`, `.mkd`
- `http://` and `https://` URLs ending in those same extensions (including query strings such as raw GitHub URLs)

It never asks for `<all_urls>` and never touches ordinary HTML pages like GitHub's repository web UI.

## What renders offline inside the browser

Everything is bundled locally in the extension with zero external CDN requests and zero telemetry:

| Feature | How it works |
| --- | --- |
| Themes | Warm paper light (`#FDFCF9`) and charcoal dark (`#1E1D1B`), following OS appearance or manual toggle |
| Diagrams & math | Bundled Mermaid `11.14`, KaTeX `0.16` (with `mhchem` chemistry) and Markmap `0.14`, injected only when a page uses them |
| GFM & extensions | Tables, task lists, `==highlight==`, YAML frontmatter disclosure, GitHub Alerts (`NOTE`, `TIP`, `IMPORTANT`, `WARNING`, `CAUTION`), code copy button |
| Chinese & Latin reading | Optional Clean Typography spacing between Chinese and Latin characters without touching code or math |
| Print to PDF | Automatically hides the reader toolbar and outline sidebar when printing |

Because Mermaid, KaTeX and Markmap load on demand, plain text notes open instantly.

## How to enable local `file://` Markdown previews

Chrome, Edge, Arc and Brave block extensions from reading local files by default. After installing from the [Chrome Web Store](https://chromewebstore.google.com/detail/miaoyan-markdown-viewer-r/jfbhohfabjdpiinkigocnlgkhaopnaee) or [Microsoft Edge Add-ons](https://microsoftedge.microsoft.com/addons/detail/miaoyan-markdown-viewer-/bpglhpjabingekgeidcdngbadjlijnki):

1. Open `chrome://extensions` (or `edge://extensions` in Edge).
2. Find **MiaoYan Markdown Viewer** and click **Details**.
3. Toggle on **Allow access to file URLs**.
4. Drag any local `.md` file into a browser tab to read it.

Once enabled, the extension watches local `file://` documents and automatically reloads the preview whenever you save the file in your editor.

## Keyboard shortcuts while reading

| Key | Action |
| --- | --- |
| `T` | Toggle the interactive Table of Contents sidebar |
| `R` | Switch between rendered preview and raw Markdown source |
| `D` | Toggle light and dark appearance |

On macOS, clicking **Open in MiaoYan** hands the note straight to the desktop app via `miaoyan://new`.

## Browser extension vs web viewer vs Mac app

| Tool | Best for | Offline? |
| --- | --- | --- |
| Chrome / Edge extension | Reading local `.md` files and raw GitHub links directly in tabs | Yes |
| [Markdown Viewer web tool](/tools/markdown-viewer/) | Quick paste, editing, WeChat copy, Word/HTML/PDF export on any computer | Runs locally in tab |
| MiaoYan Mac app | Full folder library, split editing, wikilinks, version history and Finder Quick Look | Yes |

For README best practices before pushing to GitHub, see [How to write a README](/blog/how-to-write-a-readme/) and [How to open a .md file on Mac](/blog/open-md-file-mac/).

## FAQ

### Why does my local `.md` file still show raw text after installing the extension?

Chromium browsers block extensions from local files by default. Open `chrome://extensions` (or `edge://extensions`), click **Details** on the extension, and turn on **Allow access to file URLs**.

### Does it modify normal GitHub repository pages?

No. The extension only activates on raw `.md`, `.markdown`, `.mdown` and `.mkd` documents, never on standard HTML web pages.

### Does it upload my local Markdown files anywhere?

No. Parsing, syntax highlighting, Mermaid, KaTeX and Markmap all run locally inside your browser with zero telemetry and zero external CDN requests.

### Which browsers are supported?

Chrome, Edge, Arc, Brave and other Chromium-based browsers that support Manifest V3 extensions.
