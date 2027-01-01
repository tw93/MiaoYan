#!/usr/bin/env python3
"""Verify MiaoYan site SEO, AEO, and GEO contracts without modifying files.

Checks:
  1. .well-known/agent-skills/index.json SHA-256 digest matches skills/miaoyan/SKILL.md
     (exact 64-hex-char sha256:<hex>).
  2. skills/miaoyan/SKILL.md matches sibling tw93/MiaoYan/skills/miaoyan/SKILL.md
     when that checkout exists locally.
  3. JSON-LD across all built HTML pages parses cleanly, never uses
     @type: SoftwareApplication as publisher, and gives every individual BlogPosting,
     WebApplication, and LearningResource an Organization publisher.
  4. llms.txt, llms-full.txt, and pricing.md contain zero bare URLs, llms.txt stays
     compact (<= 30 KB), and llms.txt has no duplicate /zh/tools/<slug>/ lines.
  5. sitemap.xml parses cleanly with unique URLs matching every built indexable page.
  6. All 8 localized homepages link to /tools/ (or /zh/tools/) and notes-to-markdown.

    python3 -I scripts/check_seo_geo.py
"""

from html.parser import HTMLParser
import hashlib
import json
import os
import pathlib
import re
import sys
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parent.parent
SITE = "https://miaoyan.app"
ORG_ID = SITE + "/#organization"
SKIP_DIRS = {".git", "node_modules", "Release", "vendor", "content"}
HOME_FILES = (
    ("index.html", "/tools/", "/tools/notes-to-markdown/"),
    ("zh/index.html", "/zh/tools/", "/zh/tools/notes-to-markdown/"),
    ("tw/index.html", "/zh/tools/", "/zh/tools/notes-to-markdown/"),
    ("ja/index.html", "/tools/", "/tools/notes-to-markdown/"),
    ("ko/index.html", "/tools/", "/tools/notes-to-markdown/"),
    ("de/index.html", "/tools/", "/tools/notes-to-markdown/"),
    ("fr/index.html", "/tools/", "/tools/notes-to-markdown/"),
    ("es/index.html", "/tools/", "/tools/notes-to-markdown/"),
)
BARE_URL_RE = re.compile(r"(?<!\()(?<!\[)https?://[^\s\)\]>]+")


class PageInspector(HTMLParser):
    def __init__(self):
        super().__init__()
        self.robots = []
        self.canonicals = []
        self.jsonlds = []
        self._in_ld = False
        self._buf = []

    def handle_starttag(self, tag, attrs):
        d = dict(attrs)
        if tag == "meta" and (d.get("name") or "").lower() == "robots":
            self.robots.append(d.get("content") or "")
        elif tag == "link" and d.get("rel") == "canonical":
            self.canonicals.append(d.get("href") or "")
        elif tag == "script" and d.get("type") == "application/ld+json":
            self._in_ld = True
            self._buf = []

    def handle_endtag(self, tag):
        if tag == "script" and self._in_ld:
            self._in_ld = False
            self.jsonlds.append("".join(self._buf))

    def handle_data(self, data):
        if self._in_ld:
            self._buf.append(data)


def walk_ld(node, callback):
    if isinstance(node, dict):
        callback(node)
        for v in node.values():
            walk_ld(v, callback)
    elif isinstance(node, list):
        for item in node:
            walk_ld(item, callback)


def file_to_url(path: pathlib.Path) -> str:
    rel = path.relative_to(ROOT).as_posix()
    if rel == "index.html":
        return SITE + "/"
    if rel.endswith("/index.html"):
        return SITE + "/" + rel[:-len("index.html")]
    return SITE + "/" + rel


def check_agent_skills(errors):
    idx_path = ROOT / ".well-known/agent-skills/index.json"
    if not idx_path.is_file():
        errors.append("missing .well-known/agent-skills/index.json")
        return
    try:
        data = json.loads(idx_path.read_text(encoding="utf-8"))
    except Exception as exc:
        errors.append(f"invalid JSON in .well-known/agent-skills/index.json: {exc}")
        return
    skills = data.get("skills") or []
    if not skills:
        errors.append(".well-known/agent-skills/index.json lists no skills")
        return
    for entry in skills:
        url = entry.get("url") or ""
        digest = entry.get("digest") or ""
        if not re.fullmatch(r"sha256:[0-9a-f]{64}", digest):
            errors.append(f"agent-skills digest malformed for {entry.get('name')}: {digest!r}")
        rel = url.lstrip("/")
        target = ROOT / rel
        if not target.is_file():
            errors.append(f"agent-skills target file missing: {rel}")
            continue
        actual = "sha256:" + hashlib.sha256(target.read_bytes()).hexdigest()
        if digest != actual:
            errors.append(
                f"agent-skills digest mismatch for {rel}: declared {digest}, actual {actual}"
            )

    # Cross-check against sibling app checkout when present on disk.
    app_repo = pathlib.Path(os.environ.get("MIAOYAN_APP_REPO", str(ROOT.parent / "MiaoYan")))
    app_skill = app_repo / "skills/miaoyan/SKILL.md"
    site_skill = ROOT / "skills/miaoyan/SKILL.md"
    if app_skill.is_file() and site_skill.is_file():
        if app_skill.read_bytes() != site_skill.read_bytes():
            errors.append(
                f"skills/miaoyan/SKILL.md differs from {app_skill}; copy the app skill byte-for-byte"
            )


def check_html_and_sitemap(errors):
    html_files = sorted(
        p for p in ROOT.rglob("*.html") if not any(part in SKIP_DIRS for part in p.parts)
    )
    indexable_urls = set()

    for f in html_files:
        rel = f.relative_to(ROOT).as_posix()
        url = file_to_url(f)
        ins = PageInspector()
        ins.feed(f.read_text(encoding="utf-8", errors="replace"))

        is_noindex = any("noindex" in r.lower() for r in ins.robots) or rel == "404.html"
        if not is_noindex:
            indexable_urls.add(url)
            if ins.canonicals != [url]:
                errors.append(f"canonical mismatch on {rel}: {ins.canonicals} != [{url}]")

        for raw in ins.jsonlds:
            try:
                obj = json.loads(raw)
            except Exception as exc:
                errors.append(f"JSON-LD parse error on {rel}: {exc}")
                continue

            def validate_node(node):
                t = node.get("@type")
                pub = node.get("publisher")
                if isinstance(pub, dict) and pub.get("@type") == "SoftwareApplication":
                    errors.append(f"invalid publisher @type=SoftwareApplication on {rel} ({t})")
                if t == "BlogPosting" and node.get("@id"):
                    if not (isinstance(pub, dict) and pub.get("@type") == "Organization" and pub.get("@id") == ORG_ID):
                        errors.append(f"BlogPosting missing Organization publisher on {rel}")
                if t == "WebApplication" and node.get("@id") and node.get("url"):
                    if not (isinstance(pub, dict) and pub.get("@type") == "Organization" and pub.get("@id") == ORG_ID):
                        errors.append(f"WebApplication missing Organization publisher on {rel}")
                if t == "LearningResource":
                    if not (isinstance(pub, dict) and pub.get("@type") == "Organization" and pub.get("@id") == ORG_ID):
                        errors.append(f"LearningResource missing Organization publisher on {rel}")

            walk_ld(obj, validate_node)

    # Sitemap verification
    sm_path = ROOT / "sitemap.xml"
    try:
        tree = ET.parse(sm_path)
    except Exception as exc:
        errors.append(f"sitemap.xml parse error: {exc}")
        return
    ns = {"sm": "http://www.sitemaps.org/schemas/sitemap/0.9"}
    locs = [el.text.strip() for el in tree.getroot().findall("sm:url/sm:loc", ns)]
    if len(locs) != len(set(locs)):
        errors.append("sitemap.xml contains duplicate <loc> entries")
    loc_set = set(locs)
    missing_from_sm = sorted(indexable_urls - loc_set)
    extra_in_sm = sorted(loc_set - indexable_urls)
    for u in missing_from_sm[:10]:
        errors.append(f"indexable page missing from sitemap.xml: {u}")
    if len(missing_from_sm) > 10:
        errors.append(f"... plus {len(missing_from_sm) - 10} more missing from sitemap.xml")
    for u in extra_in_sm[:10]:
        errors.append(f"sitemap.xml URL has no built indexable HTML page: {u}")


def strip_code_spans(text: str) -> str:
    text = re.sub(r"```.*?```", "", text, flags=re.S)
    return re.sub(r"`[^`]*`", "", text)


def check_markdown_surfaces(errors):
    for name in ("llms.txt", "llms-full.txt", "pricing.md"):
        p = ROOT / name
        if not p.is_file():
            errors.append(f"missing {name}")
            continue
        raw = p.read_text(encoding="utf-8")
        cleaned = strip_code_spans(raw)
        bare = BARE_URL_RE.findall(cleaned)
        if bare:
            errors.append(f"{name} contains {len(bare)} bare URL(s), e.g. {bare[:3]}")
        if "\u2014" in raw:
            errors.append(f"{name} contains em dash (U+2014)")

    llms_path = ROOT / "llms.txt"
    if llms_path.is_file():
        size = llms_path.stat().st_size
        if size > 30720:
            errors.append(f"llms.txt exceeds 30 KB compact ceiling ({size} bytes)")
        llms_text = llms_path.read_text(encoding="utf-8")
        m_tools = re.search(r"<!-- tools:start -->(.*?)<!-- tools:end -->", llms_text, re.S)
        if m_tools and re.search(r"https://miaoyan\.app/zh/tools/[a-z0-9-]+/", m_tools.group(1)):
            errors.append("llms.txt tools block contains duplicate /zh/tools/<slug>/ rows (keep in llms-full.txt)")


def check_homepages(errors):
    for rel, hub_href, notes_href in HOME_FILES:
        p = ROOT / rel
        if not p.is_file():
            errors.append(f"missing homepage {rel}")
            continue
        text = p.read_text(encoding="utf-8")
        if f'href="{hub_href}"' not in text:
            errors.append(f"{rel} does not link to tools hub {hub_href}")
        if f'href="{notes_href}"' not in text:
            errors.append(f"{rel} does not link to {notes_href}")


def main():
    errors = []
    check_agent_skills(errors)
    check_html_and_sitemap(errors)
    check_markdown_surfaces(errors)
    check_homepages(errors)
    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        sys.exit(f"seo-geo-check failed ({len(errors)} issue(s))")
    print("seo-geo-ok")


if __name__ == "__main__":
    main()
