## What you get

Write or paste Markdown on the left and preview it at phone width (`375px`) on the right, using MiaoYan's calm warm-paper typography. Click Copy for WeChat to copy HTML with all styles inlined so it pastes cleanly into the WeChat Official Accounts editor, newsletters, email clients and rich-text editors without losing headings, quotes, tables or code highlighting.

Because WeChat Official Accounts disables external links inside article bodies, any external link in your Markdown is automatically turned into a numbered superscript and listed in a References section at the bottom, while links to `mp.weixin.qq.com` stay clickable. Mermaid diagrams are rendered to crisp 2x PNG images automatically so editors that strip inline SVG keep every diagram intact.

## Checklist before pasting into WeChat

- **Tidy Chinese and English spacing first.** If your draft mixes Chinese text with English names or numbers, run it through the [Chinese Typography Cleaner](/tools/chinese-typography-cleaner/) so spacing and punctuation match across the whole post.
- **Keep code lines short.** On a `375px` screen, very long lines scroll horizontally inside the code block rather than wrapping awkwardly.
- **Check formulas and local images.** WeChat strips KaTeX webfonts, so equations paste as TeX source and local relative image paths (`i/photo.png`) must be uploaded separately in WeChat.
- **Use long images when layout must be exact.** If a post relies heavily on math or wide tables, save a single image with [Markdown to Image](/tools/markdown-to-image/) instead.

For the full WeChat workflow, see [Markdown to WeChat formatting](/blog/markdown-to-wechat/).

## FAQ

### Why does the preview open at phone width?

WeChat articles are read on mobile screens first. Previewing at `375px` lets you spot long lines, wide tables and cramped code blocks before pasting into WeChat. Click Phone width again to switch back to full desktop width.

### What happens to external links when I paste into WeChat?

External links become numbered `[1]`, `[2]` references with a clean list appended at the end of the article, matching WeChat's rules. Links to existing WeChat articles (`mp.weixin.qq.com`) stay intact.

### How are Mermaid diagrams and code blocks handled?

Code blocks carry inline syntax colors and horizontal scrolling. Mermaid diagrams are rasterized to high-resolution PNG images during copy so WeChat does not strip them as unsupported SVG elements.

### Does my article get uploaded anywhere?

No. Everything runs locally in your browser and your last draft stays in browser storage.
