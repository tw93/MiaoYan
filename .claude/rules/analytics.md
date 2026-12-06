---
paths:
  - "scripts/build-site.py"
  - "scripts/build-blog.py"
  - "privacy.html"
  - "scripts/build-tools.py"
  - "404.html"
---

# Analytics, hreflang and prerendering

Renaming `store_click` or changing when it fires breaks the payroom's App Store click counts (`api/_payroom-lib.js`, `.claude/rules/payroom.md`).

- Google Analytics runs as on mole.fit, normal storage with `anonymize_ip`, and `privacy.html` says it sets a cookie; keep the two in step. Consent mode with storage denied (2026-10-11 to 11-08) stopped visits reaching the reports (maintainer 2026-11-08). The snippet skips `127.0.0.1` and `localhost` (added 2026-12-06 so local previews stop polluting GA4) as well as the screens `1366x1366` and `1280x1200`, the zero-second, zero-engagement sources also filtered on mole.fit (2026-11-09: 4 of 167 users in the first two reported days), and sends `store_click` from any `data-store` link, since the Mac's `macappstore://` link is outside GA's outbound click measurement. Chinese pages carry both `zh-CN` and `zh-Hans` hreflang. gtag.js loads on idle after the load event, and a page prerendered on hover waits for activation; every page carries speculation rules that prerender internal links on hover, minus the language menu, because the English home redirects by the remembered language before the click stores the new one.
