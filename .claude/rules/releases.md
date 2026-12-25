---
paths:
  - "scripts/build-releases.py"
  - "data/releases.json"
  - "releases/**"
  - "zh/releases/**"
---

# Release notes pages

- Release notes live at `/releases/` and `/zh/releases/` (maintainer 2026-11-08, as Mole, Hina and Pake have them), linked from the footer and from the last item of the home hero's trust row. `python3 -I scripts/build-releases.py --fetch` turns the GitHub releases into `data/releases.json`; after publishing a release run it, then the build steps in that script's docstring; `--check` fails on stale pages. Text outside a release's lists, install help and Japanese lists stay out; a version with no notes in the page's language shows the other language. The layout follows mole.fit's (Kata `rules/site.md`); the page turns the notes' `Mac:` and `iPhone and iPad:` prefixes into one heading per group, while GitHub and the App Store keep them inline. `.release` is a `section`, whose sitewide `margin-bottom: var(--gap)` collapses over the gap between versions unless it is reset.
- After an app release, grep `content/blog`, `llms.txt` and `pricing.md` for each changed shortcut, menu name, limit, export and bundled library version, and correct the posts in both languages: on 2026-12-25, 31 posts still described behaviour that releases since 4.11 had changed. Write a version number only where the behaviour started with it ("since V4.12.0"), never as the version the post describes.
