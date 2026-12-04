# MiaoYan Website Agent Guide

This is the website checkout on the `vercel` branch. The app source and its Xcode commands live on a different branch.

- `index.html`, `privacy.html`, `assets/`, and `data/` contain site content; `vercel.json` owns redirects.
- `cats.html` now redirects to cats.tw93.fun (`vercel.json`) and its files are gone. `tailwind.css` and `build.css` stay only for the sponsors pipeline in `docs/sponsors-board.md`; no page loads them.

## Publishing

- The site recommends the App Store and links only to the App Store and the GitHub repository, never to a Mac download (maintainer, 2026-10-11). Store links carry `data-store`: iPhone and iPad get the region-less link, which opens the App Store app, the Mac gets `macappstore://`, and other devices keep the default, `/cn/` on the Chinese page because a desktop browser in China loses the app on the region-less link.
- `appcast.xml` and `Release/` are distribution surfaces. Changes need the actual published version, download, and artifact verified; do not infer release success from XML syntax alone.
- `.vercelignore` keeps `AGENTS.md`, `.claude/`, `docs/`, `data/` and `scripts/` out of the deployment, so they are not served. A new internal file goes there too.
- `2ca82b8937b6fed95beebabb5361a058.txt` at the root is the IndexNow key (Bing, Yandex and others), added 2026-11-06; keep it, or IndexNow submissions for miaoyan.app stop being accepted. After a batch of new or changed pages, submit their URLs once to `https://api.indexnow.org/indexnow` with that key; it is a change notice, not an indexing guarantee. OpenSEO's `submit_indexnow_urls` signs with its own project key, which this site does not host, and fails with a missing key file (2026-11-25); post to the API with this key instead rather than adding a second key file. `BingSiteAuth.xml` beside it verifies the site in Bing Webmaster Tools (tw93's account, 2026-11-06); keep it too.
- The site makes no CDN request.
- Vercel's Directory Listing is off in the project settings since 2026-11-25, not in `vercel.json`: before that `/tools/`, `/assets/`, `/img/` and `/fonts/` served a public file index.

## Topic rules

Each topic lives in a rule under `.claude/rules/`, which Claude Code injects when a file its `paths:` names is touched. Other agents read the rule named here before the task it names.

- `.claude/rules/home.md`: before editing the home pages or their copy (`scripts/build-site.py`), `site.css`, `privacy.html` or `404.html`, the footer, the Chinese fonts (`scripts/build-fonts.py`) or the App Store QR code.
- `.claude/rules/analytics.md`: before touching the Google Analytics snippet, `store_click`, hreflang or the speculation rules, and before changing what `privacy.html` says about cookies or localStorage (the tools that keep drafts there are in `.claude/rules/tools.md`).
- `.claude/rules/blog.md`: before adding or editing a blog post, its cover or figures, a blog category or `scripts/build-blog.py`.
- `.claude/rules/releases.md`: after publishing an app release, and before editing the release notes pages or `scripts/build-releases.py`.
- `.claude/rules/tools.md`: before adding or changing any page under `/tools/`: the shared `scripts/build-tools.py` shell, `assets/tools/`, the app files pinned in `scripts/app_assets.py`, the tools hub, tool layout, full screen or Save to MiaoYan.
- `.claude/rules/tools-diagrams.md`: before changing the Mermaid or Markmap editor, an editor template, the vendored Mermaid files, or a Mermaid or markmap example in a blog post.
- `.claude/rules/learn.md`: before changing Learn Markdown (`scripts/build-learn.py`, `assets/tools/learn.js`, `assets/tools/md-rules.js`), and before changing the footer's groups, labels or spacing.
- `.claude/rules/payroom.md`: before any `/payroom` or sales feed investigation or change, including its Vercel env vars, crons, Blob store and the feed Mole's Payroom reads, and before touching `api/` or `scripts/test-payroom.mjs`. `/payroom` is private: never link it from a public page.

Generator order after a shared change: `build-site.py`, then `build-learn.py`, `build-tools.py` and `build-blog.py`.

## Verification

- `npm run sponsors` invokes a network-backed generator, not a read-only verifier. Read its inputs and output paths before running it.
- Check local links for documentation edits and render affected pages for visual changes. Preserve unrelated site work and stable asset URLs.
- After editing `AGENTS.md` or anything under `.claude/`, run `python3 scripts/check_guidance_budget.py`, and its `--self-test` after changing the script. A ceiling there only moves down.
