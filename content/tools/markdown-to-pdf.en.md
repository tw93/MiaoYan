## What you get

Write or paste Markdown on the left, check the MiaoYan preview on the right, and click Save as PDF. Your browser opens its print dialog on the preview frame itself, with the site's header, toolbar and buttons kept out of the page, so you get a clean PDF carrying headings, tables, highlighted code blocks, task lists, LaTeX math and rendered Mermaid diagrams.

You can open a `.md` file from disk or drop one onto the editor. Shortcuts match MiaoYan on the Mac: `⌘B` bold, `⌘I` italic, `⌘K` link and `⌘S` to download the Markdown. Your last draft stays in this browser.

## Before you print

- **Turn off Headers and footers** in the browser print dialog so the page URL and date do not print along the margins.
- **Turn on Background graphics** if you want tinted code blocks, callouts and Mermaid panels to keep their `#F5F4ED` fill instead of printing flat white.
- **Check local images.** Browsers cannot read relative disk paths like `i/photo.png` from a dropped `.md` file. Use reachable HTTPS image URLs here, or export from the MiaoYan Mac app when your images live next to the note.

## Browser PDF vs desktop tools

| Method | Best for | Trade-off |
| --- | --- | --- |
| This browser page | Quick single-file PDFs with KaTeX math and vector Mermaid | Relative local images cannot load |
| MiaoYan on Mac | Notes with local `i/` attachments and offline fonts | Mac only |
| Pandoc + LaTeX / Typst | Academic papers, custom margins, citations and running heads | Requires local CLI setup |

For more print tips and resume layouts, read [Markdown to PDF on Mac](/blog/markdown-to-pdf-mac/), [Markdown resume](/blog/markdown-resume/) and [Markdown for academic writing](/blog/markdown-for-academic-writing/).

## FAQ

### How do I remove the URL and date at the top and bottom of the PDF?

In the print dialog, open More settings and turn off Headers and footers. Turn on Background graphics if you want code blocks, callouts and Mermaid panels to keep their warm tinted fill.

### Are LaTeX math formulas and Mermaid diagrams included in the PDF?

Yes. KaTeX renders equations and `\ce` chemistry inline before the print dialog opens, and Mermaid diagrams print as crisp vector SVG graphics that stay sharp at any zoom level.

### Can I choose A4 or US Letter paper size?

Yes. Pick Paper size and Margins directly inside your browser's print dialog before choosing Save as PDF.

### Is my Markdown file uploaded to a server?

No. Parsing, KaTeX, Mermaid and PDF printing all run locally inside your browser, and nothing is sent to a server.
