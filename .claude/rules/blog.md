---
paths:
  - "content/blog/**"
  - "scripts/build-blog.py"
  - "blog/**"
  - "zh/blog/**"
  - "img/blog/**"
---

# Blog

The site rule that the last sentence refers to is the App Store line under Publishing in `AGENTS.md`.

- The blog lives at `/blog/` (English) and `/zh/blog/` (Simplified Chinese). Sources are `content/blog/index.json` (slug, date, modified, category, en and zh title and description) plus `content/blog/<slug>.en.md` and `<slug>.zh.md`; `python3 -I scripts/build-blog.py` writes `blog/`, `zh/blog/` (index, `<slug>/index.html`, `feed.xml`) and the marked blog blocks of `sitemap.xml` and `llms.txt`, taking the header, footer and scripts from `scripts/build-site.py`. Run it after `build-site.py`, then `python3 scripts/build-fonts.py` when a Chinese post changes, since the SC subset covers `zh/blog/` too; `build-blog.py --check` fails on stale output, an unknown category, a missing figure, a broken internal link or a download link. Categories are `writing` (pillar `markdown-editor-for-mac`) and `notes` (pillar `local-first-markdown-notes`); a new one goes into `CATEGORIES` and `CATEGORY_COPY` first. A post's cover is `img/blog/cards/<slug>.webp` (1600x900) and appears only once the file exists; `[[figure:<name>|<alt>|<caption>]]` embeds `img/blog/<name>.webp`, saved at twice its display width (the article column fills the page since 2026-10-21, as on every product site, and was 720px before). An h2 `FAQ` / `常见问题` with h3 questions becomes FAQPage data. Posts follow the site rule below: App Store and GitHub links only, never a Mac download.
