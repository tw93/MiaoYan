#!/usr/bin/env python3
"""Build the free tool pages: /tools/<slug>/ in English and /zh/tools/<slug>/ in
Simplified Chinese, one per tool in content/tools/index.json, and /tools/ and
/zh/tools/, which list them.

Sources:
  content/tools/index.json            titles, ledes and descriptions per language
  content/tools/<slug>.en.md, .zh.md  the prose under the tool (an FAQ h2 with h3
                                      questions becomes FAQPage data, as on the blog)
  content/tools/mermaid-templates.json  the editor's templates
  content/tools/markdown-table-generator.json  the table the generator opens with

Each tool runs in the browser (assets/tools/<slug>.js). The editor runs with the
vendored Mermaid and MiaoYan theme. Its first paint needs no script: the default
template's SVG, drawn ahead by scripts/render-mermaid.mjs, is already in the
preview. Header, footer and scripts come from scripts/build-site.py.

    python3 -I scripts/build-tools.py           write
    python3 -I scripts/build-tools.py --check   fail on stale output or a broken link

Order: build-site.py, mermaid_assets.py and render-mermaid.mjs when diagrams
changed, build-tools.py, build-blog.py, then build-fonts.py for new Chinese copy.
"""

import hashlib
import importlib.util
import json
import pathlib
import re
import sys

import markdown
from markdown.extensions.toc import slugify_unicode

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / "content" / "tools"

_spec = importlib.util.spec_from_file_location("build_site", ROOT / "scripts" / "build-site.py")
site = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(site)
sys.path.insert(0, str(ROOT / "scripts"))
import mermaid_assets  # noqa: E402

SITE = site.SITE
esc = site.esc
LANGS = ("en", "zh")
AUTHOR = {"@type": "Person", "name": "Tw93", "url": "https://tw93.fun/", "sameAs": ["https://github.com/tw93", "https://x.com/HiTw93"]}
PUBLISHER = {
    "@type": "Organization",
    "@id": SITE + "/#organization",
    "name": "MiaoYan",
    "url": SITE + "/",
    "logo": {"@type": "ImageObject", "url": SITE + "/assets/icon-180.png"},
}

UI = {
    "en": {
        "home_name": "MiaoYan",
        "hub": {
            "title": "Markdown Tools",
            "head_title": "Free Markdown Tools: Mermaid, Markmap, tables and preview",
            "lede": "Small tools for writing Markdown, free and in your browser.",
            "description": "Free browser tools from MiaoYan: Mermaid and Markmap editors, Markdown viewer, table generator, word counter, text diff, LaTeX equation editor, Markdown slides, Markdown to PDF, WeChat, HTML, Word, image, HTML to Markdown and Roam/Notion cleaners, Chinese typography cleaner, and the NetNewsWire theme.",
            "ext_group": "Browser extensions",
            "ext_title": "MiaoYan Markdown Viewer for Chrome",
            "ext_lede": "Render local .md files and raw Markdown URLs directly in Chrome, Arc or Brave in MiaoYan's warm paper styling, 100% offline with Mermaid, KaTeX and Markmap.",
            "edge_title": "MiaoYan Markdown Viewer for Edge",
            "edge_lede": "Install from Microsoft Edge Add-ons to preview local .md files and raw GitHub Markdown offline in Edge with MiaoYan's typography, TOC, Mermaid and KaTeX.",
            "learn_group": "Learn",
            "learn_title": "Learn Markdown",
            "learn_lede": "26 levels, one way of writing in each: make your text draw the same as the goal and the level is done.",
        },
        "faq": "FAQ",
        "related": "More Markdown tools",
        "app_cta": "View in App Store",
        "fullscreen": "Full screen",
        "exit_fullscreen": "Exit full screen",
        "typography": {
            "open": "Open file",
            "code": "Original",
            "result": "Cleaned",
            "copy": "Copy result",
            "download": "Download .md",
            "app_title": "Clean a whole note in MiaoYan",
            "app_text": "MiaoYan is a Markdown notebook for Mac, iPhone and iPad. Clean Typography in the Mac app's Edit menu runs these same rules over the open note, and ⌘Z undoes it.",
            "app_alt": "MiaoYan on a Mac, with Markdown on the left and its preview on the right",
            "app_shot": "split",
            "strings": {
                "changed": "{n} changes.",
                "changedOne": "1 change.",
                "clean": "Typography is already clean.",
                "opened": "Opened {name}.",
                "fileType": "Open a Markdown or text file under 5 MB.",
                "copied": "Copied, paste it back where it came from.",
                "copyFailed": "This browser does not allow copying.",
                "exportFailed": "This browser cannot save the file.",
            },
        },
        "markmap": {
            "code": "Markdown outline",
            "preview": "Mind map",
            "png": "Download PNG",
            "copy_image": "Copy image",
            "svg": "Download SVG",
            "markdown": "Copy Markdown",
            "zoom": "Zoom",
            "zoom_out": "Zoom out",
            "zoom_in": "Zoom in",
            "fit": "Fit",
            "app_title": "Mind maps inside your notes",
            "app_text": "MiaoYan, a Markdown notebook for Mac, iPhone and iPad, draws Markmap with these same files. Put the outline in a markmap block and the note's preview shows the map.",
            "app_alt": "MiaoYan on a Mac, with a note on the left and its preview on the right",
            "app_shot": "preview",
            "strings": {
                "loadFailed": "Markmap did not load. Check the connection and reload the page.",
                "copiedMarkdown": "Copied as a Markdown code block.",
                "copiedImage": "Image copied, ready to paste.",
                "copyFailed": "This browser did not allow copying.",
                "exportFailed": "This browser could not save the image.",
                "empty": "Write an outline to draw a mind map.",
                "oldBrowser": "This browser cannot open mind map links. Update it, or open the link in another browser.",
            },
        },
        "h2m": {
            "open": "Open file",
            "source": "Pasted content",
            "code": "Markdown",
            "placeholder": "Paste a web page, a Word document or a Google Doc here",
            "copy": "Copy Markdown",
            "download": "Download .md",
            "app_title": "Paste straight into MiaoYan",
            "app_text": "MiaoYan is a Markdown notebook for Mac, iPhone and iPad. Paste a web page or a document into a note in the Mac app and it arrives as Markdown the same way, headings, lists, tables and code included.",
            "app_alt": "MiaoYan on a Mac, with Markdown on the left and its preview on the right",
            "app_shot": "split",
            "strings": {
                "converted": "Converted to Markdown.",
                "opened": "Opened {name}.",
                "reading": "Reading the Word file.",
                "fileType": "Open a .docx or .html file under 20 MB.",
                "docxFailed": "This Word file could not be read. Save it again as .docx and try once more.",
                "imageLost": "1 embedded image was left out, as Markdown keeps only an image's address.",
                "imagesLost": "{n} embedded images were left out, as Markdown keeps only an image's address.",
                "copied": "Copied.",
                "copyFailed": "This browser does not allow copying.",
                "exportFailed": "This browser cannot save the file.",
            },
        },
        "nnw": {
            "appearance": "Appearance",
            "light": "Light",
            "dark": "Dark",
            "install": "Install in NetNewsWire",
            "zip": "Download .zip",
            "github": "GitHub",
            "preview": "A MiaoYan blog post in NetNewsWire with this theme, in {scheme} mode",
            "app_title": "Write in MiaoYan",
            "app_text": "MiaoYan, from the same author, is a Markdown notebook for Mac, iPhone and iPad that keeps every note as a plain .md file.",
            "app_alt": "MiaoYan on a Mac, with the note list on the left and a note in its preview on the right",
            "app_shot": "preview",
            "strings": {
                "installing": "If NetNewsWire did not open, install it first and click again.",
            },
        },
        "ppt": {
            "open": "Open file",
            "dark": "Dark",
            "font": "Font",
            "fonts": {"system": "System font", "song": "Songti", "kai": "Kaiti", "tsanger": "TsangerJinKai", "georgia": "Georgia"},
            "code": "Markdown",
            "preview": "Slides",
            "present": "Present",
            "pdf": "Save as PDF",
            "md": "Download Markdown",
            "app_title": "Present it from MiaoYan",
            "app_text": "In MiaoYan for Mac, a Markdown notebook, a note with --- between its slides plays as this same deck with Option-Command-P, in the app's light or dark theme.",
            "app_alt": "MiaoYan on a Mac, with Markdown on the left and its preview on the right",
            "app_shot": "split",
            "strings": {
                "slide": "{n} slide",
                "slides": "{n} slides",
                "opened": "Opened {name}.",
                "fileType": "Open a Markdown or text file under 5 MB.",
                "printing": "Laying the slides out a page each. In the print window, choose Save as PDF.",
                "exportFailed": "This browser could not save the file.",
                "notSaved": "This deck is too large for the browser to keep, so download the Markdown before you close the page.",
            },
        },
        "viewer": {
            "open": "Open file",
            "preview_only": "Preview only",
            "phone": "Phone width",
            "code": "Markdown",
            "preview": "Preview",
            "pdf": "Save as PDF",
            "html": "Download HTML",
            "md": "Download Markdown",
            "docx": "Download Word",
            "png": "Download image",
            "copy_image": "Copy image",
            "copy": "Copy formatted",
            "copy_wechat": "Copy for WeChat",
            "export": "Export",
            "app_title": "Read and write it in MiaoYan",
            "app_text": "MiaoYan, a Markdown notebook for Mac, iPhone and iPad, keeps every note as a plain .md file, and this preview is drawn with its stylesheets.",
            "app_alt": "MiaoYan on a Mac, with the note list on the left and a note in its preview on the right",
            "app_shot": "preview",
            "strings": {
                "opened": "Opened {name}.",
                "fileType": "Open a Markdown or text file under 5 MB.",
                "copied": "Copied with its styles, ready to paste into a document or an email.",
                "copiedLinks": "Copied for WeChat. {n} external links were moved to bottom references.",
                "copiedMath": " Formulas are copied as their TeX source.",
                "references": "References",
                "word": "{n} word",
                "words": "{n} words",
                "copyFailed": "This browser did not allow copying.",
                "exportFailed": "This browser could not save the file.",
                "loadFailed": "Part of the preview did not load. Check the connection and reload the page.",
                "wordImage": "Saved. 1 picture stayed out, as its site does not let a page read it or its path is relative.",
                "wordImages": "Saved. {n} pictures stayed out, as their sites do not let a page read them or their paths are relative.",
                "imageMaking": "Making the image.",
                "imageSaved": "Saved the image.",
                "imageCopied": "Copied the image, ready to paste into a chat or a document.",
                "imageMissed": "1 picture stayed out, as its site does not let a page read it or its path is relative.",
                "imagesMissed": "{n} pictures stayed out, as their sites do not let a page read them or their paths are relative.",
                "imageTooLong": "This is too long for one image. Split the text and make an image of each part.",
                "imageFailed": "This browser could not make the image.",
            },
        },
        "image": {
            "app_title": "Write it in MiaoYan",
            "app_text": "MiaoYan is a Markdown notebook for Mac, iPhone and iPad that keeps every note as a plain .md file, and on the Mac, Export > Image saves a note as this same kind of long picture.",
            "app_alt": "MiaoYan on a Mac, with the note list on the left and a note in its preview on the right",
            "app_shot": "preview",
        },
        "word": {
            "app_title": "Export Word right from MiaoYan",
            "app_text": "MiaoYan is a Markdown notebook for Mac, iPhone and iPad that keeps every note as a plain .md file, with native Word (.docx) export built into the Mac app using these same preview styles, formulas and diagrams.",
            "app_alt": "MiaoYan on a Mac, with the note list on the left and a note in its preview on the right",
            "app_shot": "preview",
        },
        "pdf": {
            "app_title": "Export PDF right from MiaoYan",
            "app_text": "MiaoYan is a Markdown notebook for Mac, iPhone and iPad that keeps every note as a plain .md file, with one-click PDF export built into the app using these same preview styles.",
            "app_alt": "MiaoYan on a Mac, with the note list on the left and a note in its preview on the right",
            "app_shot": "preview",
        },
        "wechat": {
            "app_title": "Draft articles in MiaoYan",
            "app_text": "MiaoYan is a Markdown notebook for Mac, iPhone and iPad that keeps every note as a plain .md file, formatted with this same warm-paper typography before you copy or share.",
            "app_alt": "MiaoYan on a Mac, with the note list on the left and a note in its preview on the right",
            "app_shot": "preview",
        },
        "counter": {
            "open": "Open file",
            "code": "Markdown",
            "ignore_fm": "Ignore frontmatter",
            "ignore_code": "Ignore code blocks",
            "strip_md": "Strip Markdown",
            "copy": "Copy stats",
            "clear": "Clear",
            "undo": "Undo",
            "details_title": "Details",
            "outline_title": "Heading outline",
            "app_title": "See live word count in MiaoYan",
            "app_text": "MiaoYan is a Markdown notebook for Mac, iPhone and iPad that counts CJK characters and English words in real time with this exact rule while you write.",
            "app_alt": "MiaoYan on a Mac, with Markdown on the left and its preview on the right",
            "app_shot": "split",
            "labels": {
                "words": "Words",
                "read": "Reading time",
                "speak": "Speaking time",
                "charsNoSpaces": "Chars (no spaces)",
                "cjk": "CJK characters",
                "latin": "English words",
                "chars": "Total characters",
                "paragraphs": "Paragraphs",
                "lines": "Non-empty lines",
                "sentences": "Sentences",
                "headings": "Headings",
                "code": "Code blocks",
                "links": "Links",
                "images": "Images",
            },
            "strings": {
                "opened": "Opened {name}.",
                "fileType": "Open a Markdown or text file under 5 MB.",
                "copied": "Statistics copied.",
                "copyFailed": "This browser did not allow copying.",
                "cleared": "Cleared.",
                "noHeadings": "No headings found yet.",
                "zeroMin": "0 min",
                "minute": "{n} min",
                "minutes": "{n} min",
            },
        },
        "diff": {
            "unified": "Unified view",
            "ignore_ws": "Ignore whitespace",
            "swap": "Swap sides",
            "left_label": "Original text",
            "right_label": "Revised text",
            "copy": "Copy diff",
            "clear": "Clear",
            "undo": "Undo",
            "sample_left": "# Release Checklist\n\n- Run unit tests locally\n- Update README screenshots\n- Export the Mac build\n\nWrite clear release notes before publishing.",
            "sample_right": "# Release Checklist\n\n- Run unit and property tests locally\n- Update README screenshots for Mac and iPhone\n- Export and notarize the Mac build\n- Submit new tool URLs to IndexNow\n\nWrite concise, clear release notes before publishing.",
            "app_title": "Keep version history in MiaoYan",
            "app_text": "MiaoYan is a Markdown notebook for Mac, iPhone and iPad with built-in local version history and line-by-line diffing right inside each note.",
            "app_alt": "MiaoYan on a Mac, with Markdown on the left and its preview on the right",
            "app_shot": "split",
            "strings": {
                "summary": "+{add} added, −{del} removed, {same} unchanged",
                "identical": "Both texts are identical.",
                "empty": "Paste text in both panes to compare.",
                "copied": "Unified diff copied.",
                "copyFailed": "This browser did not allow copying.",
                "cleared": "Cleared.",
                "swapped": "Swapped left and right panes.",
            },
        },
        "latex": {
            "templates_label": "Formula templates",
            "code": "LaTeX source",
            "preview": "Rendered equation",
            "inline": "Inline mode",
            "copy_md": "Copy Markdown",
            "png": "Download PNG",
            "copy_tex": "Copy LaTeX",
            "templates": [
                {"label": "Quadratic", "tex": "x = \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}"},
                {"label": "Integral", "tex": "\\int_{-\\infty}^{\\infty} e^{-x^2}\\,dx = \\sqrt{\\pi}"},
                {"label": "Matrix", "tex": "\\mathbf{A} = \\begin{pmatrix} a_{11} & a_{12} \\\\ a_{21} & a_{22} \\end{pmatrix}"},
                {"label": "Series", "tex": "e^x = \\sum_{n=0}^{\\infty} \\frac{x^n}{n!}"},
                {"label": "Aligned", "tex": "\\begin{aligned}\n\\nabla \\cdot \\mathbf{E} &= \\frac{\\rho}{\\varepsilon_0} \\\\\n\\nabla \\times \\mathbf{B} &= \\mu_0 \\mathbf{J} + \\mu_0 \\varepsilon_0 \\frac{\\partial \\mathbf{E}}{\\partial t}\n\\end{aligned}"},
                {"label": "Chemistry", "tex": "\\ce{2H2 + O2 -> 2H2O}"},
            ],
            "app_title": "Write formulas inside MiaoYan",
            "app_text": "MiaoYan is a Markdown notebook for Mac, iPhone and iPad with the same KaTeX 0.16 and mhchem engine built in offline.",
            "app_alt": "MiaoYan on a Mac, with Markdown on the left and its preview on the right",
            "app_shot": "split",
            "strings": {
                "empty": "Write a LaTeX expression to preview it.",
                "copiedMd": "Copied Markdown math.",
                "copiedTex": "Copied raw LaTeX.",
                "copyFailed": "This browser did not allow copying.",
                "exporting": "Rendering 2x PNG…",
                "pngSaved": "Saved PNG.",
                "exportFailed": "This browser could not save the image.",
                "loadFailed": "KaTeX did not load. Check the connection and reload.",
            },
        },
        "m2h": {
            "open": "Open file",
            "code": "Markdown",
            "output": "HTML output",
            "preview": "Rendered HTML preview",
            "full_page": "Full page",
            "show_preview": "Preview",
            "copy": "Copy HTML",
            "download": "Download .html",
            "app_title": "Export HTML right from MiaoYan",
            "app_text": "MiaoYan is a Markdown notebook for Mac, iPhone and iPad that exports notes to styled HTML, Word (.docx), PDF and images in one click.",
            "app_alt": "MiaoYan on a Mac, with the note list on the left and a note in its preview on the right",
            "app_shot": "preview",
            "strings": {
                "opened": "Opened {name}.",
                "fileType": "Open a Markdown or text file under 5 MB.",
                "copied": "HTML copied.",
                "copyFailed": "This browser did not allow copying.",
                "downloaded": "Saved .html file.",
                "loadFailed": "Parser did not load. Check the connection and reload.",
            },
        },
        "table": {
            "add_row": "Add row",
            "add_col": "Add column",
            "clear": "Clear",
            "cell": "Row {row}, column {col}",
            "align_group": "Column {col} alignment",
            "align_left": "Align left",
            "align_center": "Align center",
            "align_right": "Align right",
            "del_col": "Delete column {col}",
            "del_row": "Delete row {row}",
            "output": "Markdown",
            "pad": "Line up columns",
            "copy": "Copy Markdown",
            "undo": "Undo",
            "app_title": "Paste the table into a note",
            "app_text": "In MiaoYan, a Markdown notebook for Mac, iPhone and iPad, the note's preview shows this Markdown as a table. On the Mac, a table copied from a web page is written as Markdown when you paste it.",
            "app_alt": "MiaoYan on a Mac, with Markdown on the left and its preview on the right",
            "app_shot": "split",
            "strings": {
                "copied": "Copied. Paste it into a Markdown file or a note.",
                "copyFailed": "This browser did not allow copying.",
                "pasted": "Pasted a table of {rows} by {cols}.",
                "trimmed": "The grid holds {rows} rows and {cols} columns, so the rest was left out.",
                "noTable": "There is no table in this file.",
                "fileType": "Drop a CSV, TSV, Markdown or text file under 4 MB.",
                "cleared": "Cleared the table.",
                "deleted": "Deleted.",
            },
        },
        "mermaid": {
            "templates": "Templates",
            "code": "Mermaid code",
            "preview": "{kind} preview",
            "syntax": "{label} syntax",
            "png": "Download PNG",
            "copy_image": "Copy image",
            "svg": "Download SVG",
            "markdown": "Copy Markdown",
            "link": "Copy link",
            "undo": "Undo",
            "zoom": "Zoom",
            "zoom_out": "Zoom out",
            "zoom_in": "Zoom in",
            "fit": "Fit",
            "app_title": "The same diagrams, inside your notes",
            "app_text": "MiaoYan, a Markdown notebook for Mac, iPhone and iPad, draws Mermaid with this same file. Put the code in a mermaid block and the note's preview shows this diagram.",
            "app_alt": "MiaoYan on a Mac, with Mermaid code on the left and the drawn flowchart in the preview on the right",
            "app_shot": "split",
            "strings": {
                "loading": "Loading Mermaid…",
                "loadFailed": "Mermaid did not load. Check the connection and reload the page.",
                "replaced": "Switched to the template.",
                "copiedMarkdown": "Copied as a Markdown code block.",
                "copiedImage": "Image copied, ready to paste.",
                "copiedLink": "Link copied. Whoever opens it sees this diagram.",
                "copyFailed": "This browser did not allow copying.",
                "exportFailed": "This browser could not save the image.",
                "empty": "Write some Mermaid to draw a diagram.",
                "oldBrowser": "This browser cannot open diagram links. Update it, or open the link in another browser.",
            },
        },
        "notes_clean": {
            "open": "Open .md / .zip",
            "preset_label": "Example",
            "presets": {"roam": "Roam Research", "notion": "Notion", "logseq": "Logseq / Obsidian"},
            "flatten": "Flatten bullets",
            "wikilinks": "[[Wikilinks]]",
            "code": "Exported note",
            "output": "Cleaned Markdown",
            "copy": "Copy Markdown",
            "download": "Download .md",
            "app_title": "Open the cleaned folder in MiaoYan",
            "app_text": "MiaoYan is a native Markdown notebook for Mac, iPhone and iPad. Point Note Location at your cleaned folder and keep wikilinks, backlinks, #tag search, iCloud sync and version history with no subscription.",
            "app_alt": "MiaoYan on a Mac, with Markdown on the left and its preview on the right",
            "app_shot": "split",
            "samples": {
                "roam": "- {{[[TODO]]}} Review [[January 2nd, 2026]] notes #[[Product Plan]]\n    - {{[[DONE]]}} Highlight ^^local-first Markdown^^ notes\n    - Author:: [[Tw93]]\n    - Check cloud asset ![](https://firebasestorage.googleapis.com/v0/b/roam/photo.png)\n- Keep code blocks untouched: `{{[[TODO]]}}`",
                "notion": "# Weekly Plan\n\n<aside>\n💡 Keep notes as plain .md files so any editor or AI tool can read them.\n</aside>\n\nSee [Roadmap](Roadmap%20a1b2c3d4e5f678901234567890abcdef.md) and [Q1 Notes](Work%2000112233445566778899aabbccddeeff/Q1%20Notes%2011223344556677889900aabbccddeeff.md).\n\n![Diagram](Weekly%20Plan%20a1b2c3d4e5f678901234567890abcdef/arch.png)",
                "logseq": "- TODO Migrate local notes\n  id:: 65f0a1b2-3c4d-5e6f-7a8b-9c0d1e2f3a4b\n  collapsed:: true\n- DONE Verify backlinks in [[Project Plan#^blk123|plan]]\n- ![[diagram.png|600]]",
            },
            "strings": {
                "changed": "{n} items cleaned.",
                "changedOne": "1 item cleaned.",
                "clean": "Already standard Markdown.",
                "statTasks": "{n} tasks",
                "statLinks": "{n} links",
                "statDates": "{n} dates",
                "statCallouts": "{n} callouts",
                "statImages": "{n} images",
                "warnRefs": "{n} Roam block reference(s) left for manual review.",
                "warnRemote": "{n} Roam cloud image URL(s) still hosted on Firebase.",
                "opened": "Opened {name}.",
                "openedRenamed": "Opened {name} (download name: {clean}).",
                "readingZip": "Cleaning ZIP archive locally…",
                "zipDone": "Cleaned {notes} notes ({changes} fixes, {images} images organized into i/).",
                "zipCsvs": "Kept {n} CSV database file(s).",
                "zipTooBig": "Open a .zip archive under 60 MB.",
                "zipFailed": "Could not read this ZIP archive.",
                "fileType": "Open a .md, .txt (under 5 MB) or .zip archive (under 60 MB).",
                "downloadMd": "Download .md",
                "downloadZip": "Download .zip",
                "copied": "Copied.",
                "copyFailed": "This browser does not allow copying.",
                "exportFailed": "This browser cannot save the file.",
            },
        },
    },
    "zh": {
        "home_name": "妙言",
        "hub": {
            "title": "Markdown 在线工具",
            "head_title": "Markdown 在线工具：Mermaid、Markmap 思维导图、表格和预览",
            "lede": "写 Markdown 时顺手用的几个小工具，免费，打开浏览器就能用。",
            "description": "妙言的免费在线工具，包含 Mermaid 与 Markmap 编辑器、Markdown 在线预览、表格生成器、Markdown 字数统计、Markdown 文本对比、LaTeX 公式编辑器、妙言 PPT、Markdown 转 PDF、公众号排版、转 HTML、转 Word、转长图、网页和 Word 转 Markdown、Roam / Notion 转标准 Markdown、中英文排版整理与 NetNewsWire 主题。",
            "ext_group": "浏览器扩展",
            "ext_title": "妙言 Markdown 预览（Chrome 扩展）",
            "ext_lede": "在 Chrome、Arc 或 Brave 里直接把本地 .md 文件和在线 Markdown 原文渲染为妙言暖纸排版，内置 Mermaid、KaTeX 与 Markmap，完全离线运行。",
            "edge_title": "妙言 Markdown 预览（Edge 扩展）",
            "edge_lede": "从 Microsoft Edge 外接程序商店安装，在 Edge 里离线渲染本地 .md 与 GitHub 原始 Markdown，自带妙言暖纸排版、目录、Mermaid 与 KaTeX。",
            "learn_group": "学习",
            "learn_title": "Markdown 闯关",
            "learn_lede": "26 关，每关学一种写法，让你写的和目标排出来一样就过关，做完常用的 Markdown 就都会了。",
        },
        "faq": "常见问题",
        "related": "更多 Markdown 工具",
        "app_cta": "在 App Store 获取",
        "fullscreen": "全屏",
        "exit_fullscreen": "退出全屏",
        "markmap": {
            "code": "Markdown 大纲",
            "preview": "思维导图",
            "png": "下载 PNG",
            "copy_image": "复制图片",
            "svg": "下载 SVG",
            "markdown": "复制 Markdown",
            "zoom": "缩放",
            "zoom_out": "缩小",
            "zoom_in": "放大",
            "fit": "适应画布",
            "app_title": "在笔记里画导图",
            "app_text": "妙言是 Mac、iPhone 和 iPad 上的 Markdown 笔记本，画 Markmap 用的就是这几份文件，把大纲放进 markmap 代码块，笔记的预览里就是这张导图。",
            "app_alt": "Mac 上的妙言，左边是笔记，右边是它的预览",
            "app_shot": "preview",
            "strings": {
                "loadFailed": "Markmap 没加载上，检查网络后刷新页面。",
                "copiedMarkdown": "已复制成 Markdown 代码块。",
                "copiedImage": "图片已复制，可以直接粘贴。",
                "copyFailed": "这个浏览器不允许复制。",
                "exportFailed": "这个浏览器存不了这张图。",
                "empty": "写一份大纲就能画出导图。",
                "oldBrowser": "这个浏览器打不开导图链接，更新一下或者换个浏览器打开。",
            },
        },
        "typography": {
            "open": "打开文件",
            "code": "原文",
            "result": "整理后",
            "copy": "复制结果",
            "download": "下载 .md",
            "app_title": "在妙言里整理整篇笔记",
            "app_text": "妙言是 Mac、iPhone 和 iPad 上的 Markdown 笔记本，Mac 版编辑菜单里的清理排版用的就是这套规则，整篇笔记一次整理好，不满意按 ⌘Z 就能退回。",
            "app_alt": "Mac 上的妙言，左边是 Markdown，右边是它的预览",
            "app_shot": "split",
            "strings": {
                "changed": "改了 {n} 处。",
                "clean": "排版无需清理。",
                "opened": "已打开 {name}。",
                "fileType": "打开的需要是 5 MB 以内的 Markdown 或文本文件。",
                "copied": "已复制，贴回原来的地方就行。",
                "copyFailed": "这个浏览器不允许复制。",
                "exportFailed": "这个浏览器存不了这个文件。",
            },
        },
        "h2m": {
            "open": "打开文件",
            "source": "粘贴的内容",
            "code": "Markdown",
            "placeholder": "把网页、Word 或 Google 文档的内容粘贴到这里",
            "copy": "复制 Markdown",
            "download": "下载 .md",
            "app_title": "直接粘贴进妙言",
            "app_text": "妙言是 Mac、iPhone 和 iPad 上的 Markdown 笔记本，在 Mac 版里把网页或文档粘贴进笔记，会按同样的方式写成 Markdown，标题、列表、表格和代码都在。",
            "app_alt": "Mac 上的妙言，左边是 Markdown，右边是它的预览",
            "app_shot": "split",
            "strings": {
                "converted": "已转成 Markdown。",
                "opened": "已打开 {name}。",
                "reading": "正在读取 Word 文件。",
                "fileType": "打开的需要是 20 MB 以内的 .docx 或 .html 文件。",
                "docxFailed": "这个 Word 文件读不出来，重新另存为 .docx 再试一次。",
                "imageLost": "有 1 张内嵌图片没有带过来，Markdown 里只能放图片的地址。",
                "imagesLost": "有 {n} 张内嵌图片没有带过来，Markdown 里只能放图片的地址。",
                "copied": "已复制。",
                "copyFailed": "这个浏览器不允许复制。",
                "exportFailed": "这个浏览器存不了这个文件。",
            },
        },
        "nnw": {
            "appearance": "外观",
            "light": "浅色",
            "dark": "深色",
            "install": "在 NetNewsWire 里安装",
            "zip": "下载 .zip",
            "github": "GitHub",
            "preview": "NetNewsWire 用这套主题显示的一篇妙言博客文章，{scheme}外观",
            "app_title": "写东西用妙言",
            "app_text": "妙言是同一个作者做的 Mac、iPhone 和 iPad 上的 Markdown 笔记本，每篇笔记都是一个普通的 .md 文件。",
            "app_alt": "Mac 上的妙言，左边是笔记列表，右边是一篇笔记的预览",
            "app_shot": "preview",
            "strings": {
                "installing": "NetNewsWire 没有打开的话，先装好它再点一次。",
            },
        },
        "ppt": {
            "open": "打开文件",
            "dark": "深色",
            "font": "字体",
            "fonts": {"system": "系统字体", "song": "宋体", "kai": "楷体", "tsanger": "仓耳今楷", "georgia": "Georgia"},
            "code": "Markdown",
            "preview": "幻灯片",
            "present": "演示",
            "pdf": "存成 PDF",
            "md": "下载 Markdown",
            "app_title": "在妙言里放映",
            "app_text": "妙言是 Mac 上的 Markdown 笔记本，一篇用 --- 分好页的笔记按 ⌥⌘P 就能放成这样的幻灯片，跟着 App 的浅色或深色主题。",
            "app_alt": "Mac 上的妙言，左边是 Markdown，右边是它的预览",
            "app_shot": "split",
            "strings": {
                "slide": "{n} 页",
                "slides": "{n} 页",
                "opened": "已打开 {name}。",
                "fileType": "打开的需要是 5 MB 以内的 Markdown 或文本文件。",
                "printing": "正在把幻灯片排成一页一张，弹出打印窗口后选存储为 PDF。",
                "exportFailed": "这个浏览器存不了这个文件。",
                "notSaved": "这份文稿太大，浏览器存不下，关掉页面前记得下载 Markdown。",
            },
        },
        "viewer": {
            "open": "打开文件",
            "preview_only": "只看预览",
            "phone": "手机宽度",
            "code": "Markdown",
            "preview": "预览",
            "pdf": "存成 PDF",
            "html": "下载 HTML",
            "md": "下载 Markdown",
            "docx": "下载 Word",
            "png": "下载长图",
            "copy_image": "复制长图",
            "copy": "复制到公众号",
            "copy_wechat": "复制到公众号",
            "export": "导出",
            "app_title": "在妙言里读和写",
            "app_text": "妙言是 Mac、iPhone 和 iPad 上的 Markdown 笔记本，每篇笔记都是一个普通的 .md 文件，这里的预览用的就是它的样式表。",
            "app_alt": "Mac 上的妙言，左边是笔记列表，右边是一篇笔记的预览",
            "app_shot": "preview",
            "strings": {
                "opened": "已打开 {name}。",
                "fileType": "打开的需要是 5 MB 以内的 Markdown 或文本文件。",
                "copied": "已复制，到公众号编辑器里粘贴就行，样式会跟着过去。",
                "copiedLinks": "已复制，文中 {n} 个外部链接改成了文末的参考链接，公众号正文里的外链点不开。",
                "copiedMath": "公式按源码复制，公众号里不会排成公式。",
                "references": "参考链接",
                "word": "{n} 字",
                "words": "{n} 字",
                "copyFailed": "这个浏览器不允许复制。",
                "exportFailed": "这个浏览器存不了这个文件。",
                "loadFailed": "预览有一部分没加载上，检查网络后刷新页面。",
                "wordImage": "已保存，有 1 张图片没放进去，它所在的网站不让网页读取，或者用的是相对路径。",
                "wordImages": "已保存，有 {n} 张图片没放进去，它们所在的网站不让网页读取，或者用的是相对路径。",
                "imageMaking": "正在生成长图。",
                "imageSaved": "已保存长图，",
                "imageCopied": "已复制长图，到微信或别的地方粘贴就行。",
                "imageMissed": "有 1 张图片没放进去，它所在的网站不让网页读取，或者用的是相对路径。",
                "imagesMissed": "有 {n} 张图片没放进去，它们所在的网站不让网页读取，或者用的是相对路径。",
                "imageTooLong": "这篇太长，一张图放不下，分成几段分别生成。",
                "imageFailed": "这个浏览器生成不了这张图片。",
            },
        },
        "image": {
            "app_title": "在妙言里写",
            "app_text": "妙言是 Mac、iPhone 和 iPad 上的 Markdown 笔记本，每篇笔记都是一个普通的 .md 文件，在 Mac 上用导出里的图片，也能把一篇笔记存成这样的长图。",
            "app_alt": "Mac 上的妙言，左边是笔记列表，右边是一篇笔记的预览",
            "app_shot": "preview",
        },
        "word": {
            "app_title": "在妙言里直接导出 Word",
            "app_text": "妙言是 Mac、iPhone 和 iPad 上的 Markdown 笔记本，每篇笔记都是普通的 .md 文件，Mac 版内置原生导出 Word（.docx），直接沿用这套预览样式、公式与图表。",
            "app_alt": "Mac 上的妙言，左边是笔记列表，右边是一篇笔记的预览",
            "app_shot": "preview",
        },
        "pdf": {
            "app_title": "在妙言里直接导出 PDF",
            "app_text": "妙言是 Mac、iPhone 和 iPad 上的 Markdown 笔记本，每篇笔记都是普通的 .md 文件，应用内自带同款排版的一键导出 PDF。",
            "app_alt": "Mac 上的妙言，左边是笔记列表，右边是一篇笔记的预览",
            "app_shot": "preview",
        },
        "wechat": {
            "app_title": "在妙言里写公众号文章",
            "app_text": "妙言是 Mac、iPhone 和 iPad 上的 Markdown 笔记本，每篇笔记都是普通的 .md 文件，用这套暖纸排版写完就能直接复制发布。",
            "app_alt": "Mac 上的妙言，左边是笔记列表，右边是一篇笔记的预览",
            "app_shot": "preview",
        },
        "counter": {
            "open": "打开文件",
            "code": "Markdown",
            "ignore_fm": "忽略 Frontmatter",
            "ignore_code": "忽略代码块",
            "strip_md": "去语法统计",
            "copy": "复制统计",
            "clear": "清空",
            "undo": "撤销",
            "details_title": "详细统计",
            "outline_title": "标题大纲",
            "app_title": "在妙言里实时看字数",
            "app_text": "妙言是 Mac、iPhone 和 iPad 上的 Markdown 笔记本，写作时底部会按这套完全相同的中英文规则实时统计字数。",
            "app_alt": "Mac 上的妙言，左边是 Markdown，右边是它的预览",
            "app_shot": "split",
            "labels": {
                "words": "总字数",
                "read": "预计阅读",
                "speak": "预计朗读",
                "charsNoSpaces": "字符数（不含空格）",
                "cjk": "中文字符",
                "latin": "英文词数",
                "chars": "总字符数",
                "paragraphs": "段落数",
                "lines": "非空行数",
                "sentences": "句子数",
                "headings": "标题数",
                "code": "代码块",
                "links": "链接数",
                "images": "图片数",
            },
            "strings": {
                "opened": "已打开 {name}。",
                "fileType": "打开的需要是 5 MB 以内的 Markdown 或文本文件。",
                "copied": "统计结果已复制。",
                "copyFailed": "这个浏览器不允许复制。",
                "cleared": "已清空内容。",
                "noHeadings": "当前文档还没有标题。",
                "zeroMin": "0 分钟",
                "minute": "{n} 分钟",
                "minutes": "{n} 分钟",
            },
        },
        "diff": {
            "unified": "单栏视图",
            "ignore_ws": "忽略空白",
            "swap": "左右互换",
            "left_label": "原文",
            "right_label": "修改稿",
            "copy": "复制 Diff",
            "clear": "清空",
            "undo": "撤销",
            "sample_left": "# 发版自检清单\n\n- 跑通本地单元测试\n- 更新 README 截图\n- 导出 Mac 安装包\n\n发布前写清楚本版本的改动说明。",
            "sample_right": "# 发版自检清单\n\n- 跑通本地单元测试与属性测试\n- 更新 Mac 与 iPhone 的 README 截图\n- 导出并公证 Mac 安装包\n- 将新工具页面提交到 IndexNow\n\n发布前写一份简明、清晰的改动说明。",
            "app_title": "在妙言里自带版本历史对比",
            "app_text": "妙言是 Mac、iPhone 和 iPad 上的 Markdown 笔记本，内置本地版本历史，随时可以按行回看每篇笔记的修改记录。",
            "app_alt": "Mac 上的妙言，左边是 Markdown，右边是它的预览",
            "app_shot": "split",
            "strings": {
                "summary": "新增 {add} 行 · 删除 {del} 行 · 未变 {same} 行",
                "identical": "两份文本完全一致。",
                "empty": "在左右输入框贴入文本即可对比。",
                "copied": "已复制 Unified Diff。",
                "copyFailed": "这个浏览器不允许复制。",
                "cleared": "已清空内容。",
                "swapped": "已互换左右文本。",
            },
        },
        "latex": {
            "templates_label": "公式模板",
            "code": "LaTeX 源码",
            "preview": "公式渲染结果",
            "inline": "行内公式",
            "copy_md": "复制 Markdown",
            "png": "下载 PNG",
            "copy_tex": "复制 LaTeX",
            "templates": [
                {"label": "求根公式", "tex": "x = \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}"},
                {"label": "高斯积分", "tex": "\\int_{-\\infty}^{\\infty} e^{-x^2}\\,dx = \\sqrt{\\pi}"},
                {"label": "矩阵", "tex": "\\mathbf{A} = \\begin{pmatrix} a_{11} & a_{12} \\\\ a_{21} & a_{22} \\end{pmatrix}"},
                {"label": "级数展开", "tex": "e^x = \\sum_{n=0}^{\\infty} \\frac{x^n}{n!}"},
                {"label": "多行对齐", "tex": "\\begin{aligned}\n\\nabla \\cdot \\mathbf{E} &= \\frac{\\rho}{\\varepsilon_0} \\\\\n\\nabla \\times \\mathbf{B} &= \\mu_0 \\mathbf{J} + \\mu_0 \\varepsilon_0 \\frac{\\partial \\mathbf{E}}{\\partial t}\n\\end{aligned}"},
                {"label": "化学方程式", "tex": "\\ce{2H2 + O2 -> 2H2O}"},
            ],
            "app_title": "在妙言里离线写公式",
            "app_text": "妙言是 Mac、iPhone 和 iPad 上的 Markdown 笔记本，内置同款 KaTeX 0.16 与 mhchem 引擎，离线也能流畅排版数学与化学公式。",
            "app_alt": "Mac 上的妙言，左边是 Markdown，右边是它的预览",
            "app_shot": "split",
            "strings": {
                "empty": "输入一段 LaTeX 公式即可实时渲染。",
                "copiedMd": "已复制 Markdown 公式代码。",
                "copiedTex": "已复制纯 LaTeX 源码。",
                "copyFailed": "这个浏览器不允许复制。",
                "exporting": "正在生成二倍高清 PNG…",
                "pngSaved": "已保存 PNG 图片。",
                "exportFailed": "这个浏览器导出图片失败。",
                "loadFailed": "KaTeX 加载失败，请检查网络后刷新。",
            },
        },
        "m2h": {
            "open": "打开文件",
            "code": "Markdown",
            "output": "HTML 代码",
            "preview": "HTML 预览",
            "full_page": "完整页面",
            "show_preview": "切换预览",
            "copy": "复制 HTML",
            "download": "下载 .html",
            "app_title": "在妙言里一键导出 HTML",
            "app_text": "妙言是 Mac、iPhone 和 iPad 上的 Markdown 笔记本，写完笔记即可一键导出带排版样式的 HTML、Word（.docx）、PDF 或长图。",
            "app_alt": "Mac 上的妙言，左边是笔记列表，右边是一篇笔记的预览",
            "app_shot": "preview",
            "strings": {
                "opened": "已打开 {name}。",
                "fileType": "打开的需要是 5 MB 以内的 Markdown 或文本文件。",
                "copied": "HTML 已复制。",
                "copyFailed": "这个浏览器不允许复制。",
                "downloaded": "已保存 .html 文件。",
                "loadFailed": "解析器加载失败，请检查网络后刷新。",
            },
        },
        "table": {
            "add_row": "加一行",
            "add_col": "加一列",
            "clear": "清空",
            "cell": "第 {row} 行第 {col} 列",
            "align_group": "第 {col} 列对齐",
            "align_left": "左对齐",
            "align_center": "居中",
            "align_right": "右对齐",
            "del_col": "删除第 {col} 列",
            "del_row": "删除第 {row} 行",
            "output": "Markdown",
            "pad": "对齐各列",
            "copy": "复制 Markdown",
            "undo": "撤销",
            "app_title": "把表格贴进笔记",
            "app_text": "妙言是 Mac、iPhone 和 iPad 上的 Markdown 笔记本，这段 Markdown 贴进笔记，预览里就是一张表，在 Mac 上从网页复制表格直接粘贴，也会写成 Markdown。",
            "app_alt": "Mac 上的妙言，左边是 Markdown，右边是它的预览",
            "app_shot": "split",
            "strings": {
                "copied": "已复制，贴进 Markdown 文件或者笔记里就行。",
                "copyFailed": "这个浏览器不允许复制。",
                "pasted": "已粘贴 {rows} 行 {cols} 列。",
                "trimmed": "网格最多放 {rows} 行 {cols} 列，多出的部分没有放进来。",
                "noTable": "这个文件里没有表格。",
                "fileType": "拖进来的需要是 4 MB 以内的 CSV、TSV、Markdown 或文本文件。",
                "cleared": "已清空表格。",
                "deleted": "已删除。",
            },
        },
        "mermaid": {
            "templates": "模板",
            "code": "Mermaid 代码",
            "preview": "{kind}预览",
            "syntax": "{label}写法",
            "png": "下载 PNG",
            "copy_image": "复制图片",
            "svg": "下载 SVG",
            "markdown": "复制 Markdown",
            "link": "复制链接",
            "undo": "撤销",
            "zoom": "缩放",
            "zoom_out": "缩小",
            "zoom_in": "放大",
            "fit": "适应窗口",
            "app_title": "在笔记里画同样的图",
            "app_text": "妙言是 Mac、iPhone 和 iPad 上的 Markdown 笔记本，预览里用的就是这份 Mermaid，把代码放进 mermaid 代码块，画出来就是这张图。",
            "app_alt": "Mac 上的妙言，左边是 Mermaid 代码，右边预览里是画好的流程图",
            "app_shot": "split",
            "strings": {
                "loading": "正在加载 Mermaid…",
                "loadFailed": "Mermaid 没加载上，检查网络后刷新页面。",
                "replaced": "已换成这个模板。",
                "copiedMarkdown": "已复制成 Markdown 代码块。",
                "copiedImage": "图片已复制，可以直接粘贴。",
                "copiedLink": "链接已复制，打开就是这张图。",
                "copyFailed": "这个浏览器不允许复制。",
                "exportFailed": "这个浏览器存不了这张图。",
                "empty": "写一段 Mermaid 就能画出图。",
                "oldBrowser": "这个浏览器打不开图表链接，更新一下或者换个浏览器打开。",
            },
        },
        "notes_clean": {
            "open": "打开 .md / .zip",
            "preset_label": "示例",
            "presets": {"roam": "Roam Research", "notion": "Notion", "logseq": "Logseq / Obsidian"},
            "flatten": "展平顶层大纲",
            "wikilinks": "保留 [[双链]]",
            "code": "导出的原文",
            "output": "清理后的 Markdown",
            "copy": "复制 Markdown",
            "download": "下载 .md",
            "app_title": "用妙言打开清理好的文件夹",
            "app_text": "妙言是 Mac、iPhone 和 iPad 原生 Markdown 笔记本，直接把笔记位置指到整理好的文件夹即可，支持双链、反向链接、#标签搜索、iCloud 同步与版本历史，一次买断无订阅。",
            "app_alt": "Mac 上的妙言，左边是 Markdown，右边是它的预览",
            "app_shot": "split",
            "samples": {
                "roam": "- {{[[TODO]]}} 整理 [[January 2nd, 2026]] 会议记录 #[[产品计划]]\n    - {{[[DONE]]}} 标记 ^^本地优先 Markdown^^ 迁移清单\n    - 作者:: [[Tw93]]\n    - 检查云端图片 ![](https://firebasestorage.googleapis.com/v0/b/roam/photo.png)\n- 行内代码保持不动：`{{[[TODO]]}}`",
                "notion": "# 本周计划\n\n<aside>\n💡 把笔记存成普通 .md 文件，任何编辑器和 AI 工具都能直接读写。\n</aside>\n\n关联文档：[路线图](%E8%B7%AF%E7%BA%BF%E5%9B%BE%20a1b2c3d4e5f678901234567890abcdef.md) 与 [Q1 复盘](Work%2000112233445566778899aabbccddeeff/Q1%20%E5%A4%8D%E7%9B%98%2011223344556677889900aabbccddeeff.md)。\n\n![架构图](%E6%9C%AC%E5%91%A8%E8%AE%A1%E5%88%92%20a1b2c3d4e5f678901234567890abcdef/arch.png)",
                "logseq": "- TODO 迁移本地笔记\n  id:: 65f0a1b2-3c4d-5e6f-7a8b-9c0d1e2f3a4b\n  collapsed:: true\n- DONE 核对 [[项目计划#^blk123|计划]] 里的反向链接\n- ![[diagram.png|600]]",
            },
            "strings": {
                "changed": "已清理 {n} 处。",
                "changedOne": "已清理 1 处。",
                "clean": "已是标准 Markdown。",
                "statTasks": "{n} 处任务",
                "statLinks": "{n} 处链接",
                "statDates": "{n} 处日期",
                "statCallouts": "{n} 处提示块",
                "statImages": "{n} 处图片路径",
                "warnRefs": "检测到 {n} 处 Roam 块引用，建议手动检查。",
                "warnRemote": "检测到 {n} 张 Roam 云端图片，取消订阅前记得先下载到本地。",
                "opened": "已打开 {name}。",
                "openedRenamed": "已打开 {name}（下载文件名：{clean}）。",
                "readingZip": "正在浏览器本地清理 ZIP 压缩包…",
                "zipDone": "已清理 {notes} 篇笔记（修正 {changes} 处，整理 {images} 张图片到 i/）。",
                "zipCsvs": "已原样保留 {n} 个 CSV 数据库文件。",
                "zipTooBig": "请打开 60 MB 以内的 .zip 压缩包。",
                "zipFailed": "无法读取这个 ZIP 压缩包。",
                "fileType": "支持 5 MB 以内的 .md/.txt，或 60 MB 以内的 .zip 导出包。",
                "downloadMd": "下载 .md",
                "downloadZip": "下载清理后的 .zip",
                "copied": "已复制。",
                "copyFailed": "这个浏览器不允许复制。",
                "exportFailed": "这个浏览器存不了这个文件。",
            },
        },
    },
}

DEFAULT_TEMPLATE = "flowchart"


class BuildError(Exception):
    pass


def route(lang, slug=None):
    """A tool's page, or with no slug the page that lists every tool."""
    base = "/zh/tools/" if lang == "zh" else "/tools/"
    return f"{base}{slug}/" if slug else base


def output(lang, slug=None):
    return ROOT / route(lang, slug).strip("/") / "index.html"


def load_tools():
    return json.loads((SRC / "index.json").read_text(encoding="utf-8"))["tools"]


def render_prose(slug, lang):
    md = markdown.Markdown(
        extensions=["extra", "toc", "sane_lists"],
        extension_configs={"toc": {"slugify": slugify_unicode, "permalink": False}},
    )
    out = md.convert((SRC / f"{slug}.{lang}.md").read_text(encoding="utf-8"))
    return re.sub(r'<a href="(https?://(?!miaoyan\.app)[^"]+)">', r'<a href="\1" target="_blank" rel="noopener">', out)


def plain(fragment):
    import html
    return html.unescape(re.sub(r"<[^>]+>", "", fragment)).strip()


def faq_pairs(body, lang):
    section = re.search(rf"<h2[^>]*>{re.escape(UI[lang]['faq'])}</h2>(.*?)(?=<h2[ >]|\Z)", body, re.S)
    if not section:
        return []
    return [(plain(q), re.sub(r"\s+", " ", plain(a))) for q, a in re.findall(r"<h3[^>]*>(.*?)</h3>(.*?)(?=<h3[ >]|\Z)", section.group(1), re.S)]


def fold_faq(body, lang):
    """The FAQ as the homepage draws it: each question a closed <details> under
    the section's heading (maintainer 2026-11-25: answers laid open made the
    page under the tool read as a wall of text). FAQPage data still comes from
    faq_pairs, and a closed answer is still in the page for search."""
    section = re.search(rf"(<h2[^>]*>{re.escape(UI[lang]['faq'])}</h2>)(.*?)(?=<h2[ >]|\Z)", body, re.S)
    if not section:
        return body
    items = "".join(
        # One span, so a question with inline code stays one flex item
        # beside the +, rather than its words, code and "?" spreading apart.
        f"<details><summary><span>{q.strip()}</span></summary>{a.strip()}</details>"
        for q, a in re.findall(r"<h3[^>]*>(.*?)</h3>(.*?)(?=<h3[ >]|\Z)", section.group(2), re.S)
    )
    folded = f'<section class="faq tool-faq">{section.group(1)}{items}</section>\n'
    return body[:section.start()] + folded + body[section.end():]


def head(lang, *, title, desc, canonical, en_url, zh_url, jsonld):
    lang_attr = site.lang_entry(lang)[2]
    image = f"{SITE}/assets/shots/og-{lang}.jpg"
    return f"""<!DOCTYPE html>
<html lang="{lang_attr}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="theme-color" content="#fbfaf6">
<meta name="robots" content="max-image-preview:large">
<meta name="apple-itunes-app" content="app-id=6759252269">
<script>document.documentElement.classList.add('js')</script>
<title>{esc(title)}</title>
<meta name="description" content="{esc(desc)}">
<link rel="canonical" href="{canonical}">
<link rel="alternate" hreflang="en" href="{en_url}">
<link rel="alternate" hreflang="zh-CN" href="{zh_url}">
<link rel="alternate" hreflang="zh-Hans" href="{zh_url}">
<link rel="alternate" hreflang="x-default" href="{en_url}">
<meta property="og:type" content="website">
<meta property="og:url" content="{canonical}">
<meta property="og:title" content="{esc(title)}">
<meta property="og:description" content="{esc(desc)}">
<meta property="og:image" content="{image}">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:creator" content="@HiTw93">
<meta name="twitter:image" content="{image}">
{site.ICONS}
{site.font_preload(lang)}{site.HEAD_ASSETS}
<script type="application/ld+json">{json.dumps(jsonld, ensure_ascii=False)}</script>
</head>
"""


def shell(lang, slug, main, tail):
    menu = [(k, route(k, slug)) for k in LANGS]
    header = site.header_html(lang, home=site.lang_entry(lang)[1], menu=menu)
    footer = site.footer_html(lang, faq_href=f"{site.lang_entry(lang)[1]}#faq")
    return f"""<body>
<div class="wrap">
{header}
{main}
</div>
{footer}
{tail}
{site.page_script(site.STORE_JS, site.LANG_JS)}
{site.ANALYTICS}
</body>
</html>
"""


def template_data(lang):
    out = []
    for t in mermaid_assets.templates():
        code = t[lang]["code"]
        h = mermaid_assets.digest(code)
        if not mermaid_assets.svg_path(h).exists():
            raise BuildError(f"template {t['id']} ({lang}): img/mermaid/{h}.svg is missing; run node scripts/render-mermaid.mjs")
        w, hh = mermaid_assets.svg_size(h)
        out.append({
            "id": t["id"],
            "label": t[lang]["label"],
            "kind": mermaid_assets.kind(code, lang),
            "code": code,
            "svg": f"/img/mermaid/{h}.svg",
            "width": w,
            "height": hh,
            "syntax": (site.blog_path(lang) + t["post"] + "/") if t.get("post") else None,
            "syntaxLabel": UI[lang]["mermaid"]["syntax"].format(label=t[lang]["label"]),
        })
    return out


def versioned(path):
    """A site path with ?v= its content hash; vercel.json caches these for a year."""
    return f"/{path}?v={hashlib.sha256((ROOT / path).read_bytes()).hexdigest()[:12]}"


def script_json(data):
    return json.dumps(data, ensure_ascii=False, separators=(",", ":")).replace("</", "<\\/")


ICON = {
    "minus": '<svg viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><path d="M3.5 8h9"/></svg>',
    "plus": '<svg viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><path d="M3.5 8h9M8 3.5v9"/></svg>',
    "fit": '<svg viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M2.5 6V2.5H6M10 2.5h3.5V6M13.5 10v3.5H10M6 13.5H2.5V10"/></svg>',
    "expand": '<svg class="tool-full-on" viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M9.5 2.5h4v4M13.5 2.5L9 7M6.5 13.5h-4v-4M2.5 13.5L7 9"/></svg>',
    "collapse": '<svg class="tool-full-off" viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M13.5 6.5h-4v-4M9.5 6.5l4-4M2.5 9.5h4v4M6.5 9.5l-4 4"/></svg>',
}


ACTIONS_RE = re.compile(r'\n    <div class="tool-actions">.*?\n    </div>', re.S)
BAR_RE = re.compile(r'\n    <div class="(?:tool-templates|table-bar)"[^>]*>.*?</div>(?=\n    <div)', re.S)


# Save to MiaoYan (assets/tools/save-to-miaoyan.js): which text each tool
# hands to the app, and the fence that keeps a diagram a diagram there, the
# same block its Copy Markdown gives. The theme page has no Markdown to give.
SAVE_SOURCE = {
    "mermaid-editor": ("#mermaid-code", "mermaid"),
    "markmap-editor": ("#markmap-code", "markmap"),
    "markdown-table-generator": ("#table-md", ""),
    "markdown-viewer": ("#viewer-code", ""),
    "markdown-to-pdf": ("#viewer-code", ""),
    "markdown-to-wechat": ("#viewer-code", ""),
    "markdown-to-html": ("#html-code", ""),
    "markdown-to-word": ("#viewer-code", ""),
    "markdown-to-image": ("#viewer-code", ""),
    "markdown-word-counter": ("#counter-code", ""),
    "markdown-diff": ("#diff-right", ""),
    "latex-equation-editor": ("#latex-code", "latex"),
    "markdown-slides": ("#ppt-code", ""),
    "html-to-markdown": ("#h2m-code", ""),
    "chinese-typography-cleaner": ("#typography-code", ""),
    "notes-to-markdown": ("#notes-output", ""),
}
SAVE_COPY = {
    "en": {"label": "Save to MiaoYan", "missing": "Don't have MiaoYan yet? Get it from the App Store, then save again.",
           "empty": "Nothing to save yet.", "long": "Too long to send to MiaoYan this way. Copy it and paste it into a new note."},
    "zh": {"label": "存进妙言", "missing": "还没装妙言的话，先从 App Store 装上再来存。",
           "empty": "还没有可以存的内容。", "long": "内容太长，没法直接存进妙言，全选复制后粘贴到妙言里就好。"},
}


def save_button(lang, tool, *, status, source="", fence="", cls="btn btn-ghost"):
    """The hidden button save-to-miaoyan.js shows on a Mac."""
    c = SAVE_COPY[lang]
    attrs = f' data-source="{esc(source)}"' if source else ""
    attrs += f' data-fence="{esc(fence)}"' if fence else ""
    return (f'<button type="button" class="{cls}" data-miaoyan-save data-tool="{esc(tool)}" data-status="{esc(status)}"{attrs}'
            f' data-missing="{esc(c["missing"])}" data-empty="{esc(c["empty"])}" data-long="{esc(c["long"])}" hidden>{esc(c["label"])}</button>')


def with_save(tool_html, lang, slug):
    if slug not in SAVE_SOURCE:
        return tool_html
    status = re.search(r'id="([a-z0-9-]+-status)"', tool_html)
    if not status:
        raise BuildError(f"{slug} has no status line for Save to MiaoYan")
    # It sits at the end of the status line under the panes, not in the
    # toolbar, where a sixth action broke the row at 1024 to 1440 (the viewer,
    # Mermaid, Word, image and slides pages, measured 2026-11-25).
    foot = re.search(r'\n    <div class="tool-foot">.*?\n    </div>', tool_html, re.S)
    if not foot:
        raise BuildError(f"{slug} has no status line for Save to MiaoYan")
    source, fence = SAVE_SOURCE[slug]
    if f'id="{source[1:]}"' not in tool_html:
        raise BuildError(f"{slug} has no {source} to save")
    block = foot.group(0)
    end = block.rindex("\n    </div>")
    block = block[:end] + "\n      " + save_button(lang, slug, status="#" + status.group(1), source=source, fence=fence, cls="tool-save") + block[end:]
    return tool_html[:foot.start()] + block + tool_html[foot.end():]


def toolbar(tool_html, lang):
    """The tool's own controls on the left and its actions on the right, in one
    row above the panes, so the first screen holds everything the tool does;
    the row ends with the switch that gives the tool the whole screen
    (assets/tools/tool-shell.js)."""
    actions = ACTIONS_RE.search(tool_html)
    if not actions:
        raise BuildError("a tool has no tool-actions block")
    html = tool_html[:actions.start()] + tool_html[actions.end():]
    ui = UI[lang]
    full = (f'\n      <button type="button" class="tool-full" aria-pressed="false" aria-label="{esc(ui["fullscreen"])}" title="{esc(ui["fullscreen"])}"'
            f' data-on="{esc(ui["fullscreen"])}" data-off="{esc(ui["exit_fullscreen"])}">{ICON["expand"]}{ICON["collapse"]}</button>')
    block = (actions.group(0)
             .replace('class="btn btn-primary"', 'class="tool-chip tool-chip-primary"')
             .replace('class="btn btn-ghost"', 'class="tool-chip"'))
    block = block[:block.rindex("\n    </div>")] + full.replace("\n      ", "\n    ") + "\n    </div>"
    bar = BAR_RE.search(html)
    if bar:
        return html[:bar.start()] + '\n    <div class="tool-bar">' + bar.group(0).replace("\n    ", "\n      ") + block.replace("\n    ", "\n      ") + "\n    </div>" + html[bar.end():]
    head = html.index(">") + 1
    return html[:head] + '\n    <div class="tool-bar">' + block.replace("\n    ", "\n      ") + "\n    </div>" + html[head:]


def tool_page(tool, lang, *, category, tool_html, data_id, data, script, before=(), system="Any"):
    """One tool page: title and lede, the tool, the prose with its FAQ, then the
    one quiet way into MiaoYan at the end, above the footer."""
    tool_html = toolbar(with_save(tool_html, lang, tool["slug"]), lang)
    ui = UI[lang]
    meta = tool[lang]
    slug = tool["slug"]
    key = PAGE_KEY[slug]
    copy = ui[key]
    canonical = SITE + route(lang, slug)
    prose = render_prose(slug, lang)
    faqs = faq_pairs(prose, lang)
    home = SITE + site.lang_entry(lang)[1]
    graph = [
        {
            "@type": "BreadcrumbList",
            "itemListElement": [
                {"@type": "ListItem", "position": 1, "name": ui["home_name"], "item": home},
                {"@type": "ListItem", "position": 2, "name": ui["hub"]["title"], "item": SITE + route(lang)},
                {"@type": "ListItem", "position": 3, "name": meta["title"], "item": canonical},
            ],
        },
        {
            "@type": "WebApplication",
            "@id": canonical + "#app",
            "name": meta["title"],
            "description": meta["description"],
            "url": canonical,
            "inLanguage": site.lang_entry(lang)[2],
            "applicationCategory": category,
            "operatingSystem": system,
            "browserRequirements": "Requires JavaScript",
            "isAccessibleForFree": True,
            "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
            "author": AUTHOR,
            "publisher": PUBLISHER,
        },
    ]
    if faqs:
        graph.append({
            "@type": "FAQPage",
            "mainEntity": [{"@type": "Question", "name": q, "acceptedAnswer": {"@type": "Answer", "text": a}} for q, a in faqs],
        })
    out = head(
        lang, title=meta["head_title"], desc=meta["description"], canonical=canonical,
        en_url=SITE + route("en", slug), zh_url=SITE + route("zh", slug),
        jsonld={"@context": "https://schema.org", "@graph": graph},
    )
    store = site.store_url(lang)
    shot = f"/assets/shots/{lang}-{copy['app_shot']}-1400.webp"
    rel = related_html(slug, lang)
    main = f"""<main class="tool-page">
  <nav class="blog-crumb" aria-label="Breadcrumb"><a href="{route(lang)}">{esc(ui["hub"]["title"])}</a></nav>
  <h1 class="section-title">{esc(meta["title"])}</h1>
  <p class="section-lede">{esc(meta["lede"])}</p>
{tool_html}
  <div class="blog-body tool-body">
{fold_faq(prose, lang)}
  </div>
{rel}  <section class="tool-app" aria-labelledby="tool-app-title">
    <div class="tool-app-text">
      <h2 class="tool-app-title" id="tool-app-title">{esc(copy["app_title"])}</h2>
      <p>{esc(copy["app_text"])}</p>
      <a class="btn btn-ghost" href="{store}" target="_blank" rel="noopener" data-store>{site.APPLE}{esc(ui["app_cta"])}</a>
    </div>
    <figure class="tool-app-shot"><img src="{shot}" width="1400" height="910" alt="{esc(copy["app_alt"])}" loading="lazy" decoding="async"></figure>
  </section>
</main>"""
    tail = (
        f'<script type="application/json" id="{data_id}">{script_json(data)}</script>\n'
        + "".join(f'<script src="{versioned(s)}" defer></script>\n' for s in ("assets/tools/tool-shell.js", "assets/tools/save-to-miaoyan.js") + tuple(before))
        + f'<script src="{versioned(script)}" defer></script>'
    )
    return out + shell(lang, slug, main, tail)


def mermaid_page(tool, lang):
    ui = UI[lang]["mermaid"]
    templates = template_data(lang)
    first = next(t for t in templates if t["id"] == DEFAULT_TEMPLATE)
    chips = "".join(
        f'<button type="button" class="tool-chip" data-template="{t["id"]}" aria-pressed="{"true" if t is first else "false"}">{esc(t["label"])}</button>'
        for t in templates
    )
    syntax = (
        f'<a class="tool-syntax" id="mermaid-syntax" href="{first["syntax"]}">{esc(first["syntaxLabel"])}</a>'
        if first["syntax"] else '<a class="tool-syntax" id="mermaid-syntax" hidden></a>'
    )
    lines = "".join(f"<span>{i}</span>" for i in range(1, first["code"].count("\n") + 2))
    zoom = "".join(
        f'<button type="button" class="tool-zoom-btn" data-zoom="{k}" aria-label="{esc(ui[label])}" title="{esc(ui[label])}">{ICON[icon]}</button>'
        for k, label, icon in (("out", "zoom_out", "minus"), ("in", "zoom_in", "plus"), ("fit", "fit", "fit"))
    )
    data = {
        "lang": lang,
        "default": DEFAULT_TEMPLATE,
        "templates": templates,
        "config": mermaid_assets.CONFIG,
        "vendor": [versioned(p) for p in sorted(mermaid_assets.VENDOR, key=lambda p: "mermaid-" in p)],
        "preview": ui["preview"],
        "strings": ui["strings"],
    }
    tool_html = f"""  <div class="tool" id="mermaid-tool">
    <div class="tool-templates" role="group" aria-label="{esc(ui["templates"])}">{chips}</div>
    <div class="tool-grid">
      <div class="tool-editor">
        <div class="tool-gutter" aria-hidden="true"><div class="tool-lines" id="mermaid-lines">{lines}</div></div>
        <label class="visually-hidden" for="mermaid-code">{esc(ui["code"])}</label>
        <textarea id="mermaid-code" class="tool-code" spellcheck="false" autocapitalize="off" autocomplete="off" autocorrect="off" wrap="off">{esc(first["code"])}</textarea>
      </div>
      <div class="tool-preview" id="mermaid-frame">
        <div class="tool-canvas" id="mermaid-preview" role="img" aria-label="{esc(ui["preview"].format(kind=first["kind"]))}"><img src="{first["svg"]}" width="{first["width"]}" height="{first["height"]}" alt="" fetchpriority="high"></div>
        <div class="tool-zoom" role="group" aria-label="{esc(ui["zoom"])}">{zoom}</div>
      </div>
    </div>
    <div class="tool-foot">
      <p class="tool-status" id="mermaid-status" role="status" aria-live="polite"></p>
      <button type="button" class="tool-undo" id="mermaid-undo" hidden>{esc(ui["undo"])}</button>
      {syntax}
    </div>
    <div class="tool-actions">
      <button type="button" class="btn btn-primary" data-action="png">{esc(ui["png"])}</button>
      <button type="button" class="btn btn-ghost" data-action="image" hidden>{esc(ui["copy_image"])}</button>
      <button type="button" class="btn btn-ghost" data-action="svg">{esc(ui["svg"])}</button>
      <button type="button" class="btn btn-ghost" data-action="markdown">{esc(ui["markdown"])}</button>
      <button type="button" class="btn btn-ghost" data-action="link">{esc(ui["link"])}</button>
    </div>
  </div>"""
    return tool_page(tool, lang, category="DesignApplication", tool_html=tool_html,
                     data_id="mermaid-data", data=data, script="assets/tools/mermaid-editor.js")


# The table generator's Markdown, the same as assets/tools/markdown-table-generator.js
# writes it, so the page arrives with the right output before any script runs.
WIDE = (
    (0x1100, 0x115F), (0x231A, 0x231B), (0x23E9, 0x23EC), (0x23F0, 0x23F0), (0x23F3, 0x23F3),
    (0x25FD, 0x25FE), (0x2614, 0x2615), (0x2648, 0x2653), (0x267F, 0x267F), (0x2693, 0x2693),
    (0x26A1, 0x26A1), (0x26AA, 0x26AB), (0x26BD, 0x26BE), (0x26C4, 0x26C5), (0x26CE, 0x26CE),
    (0x26D4, 0x26D4), (0x26EA, 0x26EA), (0x26F2, 0x26F3), (0x26F5, 0x26F5), (0x26FA, 0x26FA),
    (0x26FD, 0x26FD), (0x2705, 0x2705), (0x270A, 0x270B), (0x2728, 0x2728), (0x274C, 0x274C),
    (0x274E, 0x274E), (0x2753, 0x2755), (0x2757, 0x2757), (0x2795, 0x2797), (0x27B0, 0x27B0),
    (0x27BF, 0x27BF), (0x2B1B, 0x2B1C), (0x2B50, 0x2B50), (0x2B55, 0x2B55),
    (0x2E80, 0x303E), (0x3041, 0x33FF), (0x3400, 0x4DBF), (0x4E00, 0x9FFF),
    (0xA000, 0xA4CF), (0xA960, 0xA97F), (0xAC00, 0xD7A3), (0xF900, 0xFAFF), (0xFE30, 0xFE4F),
    (0xFF00, 0xFF60), (0xFFE0, 0xFFE6), (0x1F004, 0x1F004), (0x1F0CF, 0x1F0CF), (0x1F18E, 0x1F18E),
    (0x1F191, 0x1F19A), (0x1F200, 0x1F202), (0x1F210, 0x1F23B), (0x1F240, 0x1F248), (0x1F250, 0x1F251),
    (0x1F300, 0x1F64F), (0x1F680, 0x1F6FF), (0x1F7E0, 0x1F7EB), (0x1F90C, 0x1F9FF), (0x1FA70, 0x1FAFF),
    (0x20000, 0x3FFFD),
)
ZERO = ((0x0300, 0x036F), (0x200B, 0x200F), (0x20D0, 0x20FF), (0xFE00, 0xFE0F), (0x1F3FB, 0x1F3FF), (0xE0020, 0xE007F))
# String.prototype.trim()'s set, so a cell trims the same in both places.
JS_SPACE = "\t\n\v\f\r \u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a\u2028\u2029\u202f\u205f\u3000\ufeff"


def char_width(ch):
    cp = ord(ch)
    if cp < 0x300:
        return 1
    if any(a <= cp <= b for a, b in ZERO):
        return 0
    return 2 if any(a <= cp <= b for a, b in WIDE) else 1


def text_width(s):
    return sum(char_width(c) for c in s)


def table_cell(s):
    return re.sub(r"\\?\|", r"\\|", s.strip(JS_SPACE))


def table_markdown(rows, align, pad=True):
    cells = [[table_cell(c) for c in r] for r in rows]
    marks = {"left": (":", ""), "center": (":", ":"), "right": ("", ":")}
    if not pad:
        rule = [{"left": ":---", "center": ":---:", "right": "---:"}.get(a, "---") for a in align]
        lines = [cells[0], rule] + cells[1:]
        return "\n".join("| " + " | ".join(r) + " |" for r in lines)
    widths = [max([3] + [text_width(r[c]) for r in cells]) for c in range(len(align))]

    def fit(s, c):
        gap = widths[c] - text_width(s)
        if align[c] == "right":
            return " " * gap + s
        if align[c] == "center":
            return " " * (gap // 2) + s + " " * (gap - gap // 2)
        return s + " " * gap

    rule = []
    for c, a in enumerate(align):
        head, tail = marks.get(a, ("", ""))
        rule.append(head + "-" * (widths[c] - len(head) - len(tail)) + tail)
    out = ["| " + " | ".join(fit(s, c) for c, s in enumerate(cells[0])) + " |", "| " + " | ".join(rule) + " |"]
    out += ["| " + " | ".join(fit(s, c) for c, s in enumerate(r)) + " |" for r in cells[1:]]
    return "\n".join(out)


def table_markdown_html(text):
    """The output as shown on the page: wide characters sit in a two-column box,
    so the columns line up in a monospace font whose CJK fallback is narrower."""
    return "".join(f'<span class="w">{esc(c)}</span>' if char_width(c) == 2 else esc(c) for c in text)


ICON_ALIGN = {
    "left": '<svg viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><path d="M2.5 4h11M2.5 8h7M2.5 12h9"/></svg>',
    "center": '<svg viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><path d="M2.5 4h11M4.5 8h7M3.5 12h9"/></svg>',
    "right": '<svg viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><path d="M2.5 4h11M6.5 8h7M4.5 12h9"/></svg>',
}
ICON_X = '<svg viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><path d="M4.5 4.5l7 7M11.5 4.5l-7 7"/></svg>'


def table_grid_html(rows, align, ui):
    """The grid, built the way the script builds it, so its first render changes nothing."""
    def fmt(key, **kw):
        return esc(ui[key].format(**kw))

    ctrl = ""
    for c, a in enumerate(align):
        buttons = "".join(
            f'<button type="button" class="table-btn" data-align="{k}" aria-pressed="{"true" if a == k else "false"}" aria-label="{esc(ui["align_" + k])}" title="{esc(ui["align_" + k])}">{ICON_ALIGN[k]}</button>'
            for k in ("left", "center", "right")
        )
        ctrl += (
            f'<td><div class="table-col-ctrl"><div class="table-align" role="group" aria-label="{fmt("align_group", col=c + 1)}">{buttons}</div>'
            f'<button type="button" class="table-btn table-x" data-del-col="{c}" aria-label="{fmt("del_col", col=c + 1)}" title="{fmt("del_col", col=c + 1)}">{ICON_X}</button></div></td>'
        )
    body = ""
    for r, row in enumerate(rows):
        cells = "".join(
            f'<td data-align="{align[c] or "none"}"><input class="table-cell" type="text" value="{esc(v)}" aria-label="{fmt("cell", row=r + 1, col=c + 1)}" spellcheck="false" autocomplete="off" autocapitalize="off"></td>'
            for c, v in enumerate(row)
        )
        body += (
            f'<tr{" class=\"is-head\"" if r == 0 else ""}>{cells}<td class="table-end">'
            f'<button type="button" class="table-btn table-x" data-del-row="{r}" aria-label="{fmt("del_row", row=r + 1)}" title="{fmt("del_row", row=r + 1)}">{ICON_X}</button></td></tr>'
        )
    return f'<table class="table-grid" id="table-grid"><thead><tr class="table-ctrl">{ctrl}<td class="table-end"></td></tr></thead><tbody>{body}</tbody></table>'


def table_page(tool, lang):
    ui = UI[lang]["table"]
    start = json.loads((SRC / "markdown-table-generator.json").read_text(encoding="utf-8"))[lang]
    rows, align = start["rows"], start["align"]
    md = table_markdown(rows, align)
    data = {
        "lang": lang,
        "start": start,
        "ui": {k: ui[k] for k in ("cell", "align_group", "align_left", "align_center", "align_right", "del_col", "del_row")},
        "icons": {"x": ICON_X, **ICON_ALIGN},
        "strings": ui["strings"],
    }
    tool_html = f"""  <div class="tool table-tool" id="table-tool">
    <div class="table-bar">
      <button type="button" class="tool-chip" data-op="row">{esc(ui["add_row"])}</button>
      <button type="button" class="tool-chip" data-op="col">{esc(ui["add_col"])}</button>
      <label class="table-pad"><input type="checkbox" id="table-pad" checked>{esc(ui["pad"])}</label>
      <button type="button" class="tool-chip table-clear" data-op="clear">{esc(ui["clear"])}</button>
    </div>
    <div class="table-wrap" id="table-wrap">{table_grid_html(rows, align, ui)}</div>
    <div class="table-out">
      <pre class="table-md" id="table-md" tabindex="0" aria-label="{esc(ui["output"])}">{table_markdown_html(md)}</pre>
    </div>
    <div class="tool-foot">
      <p class="tool-status" id="table-status" role="status" aria-live="polite"></p>
      <button type="button" class="tool-undo" id="table-undo" hidden>{esc(ui["undo"])}</button>
    </div>
    <div class="tool-actions">
      <button type="button" class="btn btn-primary" data-action="copy">{esc(ui["copy"])}</button>
    </div>
  </div>"""
    return tool_page(tool, lang, category="DeveloperApplication", tool_html=tool_html,
                     data_id="table-data", data=data, script="assets/tools/markdown-table-generator.js")


PREVIEW_CSS = ("typography", "theme-light", "base", "diagrams")
# What MiaoYan's HTML export sets on top of the stylesheets (HtmlManager.previewStyle
# with the default 16px size and the export width), and its code font stack.
PREVIEW_PAGE_CSS = (
    ':root { --code-text-font: SFMono-Regular, Menlo, Consolas, "Liberation Mono", "Courier New", monospace; } '
    "html { font-size: 16px; padding-top: 24px; } #write { max-width: 760px; margin: 0 auto; }"
)


def viewer_page(tool, lang):
    """The Markdown viewer, and its focused single-goal views: PDF, WeChat, Word and long image."""
    slug = tool["slug"]
    word = slug == "markdown-to-word"
    image = slug == "markdown-to-image"
    pdf = slug == "markdown-to-pdf"
    wechat = slug == "markdown-to-wechat"
    phone_default = image or wechat
    ui = UI[lang]["viewer"]
    sample = (SRC / f"markdown-viewer-sample.{lang}.md").read_text(encoding="utf-8").rstrip("\n")
    data = {
        "lang": lang,
        "parser": [versioned("assets/vendor/markdown-it-14.1.0.min.js"), versioned("assets/vendor/highlight-11.5.1.min.js")],
        "katex": [versioned("assets/vendor/katex-0.16.47.min.js"), versioned("assets/vendor/katex/mhchem.min.js")],
        "katexCss": versioned("assets/vendor/katex/katex.min.css"),
        "mermaid": [versioned(p) for p in sorted(mermaid_assets.VENDOR, key=lambda p: "mermaid-" in p)],
        "mermaidConfig": mermaid_assets.CONFIG,
        "css": [versioned(f"assets/vendor/preview/{c}.css") for c in PREVIEW_CSS],
        "pageCss": PREVIEW_PAGE_CSS,
        "site": SITE,
        # The Chinese viewer and both languages of the WeChat formatter turn external links into bottom references.
        "wechat": wechat or lang == "zh",
        "strings": ui["strings"],
        "docx": [versioned("assets/vendor/docx-9.15.3.js")],
    }
    if pdf:
        data["tool"] = "markdown-to-pdf"
        data["draftKey"] = "miaoyan.markdown-to-pdf.draft"
        actions = (
            f'<button type="button" class="btn btn-primary" data-action="pdf">{esc(ui["pdf"])}</button>'
            f'<button type="button" class="btn btn-ghost" data-action="html">{esc(ui["html"])}</button>'
            f'<button type="button" class="btn btn-ghost" data-action="md">{esc(ui["md"])}</button>'
        )
    elif wechat:
        data["tool"] = "markdown-to-wechat"
        data["draftKey"] = "miaoyan.markdown-to-wechat.draft"
        actions = (
            f'<button type="button" class="btn btn-primary" data-action="copy">{esc(ui["copy_wechat"])}</button>'
            f'<button type="button" class="btn btn-ghost" data-action="png">{esc(ui["png"])}</button>'
            f'<button type="button" class="btn btn-ghost" data-action="md">{esc(ui["md"])}</button>'
        )
    elif image:
        data["tool"] = "markdown-to-image"
        data["draftKey"] = "miaoyan.markdown-to-image.draft"
        actions = (
            f'<button type="button" class="btn btn-primary" data-action="png">{esc(ui["png"])}</button>'
            f'<button type="button" class="btn btn-ghost" data-action="copyimage" hidden>{esc(ui["copy_image"])}</button>'
            f'<button type="button" class="btn btn-ghost" data-action="md">{esc(ui["md"])}</button>'
        )
    elif word:
        data["tool"] = "markdown-to-word"
        data["draftKey"] = "miaoyan.markdown-to-word.draft"
        actions = (
            f'<button type="button" class="btn btn-primary" data-action="docx">{esc(ui["docx"])}</button>'
            f'<button type="button" class="btn btn-ghost" data-action="pdf">{esc(ui["pdf"])}</button>'
            f'<button type="button" class="btn btn-ghost" data-action="md">{esc(ui["md"])}</button>'
        )
    else:
        caret = '<svg viewBox="0 0 10 6" width="10" height="6" aria-hidden="true"><path d="M1 1l4 4 4-4" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round"/></svg>'
        menu_items = "".join(
            f'<button type="button" class="tool-menu-item" role="menuitem" data-action="{k}">{esc(ui[k])}</button>'
            for k in ("docx", "pdf", "html", "md")
        )
        actions = (
            f'<button type="button" class="btn btn-primary" data-action="copy">{esc(ui["copy"])}</button>'
            f'<div class="tool-menu">'
            f'<button type="button" class="tool-chip tool-menu-btn" aria-expanded="false" aria-haspopup="menu">{esc(ui["export"])}{caret}</button>'
            f'<div class="tool-menu-list" role="menu" hidden>{menu_items}</div>'
            f"</div>"
        )
    tool_html = f"""  <div class="tool viewer-tool" id="viewer-tool">
    <div class="table-bar">
      <label class="tool-chip viewer-open">{esc(ui["open"])}<input type="file" id="viewer-file" accept=".md,.markdown,.mdown,.mkd,.txt,text/markdown,text/plain" class="visually-hidden"></label>
      <button type="button" class="tool-chip" id="viewer-only" aria-pressed="false">{esc(ui["preview_only"])}</button>
      <button type="button" class="tool-chip" id="viewer-phone" aria-pressed="{str(phone_default).lower()}">{esc(ui["phone"])}</button>
    </div>
    <div class="tool-grid viewer-grid" id="viewer-grid">
      <div class="tool-editor">
        <label class="visually-hidden" for="viewer-code">{esc(ui["code"])}</label>
        <textarea id="viewer-code" class="tool-code viewer-code" data-highlight spellcheck="false" autocapitalize="off" autocomplete="off" autocorrect="off" wrap="soft">{esc(sample)}</textarea>
      </div>
      <div class="viewer-frame{' is-phone' if phone_default else ''}"><iframe id="viewer-preview" title="{esc(ui["preview"])}" sandbox="allow-same-origin allow-popups allow-popups-to-escape-sandbox allow-modals" srcdoc="&lt;!doctype html&gt;&lt;title&gt;&lt;/title&gt;"></iframe></div>
    </div>
    <div class="tool-foot">
      <p class="tool-status" id="viewer-status" role="status" aria-live="polite"></p>
      <p class="tool-count" id="viewer-count"></p>
    </div>
    <div class="tool-actions">
      {actions}
    </div>
  </div>"""
    return tool_page(tool, lang, category="UtilitiesApplication", tool_html=tool_html,
                     data_id="viewer-data", data=data, script="assets/tools/markdown-viewer.js",
                     before=("assets/tools/md-highlight.js", "assets/tools/md-editor.js", "assets/tools/md-rules.js"))


def counter_page(tool, lang):
    """Markdown word counter: syntax-highlighted editor on the left, live MiaoYan
    statistics and clickable heading outline on the right."""
    ui = UI[lang]["counter"]
    labels = ui["labels"]
    sample = (SRC / f"markdown-word-counter-sample.{lang}.md").read_text(encoding="utf-8").rstrip("\n")
    data = {"lang": lang, "labels": labels, "strings": ui["strings"]}
    detail_rows = "".join(
        f'<li><span>{esc(labels[k])}</span><b id="stat-{k}">0</b></li>'
        for k in ("cjk", "latin", "chars", "paragraphs", "lines", "sentences", "headings", "code", "links", "images")
    )
    tool_html = f"""  <div class="tool counter-tool" id="counter-tool">
    <div class="table-bar">
      <label class="tool-chip viewer-open">{esc(ui["open"])}<input type="file" id="counter-file" accept=".md,.markdown,.mdown,.mkd,.txt,text/markdown,text/plain" class="visually-hidden"></label>
      <button type="button" class="tool-chip" id="counter-frontmatter" aria-pressed="true">{esc(ui["ignore_fm"])}</button>
      <button type="button" class="tool-chip" id="counter-ignore-code" aria-pressed="true">{esc(ui["ignore_code"])}</button>
      <button type="button" class="tool-chip" id="counter-strip-md" aria-pressed="true">{esc(ui["strip_md"])}</button>
    </div>
    <div class="tool-grid">
      <div class="tool-editor">
        <label class="visually-hidden" for="counter-code">{esc(ui["code"])}</label>
        <textarea id="counter-code" class="tool-code viewer-code" data-highlight spellcheck="false" autocapitalize="off" autocomplete="off" autocorrect="off" wrap="soft">{esc(sample)}</textarea>
      </div>
      <div class="counter-panel" aria-live="polite">
        <div class="counter-kpis">
          <div class="counter-kpi"><p class="counter-kpi-val" id="stat-words">0</p><p class="counter-kpi-label">{esc(labels["words"])}</p></div>
          <div class="counter-kpi"><p class="counter-kpi-val" id="stat-read">0</p><p class="counter-kpi-label">{esc(labels["read"])}</p></div>
          <div class="counter-kpi"><p class="counter-kpi-val" id="stat-speak">0</p><p class="counter-kpi-label">{esc(labels["speak"])}</p></div>
          <div class="counter-kpi"><p class="counter-kpi-val" id="stat-chars-no-space">0</p><p class="counter-kpi-label">{esc(labels["charsNoSpaces"])}</p></div>
        </div>
        <div>
          <p class="counter-section-title">{esc(ui["details_title"])}</p>
          <ul class="counter-details">{detail_rows}</ul>
        </div>
        <div>
          <p class="counter-section-title">{esc(ui["outline_title"])}</p>
          <div id="counter-outline"></div>
        </div>
      </div>
    </div>
    <div class="tool-foot">
      <p class="tool-status" id="counter-status" role="status" aria-live="polite"></p>
      <button type="button" class="tool-undo" id="counter-undo" hidden>{esc(ui["undo"])}</button>
    </div>
    <div class="tool-actions">
      <button type="button" class="btn btn-primary" data-action="copy">{esc(ui["copy"])}</button>
      <button type="button" class="btn btn-ghost" data-action="clear">{esc(ui["clear"])}</button>
    </div>
  </div>"""
    return tool_page(tool, lang, category="UtilitiesApplication", tool_html=tool_html,
                     data_id="counter-data", data=data, script="assets/tools/markdown-word-counter.js",
                     before=("assets/tools/md-highlight.js", "assets/tools/md-editor.js"))


def diff_page(tool, lang):
    """Markdown text diff: two syntax-highlighted editors above a split/unified diff."""
    ui = UI[lang]["diff"]
    data = {"lang": lang, "strings": ui["strings"]}
    tool_html = f"""  <div class="tool diff-tool" id="diff-tool">
    <div class="table-bar">
      <button type="button" class="tool-chip" id="diff-mode" aria-pressed="false">{esc(ui["unified"])}</button>
      <button type="button" class="tool-chip" id="diff-ws" aria-pressed="false">{esc(ui["ignore_ws"])}</button>
      <button type="button" class="tool-chip" id="diff-swap">{esc(ui["swap"])}</button>
    </div>
    <div class="diff-inputs">
      <div class="tool-editor">
        <label class="visually-hidden" for="diff-left">{esc(ui["left_label"])}</label>
        <textarea id="diff-left" class="tool-code viewer-code" data-highlight spellcheck="false" autocapitalize="off" autocomplete="off" autocorrect="off" wrap="soft">{esc(ui["sample_left"])}</textarea>
      </div>
      <div class="tool-editor">
        <label class="visually-hidden" for="diff-right">{esc(ui["right_label"])}</label>
        <textarea id="diff-right" class="tool-code viewer-code" data-highlight spellcheck="false" autocapitalize="off" autocomplete="off" autocorrect="off" wrap="soft">{esc(ui["sample_right"])}</textarea>
      </div>
    </div>
    <div class="diff-out" id="diff-output" role="region" aria-live="polite"></div>
    <div class="tool-foot">
      <p class="tool-status" id="diff-status" role="status" aria-live="polite"></p>
      <button type="button" class="tool-undo" id="diff-undo" hidden>{esc(ui["undo"])}</button>
      <p class="tool-count" id="diff-count"></p>
    </div>
    <div class="tool-actions">
      <button type="button" class="btn btn-primary" data-action="copy">{esc(ui["copy"])}</button>
      <button type="button" class="btn btn-ghost" data-action="clear">{esc(ui["clear"])}</button>
    </div>
  </div>"""
    return tool_page(tool, lang, category="DeveloperApplication", tool_html=tool_html,
                     data_id="diff-data", data=data, script="assets/tools/markdown-diff.js",
                     before=("assets/tools/md-highlight.js",))


def latex_page(tool, lang):
    """LaTeX equation editor with bundled KaTeX + mhchem and 2x PNG export."""
    ui = UI[lang]["latex"]
    templates = ui["templates"]
    chips = "".join(
        f'<button type="button" class="tool-chip" data-tpl="{i}" aria-pressed="{"true" if i == 0 else "false"}">{esc(t["label"])}</button>'
        for i, t in enumerate(templates)
    )
    data = {
        "lang": lang,
        "templates": templates,
        "katex": [versioned("assets/vendor/katex-0.16.47.min.js"), versioned("assets/vendor/katex/mhchem.min.js")],
        "katexCss": versioned("assets/vendor/katex/katex.min.css"),
        "strings": ui["strings"],
    }
    tool_html = f"""  <div class="tool latex-tool" id="latex-tool">
    <div class="tool-templates" role="group" aria-label="{esc(ui["templates_label"])}">{chips}<button type="button" class="tool-chip" id="latex-inline" aria-pressed="false">{esc(ui["inline"])}</button></div>
    <div class="tool-grid">
      <div class="tool-editor">
        <label class="visually-hidden" for="latex-code">{esc(ui["code"])}</label>
        <textarea id="latex-code" class="tool-code viewer-code" spellcheck="false" autocapitalize="off" autocomplete="off" autocorrect="off" wrap="soft">{esc(templates[0]["tex"])}</textarea>
      </div>
      <div class="latex-stage" id="latex-stage" role="img" aria-label="{esc(ui["preview"])}"></div>
    </div>
    <div class="tool-foot">
      <p class="tool-status" id="latex-status" role="status" aria-live="polite"></p>
    </div>
    <div class="tool-actions">
      <button type="button" class="btn btn-primary" data-action="markdown">{esc(ui["copy_md"])}</button>
      <button type="button" class="btn btn-ghost" data-action="png">{esc(ui["png"])}</button>
      <button type="button" class="btn btn-ghost" data-action="tex">{esc(ui["copy_tex"])}</button>
    </div>
  </div>"""
    return tool_page(tool, lang, category="UtilitiesApplication", tool_html=tool_html,
                     data_id="latex-data", data=data, script="assets/tools/latex-equation-editor.js")


def m2h_page(tool, lang):
    """Markdown to HTML: semantic fragment or standalone styled HTML page."""
    ui = UI[lang]["m2h"]
    sample = (SRC / f"markdown-viewer-sample.{lang}.md").read_text(encoding="utf-8").rstrip("\n")
    data = {
        "lang": lang,
        "parser": [versioned("assets/vendor/markdown-it-14.1.0.min.js"), versioned("assets/vendor/highlight-11.5.1.min.js")],
        "css": [versioned(f"assets/vendor/preview/{c}.css") for c in PREVIEW_CSS],
        "pageCss": PREVIEW_PAGE_CSS,
        "strings": ui["strings"],
    }
    tool_html = f"""  <div class="tool html-tool" id="html-tool">
    <div class="table-bar">
      <label class="tool-chip viewer-open">{esc(ui["open"])}<input type="file" id="html-file" accept=".md,.markdown,.mdown,.mkd,.txt,text/markdown,text/plain" class="visually-hidden"></label>
      <button type="button" class="tool-chip" id="html-full" aria-pressed="false">{esc(ui["full_page"])}</button>
      <button type="button" class="tool-chip" id="html-view" aria-pressed="false">{esc(ui["show_preview"])}</button>
    </div>
    <div class="tool-grid">
      <div class="tool-editor">
        <label class="visually-hidden" for="html-code">{esc(ui["code"])}</label>
        <textarea id="html-code" class="tool-code viewer-code" data-highlight spellcheck="false" autocapitalize="off" autocomplete="off" autocorrect="off" wrap="soft">{esc(sample)}</textarea>
      </div>
      <div class="html-out-wrap">
        <pre class="html-code-out" id="html-output" tabindex="0" aria-label="{esc(ui["output"])}"></pre>
        <iframe class="html-frame-out" id="html-preview" title="{esc(ui["preview"])}" sandbox="allow-same-origin" hidden></iframe>
      </div>
    </div>
    <div class="tool-foot">
      <p class="tool-status" id="html-status" role="status" aria-live="polite"></p>
    </div>
    <div class="tool-actions">
      <button type="button" class="btn btn-primary" data-action="copy">{esc(ui["copy"])}</button>
      <button type="button" class="btn btn-ghost" data-action="download">{esc(ui["download"])}</button>
    </div>
  </div>"""
    return tool_page(tool, lang, category="DeveloperApplication", tool_html=tool_html,
                     data_id="html-data", data=data, script="assets/tools/markdown-to-html.js",
                     before=("assets/tools/md-highlight.js", "assets/tools/md-editor.js", "assets/tools/md-rules.js"))


APP_TEXT_FONT = "-apple-system, BlinkMacSystemFont, Helvetica Neue, PingFang SC, Hiragino Sans GB, Microsoft YaHei UI, Microsoft YaHei, Arial, sans-serif"
APP_CODE_FONT = 'SFMono-Regular, Menlo, Consolas, "Liberation Mono", "Courier New", monospace'


# The slide faces on offer, after the app's recommended preview faces
# (FontCatalog.recommendedText). The site serves none of them: each is a face
# the reader's own system has, and the page lists only the ones it finds
# installed. Safari hides faces a user installed, so TsangerJinKai shows there
# only if it ever ships with the system.
SLIDE_FONTS = [
    ("system", [], APP_TEXT_FONT),
    ("song", ["Songti SC", "STSong", "SimSun", "Noto Serif CJK SC", "Source Han Serif SC"], "serif"),
    ("kai", ["Kaiti SC", "STKaiti", "KaiTi", "BiauKai"], "serif"),
    ("tsanger", ["TsangerJinKai02"], APP_TEXT_FONT),
    ("georgia", ["Georgia"], '"Songti SC", STSong, SimSun, serif'),
]


def slide_fonts(lang):
    labels = UI[lang]["ppt"]["fonts"]
    return [{"id": key, "label": labels[key], "names": names,
             "stack": ", ".join([f'"{n}"' for n in names] + [rest])} for key, names, rest in SLIDE_FONTS]


DECK = "tools/markdown-slides/deck.html"
REVEAL = "assets/vendor/reveal-4.3.1/"
DECK_CSS = (
    ":root{--r-main-font:" + APP_TEXT_FONT + "}"
    "html,body{margin:0;height:100%}"
    # ppt.html's own slide number.
    ".reveal .slide-number{left:24px;right:auto;bottom:24px;font-size:1.3rem;background:rgba(0,0,0,.08);color:#000;"
    "padding:4px 12px;border-radius:999px;backdrop-filter:blur(12px)}.reveal .slide-number span{font-size:inherit}"
    # common.css keeps media inside the window with vw and vh; the deck is a
    # fixed 1600 by 900 scaled to its frame, so the same margins in its pixels.
    ".reveal img,.reveal video,.reveal iframe{max-width:1520px;max-height:780px}"
    # MiaoYan's reveal.css draws each PDF page as a card (a 20px margin, a
    # border, the system's dark ground), which the app's own export lays out;
    # printed by a browser, the margin pushes every slide past its page. Here a
    # page is the slide edge to edge, on the deck's own theme.
    "html.print-pdf .reveal .slides .pdf-page{margin:0;border:0;border-radius:0;box-shadow:none;"
    "background-color:var(--r-background-color)!important}"
    "html.print-pdf .reveal .slides .pdf-page:last-child{page-break-after:auto;break-after:auto}"
)


def deck_page():
    """The deck the slides page frames: MiaoYan's ppt.html without the app's
    placeholders, the Markdown arriving by postMessage (assets/tools/ppt-deck.js)."""
    white = versioned(REVEAL + "theme/white.css")
    night = versioned(REVEAL + "theme/night.css")
    scripts = [REVEAL + "reveal.js", REVEAL + "plugin/markdown.js", REVEAL + "plugin/highlight.js",
               "assets/vendor/katex-0.16.47.min.js", "assets/vendor/katex/mhchem.min.js",
               "assets/vendor/katex/auto-render.min.js", "assets/tools/ppt-deck.js"]
    return f"""<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>MiaoYan PPT</title>
<link rel="stylesheet" href="{versioned(REVEAL + "reveal.css")}">
<link rel="stylesheet" href="{white}" id="theme" data-white="{white}" data-night="{night}">
<link rel="stylesheet" href="{versioned("assets/vendor/katex/katex.min.css")}">
<style>{DECK_CSS}</style>
</head>
<body>
<div class="reveal"><div class="slides"></div></div>
{"".join(f'<script src="{versioned(src)}"></script>' + chr(10) for src in scripts)}</body>
</html>
"""


def ppt_page(tool, lang):
    """Markdown slides: the text on the left, MiaoYan's PPT deck on the right."""
    ui = UI[lang]["ppt"]
    sample = (SRC / f"markdown-slides-sample.{lang}.md").read_text(encoding="utf-8").rstrip("\n")
    # Versioned by what the build writes, as the deck is written with the pages.
    deck = f"/{DECK}?v={hashlib.sha256(deck_page().encode()).hexdigest()[:12]}"
    fonts = slide_fonts(lang)
    data = {"deck": deck, "fonts": fonts, "strings": ui["strings"]}
    options = "".join(f'<option value="{f["id"]}">{esc(f["label"])}</option>' for f in fonts)
    tool_html = f"""  <div class="tool ppt-tool" id="ppt-tool">
    <div class="table-bar">
      <label class="tool-chip viewer-open">{esc(ui["open"])}<input type="file" id="ppt-file" accept=".md,.markdown,.mdown,.mkd,.txt,text/markdown,text/plain" class="visually-hidden"></label>
      <button type="button" class="tool-chip" id="ppt-dark" aria-pressed="false">{esc(ui["dark"])}</button>
      <label class="visually-hidden" for="ppt-font">{esc(ui["font"])}</label>
      <select class="tool-chip tool-select" id="ppt-font">{options}</select>
    </div>
    <div class="tool-grid">
      <div class="tool-editor">
        <label class="visually-hidden" for="ppt-code">{esc(ui["code"])}</label>
        <textarea id="ppt-code" class="tool-code viewer-code" data-highlight spellcheck="false" autocapitalize="off" autocomplete="off" autocorrect="off" wrap="soft">{esc(sample)}</textarea>
      </div>
      <div class="viewer-frame ppt-frame"><iframe id="ppt-preview" title="{esc(ui["preview"])}" sandbox="allow-scripts allow-modals allow-popups allow-popups-to-escape-sandbox"></iframe></div>
    </div>
    <div class="tool-foot">
      <p class="tool-status" id="ppt-status" role="status" aria-live="polite"></p>
      <p class="tool-count" id="ppt-count"></p>
    </div>
    <div class="tool-actions">
      <button type="button" class="btn btn-primary" data-action="present">{esc(ui["present"])}</button>
      <button type="button" class="btn btn-ghost" data-action="pdf">{esc(ui["pdf"])}</button>
      <button type="button" class="btn btn-ghost" data-action="md">{esc(ui["md"])}</button>
    </div>
  </div>"""
    return tool_page(tool, lang, category="UtilitiesApplication", tool_html=tool_html,
                     data_id="ppt-data", data=data, script="assets/tools/ppt.js",
                     before=("assets/tools/md-highlight.js", "assets/tools/md-editor.js"))


def markmap_page(tool, lang):
    ui = UI[lang]["markmap"]
    sample = (SRC / f"markmap-editor-sample.{lang}.md").read_text(encoding="utf-8").rstrip("\n")
    data = {
        "vendor": [versioned(p) for p in ("assets/vendor/d3-6.7.0.min.js", "assets/vendor/markmap-0.14.min.js", "assets/vendor/miaoyan-theme-config.js")],
        "katex": [versioned("assets/vendor/katex-0.16.47.min.js"), versioned("assets/vendor/katex/mhchem.min.js")],
        "katexCss": versioned("assets/vendor/katex/katex.min.css"),
        # MiaoYan's preview text, code and link colours and font stacks (theme-light.css).
        "font": APP_TEXT_FONT,
        "codeFont": APP_CODE_FONT,
        "ink": "#262626",
        "link": "#1C5D33",
        "strings": ui["strings"],
    }
    zoom = "".join(
        f'<button type="button" class="tool-zoom-btn" data-zoom="{k}" aria-label="{esc(ui[label])}" title="{esc(ui[label])}">{ICON[icon]}</button>'
        for k, label, icon in (("out", "zoom_out", "minus"), ("in", "zoom_in", "plus"), ("fit", "fit", "fit"))
    )
    tool_html = f"""  <div class="tool markmap-tool" id="markmap-tool">
    <div class="tool-grid">
      <div class="tool-editor">
        <label class="visually-hidden" for="markmap-code">{esc(ui["code"])}</label>
        <textarea id="markmap-code" class="tool-code viewer-code" data-highlight spellcheck="false" autocapitalize="off" autocomplete="off" autocorrect="off" wrap="soft">{esc(sample)}</textarea>
      </div>
      <div class="tool-preview markmap-frame" id="markmap-frame">
        <svg id="markmap-svg" class="markmap-svg" role="img" aria-label="{esc(ui["preview"])}"></svg>
        <div class="tool-zoom" role="group" aria-label="{esc(ui["zoom"])}">{zoom}</div>
      </div>
    </div>
    <div class="tool-foot">
      <p class="tool-status" id="markmap-status" role="status" aria-live="polite"></p>
    </div>
    <div class="tool-actions">
      <button type="button" class="btn btn-primary" data-action="png">{esc(ui["png"])}</button>
      <button type="button" class="btn btn-ghost" data-action="image" hidden>{esc(ui["copy_image"])}</button>
      <button type="button" class="btn btn-ghost" data-action="svg">{esc(ui["svg"])}</button>
      <button type="button" class="btn btn-ghost" data-action="markdown">{esc(ui["markdown"])}</button>
    </div>
  </div>"""
    return tool_page(tool, lang, category="DesignApplication", tool_html=tool_html,
                     data_id="markmap-data", data=data, script="assets/tools/markmap-editor.js",
                     before=("assets/tools/md-highlight.js",))


def typography_page(tool, lang):
    ui = UI[lang]["typography"]
    sample = (SRC / f"chinese-typography-cleaner-sample.{lang}.md").read_text(encoding="utf-8").rstrip("\n")
    data = {"strings": ui["strings"]}
    tool_html = f"""  <div class="tool typography-tool" id="typography-tool">
    <div class="table-bar">
      <label class="tool-chip viewer-open">{esc(ui["open"])}<input type="file" id="typography-file" accept=".md,.markdown,.mdown,.mkd,.txt,text/markdown,text/plain" class="visually-hidden"></label>
    </div>
    <div class="tool-grid">
      <div class="tool-editor">
        <label class="visually-hidden" for="typography-code">{esc(ui["code"])}</label>
        <textarea id="typography-code" class="tool-code viewer-code" data-highlight spellcheck="false" autocapitalize="off" autocomplete="off" autocorrect="off" wrap="soft">{esc(sample)}</textarea>
      </div>
      <div class="tool-editor tc-pane">
        <div class="tool-code viewer-code tc-result" id="typography-result" role="region" tabindex="0" aria-label="{esc(ui["result"])}"></div>
      </div>
    </div>
    <div class="tool-foot">
      <p class="tool-status" id="typography-status" role="status" aria-live="polite"></p>
    </div>
    <div class="tool-actions">
      <button type="button" class="btn btn-primary" data-action="copy">{esc(ui["copy"])}</button>
      <button type="button" class="btn btn-ghost" data-action="download">{esc(ui["download"])}</button>
    </div>
  </div>"""
    return tool_page(tool, lang, category="UtilitiesApplication", tool_html=tool_html,
                     data_id="typography-data", data=data, script="assets/tools/chinese-typography-cleaner.js",
                     before=("assets/tools/md-highlight.js", "assets/tools/typography-cleaner.js"))


def notes_clean_page(tool, lang):
    """Roam Research, Notion, Logseq & Obsidian export cleaner: single note or full .zip."""
    ui = UI[lang]["notes_clean"]
    sample = ui["samples"]["roam"]
    options = "".join(f'<option value="{esc(k)}">{esc(v)}</option>' for k, v in ui["presets"].items())
    data = {"samples": ui["samples"], "strings": ui["strings"]}
    tool_html = f"""  <div class="tool notes-tool" id="notes-tool">
    <div class="table-bar">
      <label class="tool-chip viewer-open">{esc(ui["open"])}<input type="file" id="notes-file" accept=".md,.markdown,.mdown,.mkd,.txt,.zip,text/markdown,text/plain,application/zip" class="visually-hidden"></label>
      <select id="notes-preset" class="tool-chip tool-select" aria-label="{esc(ui["preset_label"])}">{options}</select>
      <button type="button" class="tool-chip" id="notes-flatten" aria-pressed="true">{esc(ui["flatten"])}</button>
      <button type="button" class="tool-chip" id="notes-wikilinks" aria-pressed="true">{esc(ui["wikilinks"])}</button>
    </div>
    <div class="tool-grid">
      <div class="tool-editor">
        <label class="visually-hidden" for="notes-code">{esc(ui["code"])}</label>
        <textarea id="notes-code" class="tool-code viewer-code" data-highlight spellcheck="false" autocapitalize="off" autocomplete="off" autocorrect="off" wrap="soft">{esc(sample)}</textarea>
      </div>
      <div class="tool-editor">
        <label class="visually-hidden" for="notes-output">{esc(ui["output"])}</label>
        <textarea id="notes-output" class="tool-code viewer-code" data-highlight readonly spellcheck="false" autocapitalize="off" autocomplete="off" autocorrect="off" wrap="soft"></textarea>
      </div>
    </div>
    <div class="tool-foot">
      <p class="tool-status" id="notes-status" role="status" aria-live="polite"></p>
    </div>
    <div class="tool-actions">
      <button type="button" class="btn btn-primary" data-action="copy">{esc(ui["copy"])}</button>
      <button type="button" class="btn btn-ghost" data-action="download">{esc(ui["download"])}</button>
    </div>
  </div>"""
    return tool_page(tool, lang, category="UtilitiesApplication", tool_html=tool_html,
                     data_id="notes-data", data=data, script="assets/tools/notes-to-markdown.js",
                     before=("assets/tools/md-highlight.js", "assets/tools/notes-to-markdown-core.js"))


def h2m_page(tool, lang):
    """HTML to Markdown: rich text pasted or opened shows on the left as it
    looked, and the right holds the Markdown MiaoYan's paste would write."""
    ui = UI[lang]["h2m"]
    sample = (SRC / f"html-to-markdown-sample.{lang}.html").read_text(encoding="utf-8").strip()
    data = {"strings": ui["strings"], "mammoth": versioned("assets/vendor/mammoth-1.13.0.browser.min.js")}
    tool_html = f"""  <div class="tool h2m-tool" id="h2m-tool">
    <div class="table-bar">
      <label class="tool-chip viewer-open">{esc(ui["open"])}<input type="file" id="h2m-file" accept=".docx,.html,.htm,application/vnd.openxmlformats-officedocument.wordprocessingml.document,text/html" class="visually-hidden"></label>
    </div>
    <div class="tool-grid">
      <div class="tool-editor h2m-pane">
        <div class="h2m-source" id="h2m-source" contenteditable="true" role="textbox" aria-multiline="true" aria-label="{esc(ui["source"])}" data-placeholder="{esc(ui["placeholder"])}" spellcheck="false">
{sample}
        </div>
      </div>
      <div class="tool-editor">
        <label class="visually-hidden" for="h2m-code">{esc(ui["code"])}</label>
        <textarea id="h2m-code" class="tool-code viewer-code" data-highlight spellcheck="false" autocapitalize="off" autocomplete="off" autocorrect="off" wrap="soft"></textarea>
      </div>
    </div>
    <div class="tool-foot">
      <p class="tool-status" id="h2m-status" role="status" aria-live="polite"></p>
    </div>
    <div class="tool-actions">
      <button type="button" class="btn btn-primary" data-action="copy">{esc(ui["copy"])}</button>
      <button type="button" class="btn btn-ghost" data-action="download">{esc(ui["download"])}</button>
    </div>
  </div>"""
    return tool_page(tool, lang, category="UtilitiesApplication", tool_html=tool_html,
                     data_id="h2m-data", data=data, script="assets/tools/html-to-markdown.js",
                     before=("assets/tools/md-highlight.js", "assets/tools/html-to-markdown-core.js"))


NNW_REPO = "https://github.com/tw93/MiaoYan-NetNewsWire-Theme"
NNW_ZIP = NNW_REPO + "/releases/latest/download/MiaoYan.nnwtheme.zip"


def nnw_page(tool, lang):
    """The NetNewsWire theme: a MiaoYan post as NetNewsWire shows it with the
    theme (scripts/render-netnewswire-theme.mjs), light or dark, and the ways
    to install it."""
    ui = UI[lang]["nnw"]
    sizes = json.loads((ROOT / "img" / "tools" / "netnewswire-theme.json").read_text(encoding="utf-8"))
    chips = "".join(
        f'<button type="button" class="tool-chip" data-scheme="{s}" aria-pressed="{"true" if s == "light" else "false"}">{esc(ui[s])}</button>'
        for s in ("light", "dark")
    )
    shots = []
    for s in ("light", "dark"):
        name = f"netnewswire-theme-{lang}-{s}.webp"
        phone = f"netnewswire-theme-{lang}-{s}-phone.webp"
        size, small = sizes[name], sizes[phone]
        lazy = ' fetchpriority="high"' if s == "light" else ' loading="lazy"'
        # The phone shot is the article at a phone's width, not the Mac one shrunk.
        shots.append(
            f'<picture class="nnw-shot" data-scheme="{s}"{"" if s == "light" else " hidden"}>'
            f'<source media="(max-width: 560px)" srcset="{versioned("img/tools/" + phone)}" width="{small["width"] // 2}" height="{small["height"] // 2}">'
            f'<img src="{versioned("img/tools/" + name)}" width="{size["width"] // 2}" height="{size["height"] // 2}"'
            f' alt="{esc(ui["preview"].format(scheme=ui[s]))}" decoding="async"{lazy}></picture>'
        )
    install = "netnewswire://theme/add?url=" + NNW_ZIP
    tool_html = f"""  <div class="tool nnw-tool" id="nnw-tool">
    <div class="tool-templates" role="group" aria-label="{esc(ui["appearance"])}">{chips}</div>
    <div class="nnw-frame is-light" id="nnw-frame">
      {shots[0]}
      {shots[1]}
    </div>
    <div class="tool-foot">
      <p class="tool-status" id="nnw-status" role="status" aria-live="polite"></p>
    </div>
    <div class="tool-actions">
      <a class="btn btn-primary" href="{esc(install)}" data-action="install">{esc(ui["install"])}</a>
      <a class="btn btn-ghost" href="{NNW_ZIP}">{esc(ui["zip"])}</a>
      <a class="btn btn-ghost" href="{NNW_REPO}" target="_blank" rel="noopener">{esc(ui["github"])}</a>
    </div>
  </div>"""
    return tool_page(tool, lang, category="UtilitiesApplication", tool_html=tool_html,
                     data_id="nnw-data", data={"strings": ui["strings"]}, script="assets/tools/netnewswire-theme.js",
                     system="macOS, iOS, iPadOS")


# The tools page groups the tools as the footer does, by the job at hand
# (maintainer 2026-11-25, after YouMind's tools page, which asks which task
# you want to finish before listing tools).
HUB_GROUPS = (
    ("write", ("mermaid-editor", "markdown-table-generator", "markdown-viewer", "markmap-editor", "chinese-typography-cleaner", "markdown-word-counter", "markdown-diff", "latex-equation-editor")),
    ("convert", ("html-to-markdown", "notes-to-markdown", "markdown-to-html", "markdown-to-pdf", "markdown-to-wechat", "markdown-to-word", "markdown-to-image", "markdown-slides", "netnewswire-theme")),
)

RELATED_TOOLS = {
    "mermaid-editor": ("markmap-editor", "latex-equation-editor", "markdown-viewer"),
    "markdown-table-generator": ("markdown-viewer", "html-to-markdown", "markdown-to-word"),
    "markdown-viewer": ("markdown-to-pdf", "markdown-to-wechat", "markdown-to-html"),
    "markmap-editor": ("mermaid-editor", "markdown-slides", "markdown-viewer"),
    "chinese-typography-cleaner": ("markdown-to-wechat", "markdown-word-counter", "markdown-diff"),
    "markdown-word-counter": ("markdown-diff", "chinese-typography-cleaner", "markdown-viewer"),
    "markdown-diff": ("markdown-word-counter", "chinese-typography-cleaner", "markdown-viewer"),
    "latex-equation-editor": ("mermaid-editor", "markdown-viewer", "markdown-to-pdf"),
    "html-to-markdown": ("notes-to-markdown", "markdown-to-html", "markdown-viewer"),
    "notes-to-markdown": ("html-to-markdown", "markdown-viewer", "chinese-typography-cleaner"),
    "markdown-to-html": ("html-to-markdown", "markdown-to-pdf", "markdown-to-wechat"),
    "markdown-to-pdf": ("markdown-to-word", "markdown-to-html", "markdown-slides"),
    "markdown-to-wechat": ("chinese-typography-cleaner", "markdown-to-image", "markdown-word-counter"),
    "markdown-to-word": ("markdown-to-pdf", "markdown-to-html", "html-to-markdown"),
    "markdown-to-image": ("markdown-to-wechat", "markdown-to-pdf", "markdown-slides"),
    "markdown-slides": ("markdown-to-pdf", "mermaid-editor", "latex-equation-editor"),
    "netnewswire-theme": ("html-to-markdown", "markdown-viewer", "chinese-typography-cleaner"),
}


def related_html(slug, lang):
    picks = RELATED_TOOLS.get(slug, ())
    if not picks:
        return ""
    by_slug = {t["slug"]: t for t in load_tools()}
    items = "".join(
        f'<li><a href="{route(lang, s)}">'
        f'<span class="blog-related-name">{esc(by_slug[s][lang]["title"])}</span>'
        f'<span class="blog-related-meta">{esc(by_slug[s][lang]["lede"])}</span></a></li>'
        for s in picks
    )
    return (
        f'  <nav class="blog-related" aria-labelledby="tool-related-title">\n'
        f'    <h2 class="blog-related-title" id="tool-related-title">{esc(UI[lang]["related"])}</h2>\n'
        f'    <ul class="blog-related-list">{items}</ul>\n'
        f"  </nav>\n"
    )


def hub_page(tools, lang):
    """/tools/: every tool with its lede, on the blog index's cards."""
    hub = UI[lang]["hub"]
    canonical = SITE + route(lang)
    graph = [
        {
            "@type": "BreadcrumbList",
            "itemListElement": [
                {"@type": "ListItem", "position": 1, "name": UI[lang]["home_name"], "item": SITE + site.lang_entry(lang)[1]},
                {"@type": "ListItem", "position": 2, "name": hub["title"], "item": canonical},
            ],
        },
        {
            "@type": "CollectionPage",
            "name": hub["title"],
            "description": hub["description"],
            "url": canonical,
            "inLanguage": site.lang_entry(lang)[2],
            "hasPart": [{"@type": "WebApplication", "@id": SITE + route(lang, t["slug"]) + "#app", "name": t[lang]["title"]} for t in tools],
        },
    ]
    out = head(
        lang, title=hub["head_title"], desc=hub["description"], canonical=canonical,
        en_url=SITE + route("en"), zh_url=SITE + route("zh"),
        jsonld={"@context": "https://schema.org", "@graph": graph},
    )
    by_slug = {t["slug"]: t for t in tools}
    if sorted(by_slug) != sorted(s for _, slugs in HUB_GROUPS for s in slugs):
        raise BuildError("every tool belongs to exactly one group on the tools page")
    sections = ""
    for group, slugs in HUB_GROUPS:
        label = (site.WRITE_TITLE if group == "write" else site.CONVERT_TITLE)[lang]
        cards = "".join(
            f'<li class="blog-card"><a href="{route(lang, s)}"><span class="blog-card-body">'
            f'<h3 class="blog-card-title">{esc(by_slug[s][lang]["title"])}</h3>'
            f'<span class="blog-card-desc">{esc(by_slug[s][lang]["lede"])}</span>'
            f"</span></a></li>"
            for s in slugs
        )
        sections += (f'\n  <section id="{group}" class="blog-group" aria-labelledby="{group}-title">'
                     f'\n    <h2 class="blog-group-title" id="{group}-title">{esc(label)}</h2>'
                     f'\n    <ul class="blog-cards">{cards}</ul>\n  </section>')
    ext_url = "https://chromewebstore.google.com/detail/miaoyan-markdown-viewer-r/jfbhohfabjdpiinkigocnlgkhaopnaee"
    edge_url = "https://microsoftedge.microsoft.com/addons/detail/miaoyan-markdown-viewer-/bpglhpjabingekgeidcdngbadjlijnki"
    ext_cards = (
        f'<li class="blog-card"><a href="{ext_url}" target="_blank" rel="noopener"><span class="blog-card-body">'
        f'<h3 class="blog-card-title">{esc(hub["ext_title"])}</h3>'
        f'<span class="blog-card-desc">{esc(hub["ext_lede"])}</span>'
        f"</span></a></li>"
        f'<li class="blog-card"><a href="{edge_url}" target="_blank" rel="noopener"><span class="blog-card-body">'
        f'<h3 class="blog-card-title">{esc(hub["edge_title"])}</h3>'
        f'<span class="blog-card-desc">{esc(hub["edge_lede"])}</span>'
        f"</span></a></li>"
    )
    sections += (f'\n  <section id="extension" class="blog-group" aria-labelledby="extension-title">'
                 f'\n    <h2 class="blog-group-title" id="extension-title">{esc(hub["ext_group"])}</h2>'
                 f'\n    <ul class="blog-cards">{ext_cards}</ul>\n  </section>')
    learn_card = (
        f'<li class="blog-card"><a href="{site.learn_path(lang)}"><span class="blog-card-body">'
        f'<h3 class="blog-card-title">{esc(hub["learn_title"])}</h3>'
        f'<span class="blog-card-desc">{esc(hub["learn_lede"])}</span>'
        f"</span></a></li>"
    )
    sections += (f'\n  <section id="learn" class="blog-group" aria-labelledby="learn-title">'
                 f'\n    <h2 class="blog-group-title" id="learn-title">{esc(hub["learn_group"])}</h2>'
                 f'\n    <ul class="blog-cards">{learn_card}</ul>\n  </section>')
    main = f"""<main class="blog-index">
  <h1 class="section-title">{esc(hub["title"])}</h1>
  <p class="section-lede">{esc(hub["lede"])}</p>{sections}
</main>"""
    return out + shell(lang, None, main, "")


def replace_block(text, inner, name):
    start, end = "<!-- tools:start -->", "<!-- tools:end -->"
    pattern = re.compile(re.escape(start) + ".*?" + re.escape(end), re.S)
    if not pattern.search(text):
        raise BuildError(f"{name} is missing the {start} {end} markers")
    return pattern.sub(lambda _: start + inner + end, text)


def sitemap_block(tools):
    latest = max(t.get("modified") or t["date"] for t in tools)
    rows = [(SITE + route(lang), latest) for lang in LANGS]
    rows += [(SITE + route(lang, t["slug"]), t.get("modified") or t["date"]) for t in tools for lang in LANGS]
    return "".join(f"\n  <url>\n    <loc>{loc}</loc>\n    <lastmod>{mod}</lastmod>\n  </url>" for loc, mod in rows) + "\n  "


def llms_block(tools, compact=True):
    lines = ["## Tools", ""]
    if compact:
        en_hub = UI["en"]["hub"]
        zh_hub = UI["zh"]["hub"]
        lines.append(
            f"All {len(tools)} browser tools are free in English ([{en_hub['title']}]({SITE}{route('en')})) "
            f"and Chinese ([{zh_hub['title']}]({SITE}{route('zh')})). "
            f"See the [full bilingual tool index]({SITE}/llms-full.txt)."
        )
        lines.append("")
        for t in tools:
            lines.append(f"- [{t['en']['title']}]({SITE}{route('en', t['slug'])}): {t['en']['description']}")
        return "\n" + "\n".join(lines) + "\n"
    for lang in LANGS:
        hub = UI[lang]["hub"]
        lines.append(f"- [{hub['title']}]({SITE}{route(lang)}): {hub['description']}")
    for t in tools:
        for lang in LANGS:
            lines.append(f"- [{t[lang]['title']}]({SITE}{route(lang, t['slug'])}): {t[lang]['description']}")
    return "\n" + "\n".join(lines) + "\n"


PAGES = {"mermaid-editor": mermaid_page, "markdown-table-generator": table_page, "markdown-viewer": viewer_page, "markmap-editor": markmap_page, "chinese-typography-cleaner": typography_page, "markdown-word-counter": counter_page, "markdown-diff": diff_page, "latex-equation-editor": latex_page, "html-to-markdown": h2m_page, "notes-to-markdown": notes_clean_page, "markdown-to-html": m2h_page, "markdown-to-pdf": viewer_page, "markdown-to-wechat": viewer_page, "markdown-to-word": viewer_page, "markdown-to-image": viewer_page, "markdown-slides": ppt_page, "netnewswire-theme": nnw_page}
PAGE_KEY = {"mermaid-editor": "mermaid", "markdown-table-generator": "table", "markdown-viewer": "viewer", "markmap-editor": "markmap", "chinese-typography-cleaner": "typography", "markdown-word-counter": "counter", "markdown-diff": "diff", "latex-equation-editor": "latex", "html-to-markdown": "h2m", "notes-to-markdown": "notes_clean", "markdown-to-html": "m2h", "markdown-to-pdf": "pdf", "markdown-to-wechat": "wechat", "markdown-to-word": "word", "markdown-to-image": "image", "markdown-slides": "ppt", "netnewswire-theme": "nnw"}


def outputs(tools):
    files = {}
    for lang in LANGS:
        files[output(lang)] = hub_page(tools, lang)
    for t in tools:
        for lang in LANGS:
            files[output(lang, t["slug"])] = PAGES[t["slug"]](t, lang)
    if any(t["slug"] == "markdown-slides" for t in tools):
        files[ROOT / DECK] = deck_page()
    for name, block in (
        ("sitemap.xml", sitemap_block(tools)),
        ("llms.txt", llms_block(tools, compact=True)),
        ("llms-full.txt", llms_block(tools, compact=False)),
    ):
        files[ROOT / name] = replace_block((ROOT / name).read_text(encoding="utf-8"), block, name)
    return files


def broken_links(files):
    broken = []
    for path, text in files.items():
        if path.suffix != ".html":
            continue
        text = re.sub(r"<code[^>]*>.*?</code>", "", text, flags=re.S)
        # Template syntax links live in the page's JSON, not in an href.
        for ref in re.findall(r'(?:href|src)="(/[^"/][^"]*|/)"', text) + re.findall(r'"syntax":"(/[^"]+)"', text):
            target = ref.split("#")[0].split("?")[0]
            rel = target.strip("/")
            candidates = [ROOT / rel / "index.html"] if target.endswith("/") else [ROOT / rel, ROOT / rel / "index.html"]
            if not any(c in files or c.is_file() for c in candidates):
                broken.append(f"{path.relative_to(ROOT)}: {ref}")
    return sorted(set(broken))


def main():
    check = "--check" in sys.argv
    try:
        tools = load_tools()
        files = outputs(tools)
    except (BuildError, mermaid_assets.AssetError) as error:
        sys.exit(f"tools: {error}")
    broken = broken_links(files)
    for line in broken:
        print(f"broken link: {line}", file=sys.stderr)
    if check:
        changed = [p for p, text in files.items() if not p.exists() or p.read_text(encoding="utf-8") != text]
        for p in changed:
            print(f"stale: {p.relative_to(ROOT)}", file=sys.stderr)
        if changed or broken:
            print("tools are out of date or broken: run python3 scripts/build-tools.py", file=sys.stderr)
            return 1
        print(f"tools-ok ({len(tools)} tools)")
        return 0
    if broken:
        return 1
    for p, text in files.items():
        if not p.exists() or p.read_text(encoding="utf-8") != text:
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(text, encoding="utf-8")
    print(f"tools: {len(tools)} tools, {len(files)} files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
