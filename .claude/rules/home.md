---
paths:
  - "scripts/build-site.py"
  - "scripts/build-fonts.py"
  - "site.css"
  - "index.html"
  - "zh/index.html"
  - "tw/index.html"
  - "ja/index.html"
  - "ko/index.html"
  - "de/index.html"
  - "fr/index.html"
  - "es/index.html"
  - "privacy.html"
  - "404.html"
  - "fonts/**"
  - "assets/qr-app-store.svg"
---

# Home pages, footer and fonts

A change to the footer's Write and Convert groups also changes `HUB_GROUPS` in `scripts/build-tools.py`; see `.claude/rules/tools.md`.

- `scripts/build-site.py` generates the home pages from one copy table per language: `/` (English, the default) plus `/zh/`, `/tw/`, `/ja/`, `/ko/`, `/de/`, `/fr/` and `/es/`, the README's seven languages and the app's Spanish. Edit it and run `python3 -I scripts/build-site.py` instead of editing the generated `index.html` files; a copy change lands in every language in the same commit. The pages use `site.css`, which both generators inline into every page's head (rerun them after editing it), whose type and tokens follow mole.fit (one serif face: the Source Han subset ahead of Charter for Chinese, Charter ahead of Mincho for Japanese, whose curly quotes and ellipsis come back from the Mincho, as on mole.fit; Korean is the system sans with a serif wordmark, since iOS has no Myeongjo). The hero wordmark is near-black `MiaoYan 語` in every language, the family's one Traditional character per product (Mole 鼴, Kaku 書, Pake 殼, Hina 賞): 語 comes from the one-glyph `fonts/miaoyan-mark.woff2` that `scripts/build-fonts.py` cuts from Source Han Serif TC, with one small 荷叶绿 dot tracing a figure eight across it, counter-clockwise over 16s, with no drawn path. Near-black is 长石灰 `#363433` (2026-10-19), and the nav brand `MiaoYan` uses it rather than the green. Pages other than `/zh/` and `/tw/` show the English screenshots. The footer is mole.fit's dark band in MiaoYan's `--night`, as on the other product sites (maintainer 2026-10-18, after an ivory round): `MiaoYan · 語`, one about line, then Product / Help / Write / Convert / More Apps groups, with Mole's text steps. `privacy.html` and `404.html` are hand-written, but `build-site.py` rewrites their nav, footer and nav script from the English copy on every run (2026-10-19: both had shipped with a bare brand-only bar), so edit their body only.
- The footer's Tools column opens each tool in a new tab on the homepage only (`footer_html(tools_new_tab=True)`, maintainer 2026-11-25: 从首页外跳出去, so the homepage stays where the reader left it); on blog, release and tool pages the same links open in place.
- The site never serves TsangerJinKai, since its licence asks for Tsanger's written permission.
- Chinese fonts (maintainer 2026-11-08): Simplified reading text is Clear Han Serif, titles and Traditional stay Source Han Serif, all `font-display: block` with no `local()` and preloaded at high priority. After `python3 -I scripts/build-fonts.py` run it again with `--stamp`, which writes the `?v=` content hashes into `site.css`, then `build-site.py` and `build-blog.py`; `--check` fails on a stale hash or a non-blocking face.
- The devices section has one App Store QR code beside its store button (`assets/qr-app-store.svg`, maintainer 2026-10-27): the region-less link, error correction H with the bird in a cleared centre, shown at 74px so each of its 37 modules is 2px. It is hidden on touch devices and at 560px and below, where visitors tap the button instead. A new app id means regenerating it (segno) and decoding the rendered file at 1x and 2x before shipping.
