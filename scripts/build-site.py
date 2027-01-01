#!/usr/bin/env python3
"""Build the MiaoYan home pages, one per language: / (English), /zh/, /tw/,
/ja/, /ko/, /de/, /fr/ and /es/.

One template and one copy table per language, so the pages cannot drift
apart. The languages are the README's seven plus Spanish, which the Mac app
ships. The output is committed; Vercel serves it as static files.

    python3 scripts/build-site.py
    python3 scripts/build-site.py --check
"""

import hashlib
import html
import json
import pathlib
import re
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_STORE = "https://apps.apple.com/app/id6759252269"
# A desktop browser in China loses the app on the region-less link (it lands
# on the /cn storefront home), so the Chinese page defaults to /cn. The script
# at the end swaps in the right link for iOS and the Mac.
APP_STORE_CN = "https://apps.apple.com/cn/app/id6759252269"
MAC_APP_STORE = "macappstore://apps.apple.com/app/id6759252269"
GITHUB = "https://github.com/tw93/MiaoYan"
SHOTS = ["edit", "preview", "split", "dark"]

# key, path, html lang, menu name, short code (narrow nav), screenshot set
LANGS = [
    ("en", "/", "en", "English", "EN", "en"),
    ("zh", "/zh/", "zh-CN", "简体中文", "中", "zh"),
    ("tw", "/tw/", "zh-Hant", "繁體中文", "繁", "zh"),
    ("ja", "/ja/", "ja", "日本語", "日", "en"),
    ("ko", "/ko/", "ko", "한국어", "한", "en"),
    ("de", "/de/", "de", "Deutsch", "DE", "en"),
    ("fr", "/fr/", "fr", "Français", "FR", "en"),
    ("es", "/es/", "es", "Español", "ES", "en"),
]

EN_ALTS = {
    "edit": "MiaoYan editing a Markdown note with folders, a note list and syntax highlighting",
    "preview": "MiaoYan previewing a note with a table and a checklist",
    "split": "MiaoYan in split view with Markdown on the left and a rendered Mermaid diagram on the right",
    "dark": "MiaoYan in dark mode editing Swift code",
}

COPY = {
    "en": {
        "title": "MiaoYan · A light, native Markdown notebook for Mac, iPhone and iPad",
        "description": "MiaoYan is a native Markdown notebook for Mac, iPhone and iPad. Your notes are plain Markdown files in a folder you choose.",
        "nav": ["Features", "iPhone & iPad", "FAQ"],
        "language": "Language",
        "nav_cta": "App Store",
        "h1": "MiaoYan",
        "tagline": "A light Markdown notebook for writing well",
        "trust": ["Mac, iPhone and iPad", "Local Markdown files", "5 notes free, then pay once"],
        "cta": ("View in App Store", "Source code"),
        "gallery_title": "Write, read and present",
        "gallery_lede": "Edit plain Markdown, switch to a typeset preview, work side by side, or turn a note into slides.",
        "tabs": {"edit": "Edit", "preview": "Preview", "split": "Split", "dark": "Dark"},
        "captions": {
            "edit": "Plain Markdown with syntax highlighting",
            "preview": "Images, tables and code rendered the way they will be read",
            "split": "Write on the left, preview on the right, Mermaid included",
            "dark": "Dark mode follows the system",
        },
        "alts": EN_ALTS,
        "devices_title": "On iPhone and iPad",
        "devices_lede": "The same App Store purchase runs on iPhone and iPad, opening the same iCloud Drive folder as your Mac with Handoff and iPad Split View. Share a note as an image or PDF, or start one from a widget or Siri.",
        "devices_cta": "View in App Store",
        "devices_scan": "Scan with iPhone or iPad",
        "device_alts": ("MiaoYan on iPhone reading a note", "MiaoYan on iPad showing a note with a diagram"),
        "features_title": "Why MiaoYan",
        "features": [
            ("Local-first", "Your Markdown files stay in a folder you choose. MiaoYan does not collect note data; iCloud Drive, Nutstore, or another file-sync client can handle cross-device sync."),
            ("Focused", "A clear three-column layout keeps folders, notes, and writing together. Dark mode, distraction-free writing, and keyboard shortcuts are built in without a plugin system to maintain."),
            ("Native", "Built as a native app instead of on Electron. Split mode pairs real-time preview with two-way scroll sync."),
            ("Capable", "Wikilinks with live completion and backlinks, #tag and todo: search, LaTeX and chemistry formulas, Mermaid, Finder Quick Look, Notion/Roam/Logseq import, S3/R2 image upload, version history, a CLI, and Markdown slides cover the work around writing."),
        ],
        "compare_title": "Who MiaoYan is for",
        "compare": [
            ("Compared with Typora", "MiaoYan keeps pure Markdown editing and a separate preview instead of WYSIWYG. It fits people who want direct control of source files with immediate visual feedback."),
            ("Compared with Obsidian", "MiaoYan has no Electron runtime and is not centered on a plugin ecosystem. It fits people who prefer a native, lightweight app with local files and focused built-in features."),
        ],
        "faq_title": "Questions",
        "faq": [
            ("Is it a one-time purchase or a subscription?", "A one-time purchase with lifetime access and no subscription. You can download MiaoYan to read freely and try writing up to 5 notes, then unlock full access across your Mac, iPhone and iPad on the same Apple account with a single purchase."),
            ("What's the difference between the open-source and App Store versions?", "The Mac app is free and open source: install it with `brew install --cask miaoyan` or download it from GitHub Releases. The iPhone and iPad apps aren't open source, so they ship on the App Store together with the Mac app. One purchase covers all three, they open the same iCloud Drive folder, and updates arrive on their own. The writing features are the same in both Mac versions, so if you only write on a Mac, the open-source version is enough; to keep writing on iPhone and iPad, get the App Store version."),
            ("Where are my notes stored?", "In the folder you choose, as plain .md files. MiaoYan does not collect note data, and if you ever switch tools the folder comes with you."),
            ("How do notes sync across Mac, iPhone and iPad?", "Keep the folder in iCloud Drive and the Mac, iPhone and iPad all open the same notes, with Handoff to pick up an open note on another device. On the Mac, Nutstore or another file-sync client works too."),
            ("What Markdown does it support?", "GitHub Flavored Markdown, plus `==highlights==`, inline footnote popovers, `[!NOTE]` alerts, LaTeX and `\\ce` chemistry, Mermaid, PlantUML and Markmap, wikilinks with backlinks, and slides split with `---`."),
            ("What do I need to run it?", "macOS 12 or later on the Mac, and iOS 18 or iPadOS 18 or later on iPhone and iPad."),
        ],
        "about": "A light, native Markdown notebook",
        "foot": (("Product", "Help"), ("FAQ", "Privacy")),
    },
    "zh": {
        "title": "妙言 MiaoYan · Mac、iPhone 和 iPad 上轻灵的原生 Markdown 笔记本",
        "description": "妙言是原生的 Markdown 笔记本，笔记就是你选定文件夹里的 Markdown 文件，Mac、iPhone 和 iPad 都能打开。",
        "nav": ["功能", "多端体验", "常见问题"],
        "language": "语言",
        "nav_cta": "App Store",
        "h1": "MiaoYan",
        "tagline": "轻灵的 Markdown 笔记本伴你写出妙言",
        "trust": ["Mac、iPhone 和 iPad", "本地 Markdown 文件", "先试写 5 篇，一次买断"],
        "cta": ("在 App Store 获取", "查看源码"),
        "gallery_title": "书写、排版与演示",
        "gallery_lede": "纯 Markdown 专注书写，切到预览看排版，分栏一边写一边看，一篇笔记还能直接变成幻灯片",
        "tabs": {"edit": "编辑", "preview": "预览", "split": "分栏", "dark": "深色"},
        "captions": {
            "edit": "纯 Markdown 编辑，标题、链接和代码一眼分得清",
            "preview": "图片、表格和代码按读者看到的样子排好",
            "split": "左边写右边实时预览，Mermaid 流程图也一起画出来",
            "dark": "深色模式跟随系统，底色是偏暖的深灰",
        },
        "alts": {
            "edit": "妙言编辑一篇 Markdown 笔记，左侧是文件夹和笔记列表",
            "preview": "妙言预览一期周刊，带封面图和链接",
            "split": "妙言分栏模式，左边是 Markdown，右边是渲染好的流程图",
            "dark": "妙言深色模式下编辑 Swift 代码",
        },
        "devices_title": "iPhone 和 iPad",
        "devices_lede": "一次 App Store 购买，Mac、iPhone 与 iPad 通用，打开同一个 iCloud 云盘笔记文件夹，支持三端接力与 iPad 分栏预览，还能导出长图或 PDF，用小组件或 Siri 新建笔记",
        "devices_cta": "在 App Store 获取",
        "devices_scan": "用 iPhone 或 iPad 扫码",
        "device_alts": ("妙言在 iPhone 上阅读笔记", "妙言在 iPad 上显示带流程图的笔记"),
        "features_title": "为什么选择妙言",
        "features": [
            ("本地", "Markdown 文件保存在你选择的本地文件夹，不收集笔记数据，跨设备时可交给 iCloud 云盘、坚果云或你熟悉的文件同步工具"),
            ("专注", "三栏布局把文件夹、笔记列表和编辑器放在一起，支持深色模式、无干扰写作和常用快捷键，无需维护复杂插件系统"),
            ("原生", "原生开发，不依赖 Electron，分栏模式实时预览，编辑区和预览双向滚动同步"),
            ("够用", "内置双链实时补全与反向链接、#标签与 todo: 搜索、LaTeX 与化学公式、Mermaid 图表、访达快速预览、Notion / Roam / Logseq 导入、S3 / R2 图床上传、版本历史、自动排版与命令行工具，也能一键开启幻灯片演示"),
        ],
        "compare_title": "妙言适合谁",
        "compare": [
            ("和 Typora 相比", "妙言不做所见即所得编辑，而是保留纯 Markdown 源码编辑与独立预览，更适合习惯直接编辑源文件、又需要即时看到排版效果的人"),
            ("和 Obsidian 相比", "妙言没有 Electron 运行时，也不以插件生态为中心，更适合想要原生、轻量、纯本地文件和开箱即用核心功能的人"),
        ],
        "faq_title": "常见问题",
        "faq": [
            ("是买断制还是订阅制？", "一次性买断，终身使用，没有订阅。可先下载体验阅读并试写 5 篇笔记，一次购买即可在登录同一 Apple 账户的 Mac、iPhone 和 iPad 上永久解锁全部功能。"),
            ("开源版和 App Store 版有什么区别？", "Mac 版免费开源，用 `brew install --cask miaoyan` 安装或从 GitHub Releases 下载就能用。iPhone 和 iPad 版没有开源，所以和 Mac 版一起放在 App Store，一次购买三端通用，打开的是同一个 iCloud 云盘笔记文件夹，也会自动更新。Mac 上两个版本的写作功能相同，只在 Mac 上写的话开源版就够了，想在手机和平板上接着写，就选 App Store 版。"),
            ("笔记存在哪里？", "就在你选定的文件夹里，每篇都是普通的 .md 文件，妙言不收集笔记数据，以后换工具时整个文件夹带走就行。"),
            ("Mac、iPhone 和 iPad 之间怎么同步？", "把笔记文件夹放在 iCloud 云盘里，Mac、iPhone 和 iPad 打开的就是同一份笔记，还能通过系统接力接着读写；Mac 上也可以用坚果云等文件同步工具。"),
            ("支持哪些 Markdown 语法？", "GitHub 风格的 Markdown，加上 `==高亮==`、行内脚注浮层、`[!NOTE]` 提示块、LaTeX 与 `\\ce` 化学公式、Mermaid、PlantUML 和 Markmap 图表、双向链接，以及用 `---` 分页的演示模式。"),
            ("需要什么系统？", "Mac 需要 macOS 12 及以上，iPhone 和 iPad 分别需要 iOS 18 与 iPadOS 18 及以上。"),
        ],
        "about": "轻灵的原生 Markdown 笔记本",
        "foot": (("产品", "帮助"), ("常见问题", "隐私政策")),
    },
    "tw": {
        "title": "妙言 MiaoYan · Mac、iPhone 和 iPad 上輕靈的原生 Markdown 筆記本",
        "description": "妙言是原生的 Markdown 筆記本，筆記就是你選定檔案夾裡的 Markdown 檔案，Mac、iPhone 和 iPad 都能打開。",
        "nav": ["功能", "多端體驗", "常見問題"],
        "language": "語言",
        "nav_cta": "App Store",
        "h1": "MiaoYan",
        "tagline": "輕靈的 Markdown 筆記本伴你寫出妙言",
        "trust": ["Mac、iPhone 和 iPad", "本地 Markdown 檔案", "先試寫 5 篇，一次買斷"],
        "cta": ("在 App Store 取得", "查看原始碼"),
        "gallery_title": "書寫、排版與簡報",
        "gallery_lede": "純 Markdown 專注書寫，切到預覽看排版，分欄一邊寫一邊看，一篇筆記還能直接變成投影片",
        "tabs": {"edit": "編輯", "preview": "預覽", "split": "分欄", "dark": "深色"},
        "captions": {
            "edit": "純 Markdown 編輯，標題、連結和程式碼一眼分得清",
            "preview": "圖片、表格和程式碼按讀者看到的樣子排好",
            "split": "左邊寫右邊即時預覽，Mermaid 流程圖也一起畫出來",
            "dark": "深色模式跟隨系統，底色是偏暖的深灰",
        },
        "alts": {
            "edit": "妙言編輯一篇 Markdown 筆記，左側是檔案夾和筆記清單",
            "preview": "妙言預覽一期週刊，帶封面圖和連結",
            "split": "妙言分欄模式，左邊是 Markdown，右邊是繪製好的流程圖",
            "dark": "妙言深色模式下編輯 Swift 程式碼",
        },
        "devices_title": "iPhone 和 iPad",
        "devices_lede": "一次 App Store 購買，Mac、iPhone 與 iPad 通用，打開同一個 iCloud 雲碟筆記檔案夾，支援三端接力與 iPad 分欄預覽，還能匯出長圖或 PDF，用小工具或 Siri 新增筆記",
        "devices_cta": "在 App Store 取得",
        "devices_scan": "用 iPhone 或 iPad 掃描",
        "device_alts": ("妙言在 iPhone 上閱讀筆記", "妙言在 iPad 上顯示帶流程圖的筆記"),
        "features_title": "為什麼選擇妙言",
        "features": [
            ("本地", "Markdown 檔案保存在你選擇的本機檔案夾，不收集筆記資料，跨裝置時可交給 iCloud 雲碟、堅果雲或你熟悉的檔案同步工具"),
            ("專注", "三欄佈局把檔案夾、筆記清單和編輯器放在一起，支援深色模式、無干擾寫作和常用鍵盤快速鍵，無需維護複雜外掛系統"),
            ("原生", "原生開發，不依賴 Electron，分欄模式即時預覽，編輯區和預覽雙向捲動同步"),
            ("夠用", "內建雙鏈即時補全與反向連結、#標籤與 todo: 搜尋、LaTeX 與化學公式、Mermaid 圖表、Finder 快速預覽、Notion / Roam / Logseq 匯入、S3 / R2 圖床上傳、版本歷史、自動排版與命令列工具，也能一鍵開啟投影片簡報"),
        ],
        "compare_title": "妙言適合誰",
        "compare": [
            ("和 Typora 相比", "妙言不做所見即所得編輯，而是保留純 Markdown 原始檔編輯與獨立預覽，更適合習慣直接編輯原始檔、又需要即時看到排版效果的人"),
            ("和 Obsidian 相比", "妙言沒有 Electron 執行環境，也不以外掛生態為中心，更適合想要原生、輕量、純本地檔案和開箱即用核心功能的人"),
        ],
        "faq_title": "常見問題",
        "faq": [
            ("是買斷制還是訂閱制？", "一次性買斷，終身使用，沒有訂閱。可先下載體驗閱讀並試寫 5 篇筆記，一次購買即可在登入同一 Apple 帳號的 Mac、iPhone 和 iPad 上永久解鎖全部功能。"),
            ("開源版和 App Store 版有什麼區別？", "Mac 版免費開源，用 `brew install --cask miaoyan` 安裝或從 GitHub Releases 下載就能用。iPhone 和 iPad 版沒有開源，所以和 Mac 版一起放在 App Store，一次購買三端通用，打開的是同一個 iCloud 雲碟筆記檔案夾，也會自動更新。Mac 上兩個版本的寫作功能相同，只在 Mac 上寫的話開源版就夠了，想在手機和平板上接著寫，就選 App Store 版。"),
            ("筆記存在哪裡？", "就在你選定的檔案夾裡，每篇都是普通的 .md 檔案，妙言不收集筆記資料，以後換工具時整個檔案夾帶走就行。"),
            ("Mac、iPhone 和 iPad 之間怎麼同步？", "把筆記檔案夾放在 iCloud 雲碟裡，Mac、iPhone 和 iPad 打開的就是同一份筆記，並支援系統接力接著讀寫；Mac 上也可以用堅果雲等檔案同步工具。"),
            ("支援哪些 Markdown 語法？", "GitHub 風格的 Markdown，加上 `==螢光標記==`、行內註腳浮層、`[!NOTE]` 提示框、LaTeX 與 `\\ce` 化學公式、Mermaid、PlantUML 和 Markmap 圖表、雙向連結，以及用 `---` 分頁的簡報模式。"),
            ("需要什麼系統？", "Mac 需要 macOS 12 以上，iPhone 和 iPad 分別需要 iOS 18 與 iPadOS 18 以上。"),
        ],
        "about": "輕靈的原生 Markdown 筆記本",
        "foot": (("產品", "說明"), ("常見問題", "隱私權政策")),
    },
    "ja": {
        "title": "MiaoYan · Mac、iPhone、iPad 向けの軽やかなネイティブ Markdown ノート",
        "description": "MiaoYanはネイティブのMarkdownノートです。ノートは自分で選んだフォルダにあるMarkdownファイルで、Mac、iPhone、iPadのどれからでも開けます。",
        "nav": ["機能", "iPhoneとiPad", "よくある質問"],
        "language": "言語",
        "nav_cta": "App Store",
        "h1": "MiaoYan",
        "tagline": "いい文章を書くための軽やかなMarkdownノート",
        "trust": ["Mac、iPhone、iPad対応", "ローカルのMarkdownファイル", "5件まで試せる買い切り"],
        "cta": ("App Storeで入手", "ソースコード"),
        "gallery_title": "書く、読む、プレゼンする",
        "gallery_lede": "素のMarkdownで書き、プレビューで組版を確かめ、分割表示で並べて作業し、ノートをそのままスライドにできます。",
        "tabs": {"edit": "編集", "preview": "プレビュー", "split": "分割", "dark": "ダーク"},
        "captions": {
            "edit": "素のMarkdownをシンタックスハイライトで見やすく",
            "preview": "画像、表、コードを読まれるときと同じ姿で表示します",
            "split": "左で書いて右で確認、Mermaidの図も描画します",
            "dark": "ダークモードはシステムに合わせて切り替わります",
        },
        "alts": {
            "edit": "フォルダ、ノート一覧、シンタックスハイライトとともにMarkdownノートを編集するMiaoYan",
            "preview": "表とチェックリストのあるノートをプレビューするMiaoYan",
            "split": "左にMarkdown、右に描画されたMermaid図を並べたMiaoYanの分割表示",
            "dark": "ダークモードでSwiftのコードを編集するMiaoYan",
        },
        "devices_title": "iPhoneとiPad",
        "devices_lede": "同じApp Storeの購入でiPhoneとiPadでも使え、HandoffやiPadの分割プレビューとともにMacと同じiCloud Driveフォルダを開きます。ノートを画像やPDFで共有したり、ウィジェットやSiriから新規作成したりもできます。",
        "devices_cta": "App Storeで入手",
        "devices_scan": "iPhoneやiPadでスキャン",
        "device_alts": ("iPhoneでノートを読むMiaoYan", "iPadで図入りのノートを表示するMiaoYan"),
        "features_title": "MiaoYanを選ぶ理由",
        "features": [
            ("ローカルファースト", "Markdownファイルは自分で選んだフォルダに保存され、MiaoYanはノートのデータを集めません。デバイス間の同期はiCloud DriveやNutstoreなどのファイル同期ツールに任せられます。"),
            ("集中", "フォルダ、ノート一覧、エディタの3ペイン構成で、書くのに必要なものがひとつの画面に揃います。ダークモード、集中して書ける画面、キーボードショートカットを内蔵し、管理するプラグインはありません。"),
            ("ネイティブ", "Electronを使わずネイティブで開発しています。分割モードはリアルタイムプレビューと双方向スクロール同期で、Markdownの編集に集中できます。"),
            ("必要十分", "補完付きの双方向リンクとバックリンク、#タグやtodo:検索、LaTeXと化学式、Mermaid、Finderクイックルック、Notion・Roam・Logseqの読み込み、S3 / R2画像アップロード、バージョン履歴、自動整形、CLI、スライド表示を内蔵しています。"),
        ],
        "compare_title": "MiaoYanが向いている人",
        "compare": [
            ("Typoraと比べると", "MiaoYanはWYSIWYGではなく、素のMarkdown編集と独立したプレビューを保っています。ソースファイルを直接扱いながら、すぐに見た目も確かめたい人に向いています。"),
            ("Obsidianと比べると", "MiaoYanはElectronを使わず、プラグインのエコシステムを中心にもしていません。ローカルファイルと絞り込んだ内蔵機能で、ネイティブで軽いアプリを求める人に向いています。"),
        ],
        "faq_title": "よくある質問",
        "faq": [
            ("買い切りですか、サブスクリプションですか？", "サブスクリプションのない一度の買い切りです。ダウンロードして閲覧や5件までの執筆を試したあと、1回の購入で同じAppleアカウントのMac、iPhone、iPadすべてでフル機能を利用できます。"),
            ("オープンソース版とApp Store版の違いは？", "Mac版は無料のオープンソースで、`brew install --cask miaoyan` でインストールするか、GitHub Releasesから入手できます。iPhone版とiPad版はオープンソースではないため、Mac版と一緒にApp Storeで提供しています。一度の購入で3つすべてで使え、同じiCloud Driveフォルダを開き、アップデートも自動です。Mac版の執筆機能はどちらも同じなので、Macだけで書くならオープンソース版で十分、iPhoneやiPadでも続きを書きたいならApp Store版を選んでください。"),
            ("ノートはどこに保存されますか？", "自分で選んだフォルダに、普通の.mdファイルとして保存されます。MiaoYanはノートのデータを集めず、ほかのツールに移るときもフォルダごと持っていけます。"),
            ("Mac、iPhone、iPadの間でどう同期しますか？", "フォルダをiCloud Driveに置けば、Mac、iPhone、iPadが同じノートを開き、Handoffでそのまま書き継げます。MacではNutstoreなどのファイル同期ツールも使えます。"),
            ("どんなMarkdownに対応していますか？", "GitHub Flavored Markdownに加えて、`==ハイライト==`、ポップオーバー脚注、`[!NOTE]`コールアウト、LaTeXと`\\ce`化学式、Mermaid、PlantUML、Markmap、双方向リンクとバックリンク、`---`で区切るスライドに対応しています。"),
            ("動作環境は？", "MacはmacOS 12以降、iPhoneとiPadはiOS 18またはiPadOS 18以降が必要です。"),
        ],
        "about": "軽やかなネイティブ Markdown ノート",
        "foot": (("製品", "ヘルプ"), ("よくある質問", "プライバシー")),
    },
    "ko": {
        "title": "MiaoYan · Mac, iPhone, iPad용 가벼운 네이티브 마크다운 노트",
        "description": "MiaoYan은 네이티브 마크다운 노트입니다. 노트는 직접 고른 폴더 안의 마크다운 파일이며, Mac, iPhone, iPad 어디서든 열 수 있습니다.",
        "nav": ["기능", "iPhone과 iPad", "자주 묻는 질문"],
        "language": "언어",
        "nav_cta": "App Store",
        "h1": "MiaoYan",
        "tagline": "좋은 글을 쓰기 위한 가벼운 마크다운 노트",
        "trust": ["Mac, iPhone, iPad 지원", "로컬 마크다운 파일", "5개까지 무료, 한 번만 구매"],
        "cta": ("App Store에서 받기", "소스 코드"),
        "gallery_title": "쓰고, 읽고, 발표하기",
        "gallery_lede": "순수 마크다운으로 쓰고, 미리보기로 조판을 확인하고, 분할 화면에서 나란히 작업하거나, 노트를 그대로 슬라이드로 바꿀 수 있습니다.",
        "tabs": {"edit": "편집", "preview": "미리보기", "split": "분할", "dark": "다크"},
        "captions": {
            "edit": "구문 강조로 제목, 링크, 코드가 한눈에 구분됩니다",
            "preview": "이미지, 표, 코드를 실제 읽는 모습 그대로 보여 줍니다",
            "split": "왼쪽에서 쓰고 오른쪽에서 확인, Mermaid 다이어그램까지",
            "dark": "다크 모드는 시스템 설정을 따릅니다",
        },
        "alts": {
            "edit": "폴더, 노트 목록, 구문 강조와 함께 마크다운 노트를 편집하는 MiaoYan",
            "preview": "표와 체크리스트가 있는 노트를 미리 보는 MiaoYan",
            "split": "왼쪽에 마크다운, 오른쪽에 렌더링된 Mermaid 다이어그램이 있는 MiaoYan 분할 화면",
            "dark": "다크 모드에서 Swift 코드를 편집하는 MiaoYan",
        },
        "devices_title": "iPhone과 iPad",
        "devices_lede": "같은 App Store 구매로 iPhone과 iPad에서도 쓸 수 있고, Handoff와 iPad 분할 미리보기로 Mac과 같은 iCloud Drive 폴더를 이어서 엽니다. 노트를 이미지나 PDF로 공유하고 위젯과 Siri로 새 노트를 만들 수도 있습니다.",
        "devices_cta": "App Store에서 받기",
        "devices_scan": "iPhone이나 iPad로 스캔",
        "device_alts": ("iPhone에서 노트를 읽는 MiaoYan", "iPad에서 다이어그램이 있는 노트를 보여 주는 MiaoYan"),
        "features_title": "MiaoYan을 쓰는 이유",
        "features": [
            ("로컬 우선", "마크다운 파일은 직접 고른 폴더에 저장되고, MiaoYan은 노트 데이터를 수집하지 않습니다. 기기 간 동기화는 iCloud Drive나 Nutstore 같은 파일 동기화 도구에 맡기면 됩니다."),
            ("집중", "폴더, 노트 목록, 편집기로 이루어진 3단 구성으로 쓰는 데 필요한 것이 한 화면에 모입니다. 다크 모드, 방해 없는 글쓰기, 키보드 단축키가 들어 있고 관리할 플러그인은 없습니다."),
            ("네이티브", "Electron이 아닌 네이티브 앱입니다. 분할 모드는 실시간 미리보기와 양방향 스크롤 동기화로 마크다운 편집에 집중하게 해 줍니다."),
            ("충분한 기능", "자동 완성을 지원하는 양방향 링크와 백링크, #태그 및 todo: 검색, LaTeX와 화학식, Mermaid, Finder 훑어보기, Notion·Roam·Logseq 가져오기, S3 / R2 이미지 업로드, 버전 기록, 자동 서식, CLI, 슬라이드 발표까지 갖췄습니다."),
        ],
        "compare_title": "MiaoYan이 맞는 사람",
        "compare": [
            ("Typora와 비교하면", "MiaoYan은 WYSIWYG 대신 순수 마크다운 편집과 별도의 미리보기를 유지합니다. 원본 파일을 직접 다루면서 결과도 바로 보고 싶은 사람에게 맞습니다."),
            ("Obsidian과 비교하면", "MiaoYan은 Electron을 쓰지 않고, 플러그인 생태계를 중심에 두지도 않습니다. 로컬 파일과 꼭 필요한 내장 기능을 갖춘 가벼운 네이티브 앱을 원하는 사람에게 맞습니다."),
        ],
        "faq_title": "자주 묻는 질문",
        "faq": [
            ("일회성 구매인가요, 구독제인가요?", "구독이 없는 일회성 구매입니다. 다운로드해 자유롭게 읽고 최대 5개의 노트를 작성해 본 뒤, 한 번의 구매로 같은 Apple 계정의 Mac, iPhone, iPad 전체에서 평생 사용할 수 있습니다."),
            ("오픈 소스 버전과 App Store 버전은 무엇이 다른가요?", "Mac 버전은 무료 오픈 소스로, `brew install --cask miaoyan`으로 설치하거나 GitHub Releases에서 받을 수 있습니다. iPhone과 iPad 버전은 오픈 소스가 아니어서 Mac 버전과 함께 App Store에서 제공합니다. 한 번 구매로 세 기기 모두에서 쓸 수 있고, 같은 iCloud Drive 폴더를 열며 업데이트도 자동입니다. 두 Mac 버전의 글쓰기 기능은 같으므로, Mac에서만 쓴다면 오픈 소스 버전으로 충분하고, iPhone과 iPad에서도 이어 쓰려면 App Store 버전을 고르세요."),
            ("노트는 어디에 저장되나요?", "직접 고른 폴더에 일반 .md 파일로 저장됩니다. MiaoYan은 노트 데이터를 수집하지 않으며, 다른 도구로 옮길 때도 폴더째 가져가면 됩니다."),
            ("Mac, iPhone, iPad 사이에서 어떻게 동기화하나요?", "폴더를 iCloud Drive에 두면 Mac, iPhone, iPad가 같은 노트를 열고 Handoff로 바로 이어 쓸 수 있습니다. Mac에서는 Nutstore 같은 파일 동기화 도구도 쓸 수 있습니다."),
            ("어떤 마크다운을 지원하나요?", "GitHub Flavored Markdown과 함께 `==형광펜 강조==`, 인라인 각주 팝오버, `[!NOTE]` 콜아웃, LaTeX와 `\\ce` 화학식, Mermaid, PlantUML, Markmap, 양방향 링크와 백링크, `---`로 나누는 슬라이드를 지원합니다."),
            ("실행 환경은 어떻게 되나요?", "Mac은 macOS 12 이상, iPhone과 iPad는 iOS 18 또는 iPadOS 18 이상이 필요합니다."),
        ],
        "about": "가벼운 네이티브 마크다운 노트",
        "foot": (("제품", "도움말"), ("자주 묻는 질문", "개인정보 처리방침")),
    },
    "de": {
        "title": "MiaoYan · Leichtes natives Markdown-Notizbuch für Mac, iPhone und iPad",
        "description": "MiaoYan ist ein natives Markdown-Notizbuch für Mac, iPhone und iPad. Deine Notizen sind einfache Markdown-Dateien in einem Ordner deiner Wahl.",
        "nav": ["Funktionen", "iPhone & iPad", "FAQ"],
        "language": "Sprache",
        "nav_cta": "App Store",
        "h1": "MiaoYan",
        "tagline": "Ein leichtes Markdown-Notizbuch für gute Texte",
        "trust": ["Mac, iPhone und iPad", "Lokale Markdown-Dateien", "5 Notizen gratis, dann Einmalkauf"],
        "cta": ("Im App Store laden", "Quellcode"),
        "gallery_title": "Schreiben, lesen, präsentieren",
        "gallery_lede": "Schreib reines Markdown, wechsle zur gesetzten Vorschau, arbeite Seite an Seite oder mach aus einer Notiz eine Präsentation.",
        "tabs": {"edit": "Bearbeiten", "preview": "Vorschau", "split": "Geteilt", "dark": "Dunkel"},
        "captions": {
            "edit": "Reines Markdown mit Syntaxhervorhebung",
            "preview": "Bilder, Tabellen und Code fertig gesetzt",
            "split": "Links schreiben, rechts sehen, mit Mermaid",
            "dark": "Der Dark Mode folgt dem System",
        },
        "alts": {
            "edit": "MiaoYan beim Bearbeiten einer Markdown-Notiz mit Ordnern, Notizliste und Syntaxhervorhebung",
            "preview": "MiaoYan zeigt die Vorschau einer Notiz mit Tabelle und Checkliste",
            "split": "MiaoYan in der geteilten Ansicht mit Markdown links und gerendertem Mermaid-Diagramm rechts",
            "dark": "MiaoYan im Dark Mode beim Bearbeiten von Swift-Code",
        },
        "devices_title": "Auf iPhone und iPad",
        "devices_lede": "Derselbe App-Store-Kauf läuft auf iPhone und iPad und öffnet mit Handoff sowie geteilter Ansicht auf dem iPad denselben iCloud-Drive-Ordner wie dein Mac. Notizen lassen sich als Bild oder PDF teilen und per Widget oder Siri neu anlegen.",
        "devices_cta": "Im App Store laden",
        "devices_scan": "Mit iPhone oder iPad scannen",
        "device_alts": ("MiaoYan auf dem iPhone beim Lesen einer Notiz", "MiaoYan auf dem iPad mit einer Notiz samt Diagramm"),
        "features_title": "Warum MiaoYan",
        "features": [
            ("Lokal zuerst", "Deine Markdown-Dateien bleiben in einem Ordner deiner Wahl. MiaoYan erfasst keine Notizdaten; iCloud Drive, Nutstore oder ein anderer Sync-Client gleicht sie zwischen Geräten ab."),
            ("Fokussiert", "Ordner, Notizen und Editor in drei klaren Spalten. Dark Mode, ablenkungsfreies Schreiben und Tastaturkürzel sind eingebaut, ohne Plugin-System, das gepflegt werden muss."),
            ("Nativ", "Nativ gebaut statt mit Electron. Der geteilte Modus verbindet Echtzeitvorschau mit synchronem Scrollen in beide Richtungen."),
            ("Gut ausgestattet", "Wikilinks mit Live-Vervollständigung und Backlinks, #Tag- und todo:-Suche, LaTeX und Chemieformeln, Mermaid, Finder-Übersicht, Notion-/Roam-/Logseq-Import, S3-/R2-Bildupload, Versionsverlauf, CLI und Markdown-Präsentationen decken die Arbeit rund ums Schreiben ab."),
        ],
        "compare_title": "Für wen MiaoYan gedacht ist",
        "compare": [
            ("Im Vergleich zu Typora", "MiaoYan setzt auf reines Markdown mit separater Vorschau statt WYSIWYG. Das passt zu allen, die ihre Quelldateien direkt in der Hand behalten und das Ergebnis trotzdem sofort sehen wollen."),
            ("Im Vergleich zu Obsidian", "MiaoYan läuft ohne Electron und dreht sich nicht um ein Plugin-Ökosystem. Das passt zu allen, die eine native, leichte App mit lokalen Dateien und gezielten integrierten Funktionen bevorzugen."),
        ],
        "faq_title": "Fragen",
        "faq": [
            ("Ist es ein Einmalkauf oder ein Abo?", "Ein einmaliger Kauf mit lebenslangem Zugriff und ohne Abo. Du kannst MiaoYan herunterladen, frei lesen und bis zu 5 Notizen schreiben, und anschließend mit einem Kauf alle Funktionen auf Mac, iPhone und iPad mit demselben Apple-Account freischalten."),
            ("Was unterscheidet die Open-Source- von der App-Store-Version?", "Die Mac-App ist kostenlos und Open Source, per `brew install --cask miaoyan` oder als Download von GitHub Releases. Die Apps für iPhone und iPad sind nicht Open Source und erscheinen deshalb zusammen mit der Mac-App im App Store. Ein Kauf gilt für alle drei, alle öffnen denselben iCloud-Drive-Ordner, und Updates kommen automatisch. Beim Schreiben können beide Mac-Versionen dasselbe. Wer nur auf dem Mac schreibt, kommt mit der Open-Source-Version aus, wer auf iPhone und iPad weiterschreiben will, nimmt die App-Store-Version."),
            ("Wo werden meine Notizen gespeichert?", "In dem Ordner, den du wählst, als einfache .md-Dateien. MiaoYan erfasst keine Notizdaten, und wenn du das Werkzeug wechselst, nimmst du den Ordner einfach mit."),
            ("Wie werden Notizen zwischen Mac, iPhone und iPad abgeglichen?", "Leg den Ordner in iCloud Drive, dann öffnen Mac, iPhone und iPad dieselben Notizen und übergeben sie per Handoff. Auf dem Mac funktioniert auch Nutstore oder ein anderer Sync-Client."),
            ("Welches Markdown wird unterstützt?", "GitHub Flavored Markdown, dazu `==Hervorhebungen==`, Fußnoten-Popovers, `[!NOTE]`-Hinweise, LaTeX und `\\ce`-Chemieformeln, Mermaid, PlantUML und Markmap, Wikilinks mit Backlinks sowie Folien, die mit `---` getrennt werden."),
            ("Was brauche ich dafür?", "macOS 12 oder neuer auf dem Mac sowie iOS 18 bzw. iPadOS 18 oder neuer auf iPhone und iPad."),
        ],
        "about": "Leichtes natives Markdown-Notizbuch",
        "foot": (("Produkt", "Hilfe"), ("FAQ", "Datenschutz")),
    },
    "fr": {
        "title": "MiaoYan · Carnet Markdown natif et léger pour Mac, iPhone et iPad",
        "description": "MiaoYan est un carnet Markdown natif pour Mac, iPhone et iPad. Vos notes sont de simples fichiers Markdown dans le dossier de votre choix.",
        "nav": ["Fonctionnalités", "iPhone et iPad", "FAQ"],
        "language": "Langue",
        "nav_cta": "App Store",
        "h1": "MiaoYan",
        "tagline": "Un carnet Markdown léger pour bien écrire",
        "trust": ["Mac, iPhone et iPad", "Fichiers Markdown locaux", "5 notes gratuites, achat unique"],
        "cta": ("Voir dans l'App Store", "Code source"),
        "gallery_title": "Écrire, lire, présenter",
        "gallery_lede": "Écrivez en Markdown pur, passez à un aperçu mis en page, travaillez côte à côte ou transformez une note en diaporama.",
        "tabs": {"edit": "Édition", "preview": "Aperçu", "split": "Côte à côte", "dark": "Sombre"},
        "captions": {
            "edit": "Markdown pur avec coloration syntaxique",
            "preview": "Images, tableaux et code rendus tels qu'ils seront lus",
            "split": "Écrivez à gauche, voyez à droite, Mermaid compris",
            "dark": "Le mode sombre suit le système",
        },
        "alts": {
            "edit": "MiaoYan éditant une note Markdown avec dossiers, liste de notes et coloration syntaxique",
            "preview": "MiaoYan affichant l'aperçu d'une note avec un tableau et une liste de tâches",
            "split": "MiaoYan en vue partagée, le Markdown à gauche et un diagramme Mermaid rendu à droite",
            "dark": "MiaoYan en mode sombre éditant du code Swift",
        },
        "devices_title": "Sur iPhone et iPad",
        "devices_lede": "Le même achat App Store fonctionne sur iPhone et iPad et ouvre le même dossier iCloud Drive que votre Mac, avec Handoff et l'aperçu côte à côte sur iPad. Partagez une note en image ou en PDF, ou créez-en une depuis un widget ou Siri.",
        "devices_cta": "Voir dans l'App Store",
        "devices_scan": "Scanner avec un iPhone ou un iPad",
        "device_alts": ("MiaoYan sur iPhone affichant une note", "MiaoYan sur iPad affichant une note avec un diagramme"),
        "features_title": "Pourquoi MiaoYan",
        "features": [
            ("Local d'abord", "Vos fichiers Markdown restent dans le dossier de votre choix. MiaoYan ne collecte aucune donnée de vos notes ; iCloud Drive, Nutstore ou un autre client de synchronisation s'occupe des autres appareils."),
            ("Épuré", "Dossiers, notes et éditeur sur trois colonnes claires. Mode sombre, écriture sans distraction et raccourcis clavier sont intégrés, sans système d'extensions à entretenir."),
            ("Natif", "Développé nativement plutôt qu'avec Electron. Le mode partagé associe aperçu en temps réel et défilement synchronisé dans les deux sens."),
            ("Bien équipé", "Wikilinks avec saisie semi-automatique et rétroliens, recherche #tag et todo:, LaTeX et formules chimiques, Mermaid, Aperçu rapide dans le Finder, import Notion/Roam/Logseq, envoi d'images S3/R2, historique des versions, CLI et diaporamas Markdown couvrent tout ce qui entoure l'écriture."),
        ],
        "compare_title": "À qui s'adresse MiaoYan",
        "compare": [
            ("Par rapport à Typora", "MiaoYan garde l'édition en Markdown pur et un aperçu séparé plutôt que le WYSIWYG. Il convient à ceux qui veulent garder la main sur leurs fichiers source tout en voyant tout de suite le résultat."),
            ("Par rapport à Obsidian", "MiaoYan n'utilise pas Electron et ne tourne pas autour d'un écosystème d'extensions. Il convient à ceux qui préfèrent une app native et légère, avec des fichiers locaux et des fonctions intégrées bien choisies."),
        ],
        "faq_title": "Questions",
        "faq": [
            ("S'agit-il d'un achat unique ou d'un abonnement ?", "Un achat unique à vie, sans abonnement. Vous pouvez télécharger MiaoYan pour lire librement et rédiger jusqu'à 5 notes, puis débloquer l'accès complet sur Mac, iPhone et iPad avec le même compte Apple en un seul achat."),
            ("Quelle différence entre la version open source et la version App Store ?", "L'app Mac est gratuite et open source, à installer avec `brew install --cask miaoyan` ou à télécharger sur GitHub Releases. Les apps iPhone et iPad ne sont pas open source, elles sont donc proposées sur l'App Store avec l'app Mac. Un seul achat couvre les trois, qui ouvrent le même dossier iCloud Drive, avec des mises à jour automatiques. Pour écrire, les deux versions Mac offrent les mêmes fonctions. Si vous n'écrivez que sur Mac, la version open source suffit, et pour continuer sur iPhone et iPad, prenez la version App Store."),
            ("Où sont stockées mes notes ?", "Dans le dossier que vous choisissez, sous forme de simples fichiers .md. MiaoYan ne collecte aucune donnée de vos notes, et si vous changez d'outil, le dossier part avec vous."),
            ("Comment les notes se synchronisent-elles entre le Mac, l'iPhone et l'iPad ?", "Placez le dossier dans iCloud Drive et le Mac, l'iPhone et l'iPad ouvrent les mêmes notes, avec Handoff pour reprendre une note en cours. Sur le Mac, Nutstore ou un autre client de synchronisation fonctionne aussi."),
            ("Quel Markdown est pris en charge ?", "Le GitHub Flavored Markdown, plus le `==surlignage==`, les notes de bas de page en infobulle, les encadrés `[!NOTE]`, LaTeX et la chimie `\\ce`, Mermaid, PlantUML et Markmap, les wikilinks avec rétroliens, et des diapositives séparées par `---`."),
            ("De quoi ai-je besoin ?", "macOS 12 ou version ultérieure sur le Mac, et iOS 18 et iPadOS 18 ou version ultérieure sur iPhone et iPad."),
        ],
        "about": "Carnet Markdown natif et léger",
        "foot": (("Produit", "Aide"), ("FAQ", "Confidentialité")),
    },
    "es": {
        "title": "MiaoYan · Cuaderno Markdown nativo y ligero para Mac, iPhone y iPad",
        "description": "MiaoYan es un cuaderno Markdown nativo para Mac, iPhone y iPad. Tus notas son archivos Markdown normales en la carpeta que elijas.",
        "nav": ["Funciones", "iPhone y iPad", "Preguntas"],
        "language": "Idioma",
        "nav_cta": "App Store",
        "h1": "MiaoYan",
        "tagline": "Un cuaderno Markdown ligero para escribir bien",
        "trust": ["Mac, iPhone y iPad", "Archivos Markdown locales", "5 notas gratis, pago único"],
        "cta": ("Ver en App Store", "Código fuente"),
        "gallery_title": "Escribe, lee y presenta",
        "gallery_lede": "Escribe Markdown puro, cambia a una vista previa maquetada, trabaja en paralelo o convierte una nota en diapositivas.",
        "tabs": {"edit": "Editar", "preview": "Vista previa", "split": "Dividido", "dark": "Oscuro"},
        "captions": {
            "edit": "Markdown puro con resaltado de sintaxis",
            "preview": "Imágenes, tablas y código tal como se van a leer",
            "split": "Escribe a un lado y míralo al otro, con Mermaid",
            "dark": "El modo oscuro sigue al sistema",
        },
        "alts": {
            "edit": "MiaoYan editando una nota Markdown con carpetas, lista de notas y resaltado de sintaxis",
            "preview": "MiaoYan mostrando la vista previa de una nota con una tabla y una lista de tareas",
            "split": "MiaoYan en vista dividida con Markdown a la izquierda y un diagrama Mermaid renderizado a la derecha",
            "dark": "MiaoYan en modo oscuro editando código Swift",
        },
        "devices_title": "En iPhone y iPad",
        "devices_lede": "La misma compra en el App Store funciona en iPhone y iPad y abre la misma carpeta de iCloud Drive que tu Mac, con Handoff y vista dividida en el iPad. Comparte una nota como imagen o PDF, o empieza una desde un widget o Siri.",
        "devices_cta": "Ver en App Store",
        "devices_scan": "Escanea con tu iPhone o iPad",
        "device_alts": ("MiaoYan en iPhone leyendo una nota", "MiaoYan en iPad mostrando una nota con un diagrama"),
        "features_title": "Por qué MiaoYan",
        "features": [
            ("Local primero", "Tus archivos Markdown se quedan en la carpeta que elijas. MiaoYan no recopila datos de tus notas; iCloud Drive, Nutstore u otro cliente de sincronización se encarga del resto de dispositivos."),
            ("Enfocado", "Carpetas, notas y editor en tres columnas claras. Modo oscuro, escritura sin distracciones y atajos de teclado integrados, sin un sistema de plugins que mantener."),
            ("Nativo", "Hecho de forma nativa en lugar de con Electron. El modo dividido combina vista previa en tiempo real con desplazamiento sincronizado en ambos sentidos."),
            ("Completo", "Wikilinks con autocompletado y backlinks, búsqueda por #etiquetas y todo:, LaTeX y fórmulas químicas, Mermaid, Vista rápida en el Finder, importación de Notion/Roam/Logseq, subida de imágenes a S3/R2, historial de versiones, una CLI y presentaciones en Markdown cubren el trabajo alrededor de la escritura."),
        ],
        "compare_title": "Para quién es MiaoYan",
        "compare": [
            ("Frente a Typora", "MiaoYan mantiene la edición en Markdown puro y una vista previa aparte en lugar de WYSIWYG. Encaja con quien quiere controlar directamente sus archivos fuente y ver el resultado al momento."),
            ("Frente a Obsidian", "MiaoYan no usa Electron ni gira en torno a un ecosistema de plugins. Encaja con quien prefiere una app nativa y ligera, con archivos locales y funciones integradas bien elegidas."),
        ],
        "faq_title": "Preguntas",
        "faq": [
            ("¿Es compra única o suscripción?", "Una compra única para siempre, sin suscripciones. Puedes descargar MiaoYan para leer sin límites y escribir hasta 5 notas de prueba, y luego desbloquear el acceso completo en Mac, iPhone y iPad con la misma cuenta de Apple en una sola compra."),
            ("¿Qué diferencia hay entre la versión de código abierto y la del App Store?", "La app de Mac es gratis y de código abierto, se instala con `brew install --cask miaoyan` o se descarga desde GitHub Releases. Las apps de iPhone y iPad no son de código abierto, así que se publican en el App Store junto con la de Mac. Una sola compra sirve para las tres, todas abren la misma carpeta de iCloud Drive y las actualizaciones llegan solas. Para escribir, las dos versiones de Mac tienen las mismas funciones. Si solo escribes en el Mac, basta con la versión de código abierto, y para seguir en iPhone y iPad, elige la del App Store."),
            ("¿Dónde se guardan mis notas?", "En la carpeta que elijas, como archivos .md normales. MiaoYan no recopila datos de tus notas y, si algún día cambias de herramienta, la carpeta se va contigo."),
            ("¿Cómo se sincronizan las notas entre el Mac, el iPhone y el iPad?", "Guarda la carpeta en iCloud Drive y el Mac, el iPhone y el iPad abrirán las mismas notas, con Handoff para continuar de un dispositivo a otro. En el Mac también sirven Nutstore u otro cliente de sincronización."),
            ("¿Qué Markdown admite?", "GitHub Flavored Markdown, además de `==resaltado==`, notas al pie emergentes, avisos `[!NOTE]`, LaTeX y química `\\ce`, Mermaid, PlantUML y Markmap, wikilinks con backlinks y diapositivas separadas con `---`."),
            ("¿Qué necesito para usarlo?", "macOS 12 o posterior en el Mac, e iOS 18 o iPadOS 18 o posterior en iPhone y iPad."),
        ],
        "about": "Cuaderno Markdown nativo y ligero",
        "foot": (("Producto", "Ayuda"), ("Preguntas", "Privacidad")),
    },
}

APPLE = '<svg viewBox="0 0 16 16" aria-hidden="true" fill="currentColor"><path d="M11.18 8.5c-.02-1.6 1.31-2.37 1.37-2.41-.75-1.09-1.91-1.24-2.32-1.26-.99-.1-1.93.58-2.43.58-.5 0-1.27-.57-2.09-.55-1.08.02-2.07.62-2.62 1.58-1.12 1.94-.29 4.81.8 6.38.53.77 1.17 1.63 2 1.6.8-.03 1.11-.52 2.08-.52.97 0 1.25.52 2.1.5.87-.01 1.42-.78 1.95-1.55.61-.89.86-1.75.88-1.8-.02-.01-1.69-.65-1.72-2.55zM9.6 3.81c.44-.54.74-1.29.66-2.03-.64.03-1.41.43-1.87.96-.41.47-.77 1.23-.67 1.96.71.05 1.44-.36 1.88-.89z"/></svg>'

GITHUB_MARK = '<svg viewBox="0 0 16 16" aria-hidden="true" fill="currentColor"><path d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.013 8.013 0 0016 8c0-4.42-3.58-8-8-8z"/></svg>'

GLOBE = '<svg class="lang-globe" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c2.5 2.6 3.8 5.6 3.8 9s-1.3 6.4-3.8 9c-2.5-2.6-3.8-5.6-3.8-9S9.5 5.6 12 3z"/></svg>'


def esc(s):
    return html.escape(s, quote=True)


def code_spans(s):
    """`command` in escaped copy becomes inline code (the FAQ's Homebrew line)."""
    return re.sub(r"`([^`]+)`", r"<code>\1</code>", s)


def french_spacing(s):
    # French sets a no-break space before ? ! : ; so the mark never starts a line.
    for mark in "?!:;":
        s = s.replace(" " + mark, " " + mark)
    return s


SITE = "https://miaoyan.app"


# Author contact under the FAQ, the same block as mole.fit's (2026-10-20). The
# counts are static: update them together with mole.fit's site/i18n copy.
CONTACT = {
    "en": {
        "title": 'Get in touch',
        "sub": 'Questions and suggestions are welcome in <a href="https://github.com/tw93/MiaoYan/issues">GitHub Issues</a>.',
        "x_stat": '163K followers',
        "x_desc": 'Author of the open-source projects Mole, Pake, Kami, MiaoYan, Waza and Kaku. Messages are welcome.',
        "gh_stat": '182.6K stars',
        "gh_desc": 'My open-source projects, with 19.4K forks and 13.5K followers. Questions and contributions are welcome.',
        "a11y_x": 'Contact Tw93 on X',
        "a11y_gh": 'View Tw93’s GitHub profile',
    },
    "zh": {
        "title": '欢迎联系与交流',
        "sub": '使用问题和建议，可以在 <a href="https://github.com/tw93/MiaoYan/issues">GitHub Issues</a> 里反馈',
        "x_stat": '163K 粉丝',
        "x_desc": '开源项目 Mole、Pake、Kami、MiaoYan、Waza 和 Kaku 的作者，欢迎私信',
        "gh_stat": '182.6K Star',
        "gh_desc": '我的开源项目都在这里，累计 19.4K 次 Fork、13.5K 位关注者，欢迎交流和贡献',
        "a11y_x": '在 X 上联系 Tw93',
        "a11y_gh": '在 GitHub 查看 Tw93 的主页',
    },
    "tw": {
        "title": '歡迎聯絡與交流',
        "sub": '使用問題和建議，可以在 <a href="https://github.com/tw93/MiaoYan/issues">GitHub Issues</a> 回報',
        "x_stat": '163K 粉絲',
        "x_desc": '開源專案 Mole、Pake、Kami、MiaoYan、Waza 和 Kaku 的作者，歡迎私訊',
        "gh_stat": '182.6K Star',
        "gh_desc": '我的開源專案都在這裡，累計 19.4K 次 Fork、13.5K 位追蹤者，歡迎交流與貢獻',
        "a11y_x": '在 X 上聯絡 Tw93',
        "a11y_gh": '在 GitHub 查看 Tw93 的個人頁面',
    },
    "ja": {
        "title": 'お問い合わせ・交流',
        "sub": '使い方の質問や提案は <a href="https://github.com/tw93/MiaoYan/issues">GitHub Issues</a> へどうぞ。',
        "x_stat": 'フォロワー163K',
        "x_desc": 'オープンソースプロジェクト Mole、Pake、Kami、MiaoYan、Waza、Kaku の作者です。DMもお気軽にどうぞ。',
        "gh_stat": 'スター 182.6K',
        "gh_desc": 'オープンソースのプロジェクトを公開しています。19.4Kフォーク、13.5Kフォロワー。質問や開発への参加も歓迎です。',
        "a11y_x": 'XでTw93に連絡する',
        "a11y_gh": 'Tw93のGitHubプロフィールを見る',
    },
    "ko": {
        "title": '편하게 연락해 주세요',
        "sub": '사용 중 궁금한 점이나 제안은 <a href="https://github.com/tw93/MiaoYan/issues">GitHub Issues</a>에 남겨 주세요.',
        "x_stat": '팔로워 163K',
        "x_desc": '오픈 소스 프로젝트 Mole, Pake, Kami, MiaoYan, Waza, Kaku를 만들었습니다. DM으로 편하게 이야기해 주세요.',
        "gh_stat": '스타 182.6K',
        "gh_desc": '제 오픈 소스 프로젝트를 모아 둔 곳으로, 포크 19.4K개와 팔로워 13.5K명이 있습니다. 질문과 기여 모두 환영합니다.',
        "a11y_x": 'X에서 Tw93에게 연락하기',
        "a11y_gh": 'Tw93의 GitHub 프로필 보기',
    },
    "de": {
        "title": 'Kontakt und Austausch',
        "sub": 'Fragen und Vorschläge sind in den <a href="https://github.com/tw93/MiaoYan/issues">GitHub Issues</a> willkommen.',
        "x_stat": '163K Follower',
        "x_desc": 'Autor der Open-Source-Projekte Mole, Pake, Kami, MiaoYan, Waza und Kaku. Schreiben Sie mir gern.',
        "gh_stat": '182,6K Sterne',
        "gh_desc": 'Hier findest du meine Open-Source-Projekte: 19,4K Forks und 13,5K Follower. Fragen und Beiträge sind willkommen.',
        "a11y_x": 'Tw93 auf X kontaktieren',
        "a11y_gh": 'Das GitHub-Profil von Tw93 ansehen',
    },
    "fr": {
        "title": 'Restons en contact',
        "sub": 'Questions et suggestions sont les bienvenues dans les <a href="https://github.com/tw93/MiaoYan/issues">GitHub Issues</a>.',
        "x_stat": '163K abonnés',
        "x_desc": 'Auteur des projets open source Mole, Pake, Kami, MiaoYan, Waza et Kaku. Vous pouvez m’écrire en privé.',
        "gh_stat": '182,6K étoiles',
        "gh_desc": 'Mes projets open source, avec 19,4K forks et 13,5K abonnés. Vos questions et contributions sont les bienvenues.',
        "a11y_x": 'Contacter Tw93 sur X',
        "a11y_gh": 'Voir le profil GitHub de Tw93',
    },
    "es": {
        "title": 'Hablemos',
        "sub": 'Puedes dejar preguntas y sugerencias en <a href="https://github.com/tw93/MiaoYan/issues">GitHub Issues</a>.',
        "x_stat": '163K seguidores',
        "x_desc": 'Autor de los proyectos de código abierto Mole, Pake, Kami, MiaoYan, Waza y Kaku. Escríbeme cuando quieras.',
        "gh_stat": '182,6K estrellas',
        "gh_desc": 'Aquí están mis proyectos de código abierto, con 19,4K forks y 13,5K seguidores. Puedes preguntar o contribuir.',
        "a11y_x": 'Contactar con Tw93 en X',
        "a11y_gh": 'Ver el perfil de Tw93 en GitHub',
    },
}

CONTACT_JS = r'''(function () {
  // The contact counts are written in at build time and refreshed from
  // mole.fit's cached endpoint once the cards near the viewport; when it
  // is unreachable the written numbers stay.
  var stats = document.querySelectorAll('[data-community-stat]');
  if (!stats.length || typeof fetch !== 'function') return;

  function compact(value, sample) {
    var n = Number(value);
    if (value === null || value === undefined || value === '' || !Number.isSafeInteger(n) || n < 0) return null;
    if (n < 1000) return String(n);
    var s = (n / 1000).toFixed(1).replace(/\.0$/, '');
    if (/^(de|es|fr)(-|$)/i.test(document.documentElement.lang || '')) s = s.replace('.', ',');
    return s + (/k/.test(sample) ? 'k' : 'K');
  }

  function update(kind, value) {
    Array.prototype.forEach.call(document.querySelectorAll('[data-community-stat="' + kind + '"]'), function (el) {
      var match = (el.textContent || '').match(/\d+(?:[.,]\d+)?\s*[kK]?/);
      var next = match && compact(value, match[0]);
      if (next) el.textContent = el.textContent.replace(match[0], next);
    });
  }

  function refresh() {
    fetch('https://mole.fit/api/community-stats', {
      credentials: 'omit',
      headers: { Accept: 'application/json' }
    }).then(function (response) {
      if (!response.ok) throw new Error('community stats unavailable');
      return response.json();
    }).then(function (data) {
      update('x-followers', data.xFollowers);
      update('github-profile-stars', data.githubProfileStars);
      update('github-profile-forks', data.githubProfileForks);
      update('github-profile-followers', data.githubProfileFollowers);
    }).catch(function () {});
  }

  if (typeof IntersectionObserver !== 'function') return refresh();
  var observer = new IntersectionObserver(function (entries) {
    if (!entries.some(function (entry) { return entry.isIntersecting; })) return;
    observer.disconnect();
    refresh();
  }, { rootMargin: '700px 0px' });
  observer.observe(stats[0]);
})();'''


def contact_html(key):
    c = CONTACT[key]
    keys = iter(["github-profile-forks", "github-profile-followers"])
    t = french_spacing if key == "fr" else (lambda s: s)
    avatar = '<img class="contact-avatar" src="/assets/tw93.png" width="44" height="44" alt="" loading="lazy" decoding="async">'
    x_glyph = '<svg class="contact-glyph" width="22" height="22" viewBox="0 0 24 24" fill="currentColor"><path d="M18.244 2.25h3.308l-7.227 8.26 8.502 11.24H16.17l-5.214-6.817L4.99 21.75H1.68l7.73-8.835L1.254 2.25H8.08l4.713 6.231zm-1.161 17.52h1.833L7.084 4.126H5.117z"/></svg>'
    gh_desc = re.sub(r"\d+(?:[.,]\d+)?K", lambda m: f'<span data-community-stat="{next(keys)}">{m.group(0)}</span>', esc(t(c["gh_desc"])), count=2)
    gh_glyph = GITHUB_MARK.replace('<svg ', '<svg class="contact-glyph" width="22" height="22" ', 1).replace(' aria-hidden="true"', "")

    def card(href, label, glyph, name, handle, key, stat, desc):
        return (f'<a class="contact-card" href="{href}" target="_blank" rel="noopener" aria-label="{esc(label)}">'
                f'<span class="contact-head"><span class="contact-channel" aria-hidden="true">{glyph}{avatar}</span>'
                f'<span class="contact-meta"><b>{name}</b><span class="contact-handle">{handle}</span></span>'
                f'<span class="contact-stat" data-community-stat="{key}">{esc(stat)}</span></span><p class="contact-desc">{desc}</p></a>')

    return ('<div class="contact"><div class="contact-heading">'
            '<img class="contact-author" src="/assets/tw93.png" width="36" height="36" alt="Tw93" loading="lazy" decoding="async">'
            f'<h2 class="section-title contact-title">{esc(c["title"])}</h2></div><div class="contact-cards">'
            + card("https://x.com/HiTw93", c["a11y_x"], x_glyph, "X", "@HiTw93", "x-followers", c["x_stat"], esc(t(c["x_desc"])))
            + card("https://github.com/tw93", c["a11y_gh"], gh_glyph, "GitHub", "@tw93", "github-profile-stars", c["gh_stat"], gh_desc)
            + "</div></div>")

# The blog is written in English and Simplified Chinese. Every footer links to
# it, Traditional Chinese to the Simplified one; only the two home pages whose
# language the blog is written in put it in the top nav. scripts/build-blog.py
# builds the blog pages from the helpers below, so the chrome stays one copy.
BLOG_LABEL = {"en": "Blog", "zh": "博客", "tw": "部落格", "ja": "ブログ", "ko": "블로그", "de": "Blog", "fr": "Blog", "es": "Blog"}
BLOG_NAV_LANGS = ("en", "zh")
UPDATES_LABEL = {"en": "Free updates", "zh": "持续更新", "tw": "持續更新", "ja": "無料アップデート", "ko": "무료 업데이트", "de": "Kostenlose Updates", "fr": "Mises à jour gratuites", "es": "Actualizaciones gratuitas"}
# The Mermaid editor (scripts/build-tools.py) is written in English and Chinese;
# the other languages link the English page.
TOOL_LABEL = {"en": "Mermaid Editor", "zh": "Mermaid 编辑器", "tw": "Mermaid 編輯器", "ja": "Mermaid エディタ", "ko": "Mermaid 편집기", "de": "Mermaid-Editor", "fr": "Éditeur Mermaid", "es": "Editor de Mermaid"}
TABLE_LABEL = {"en": "Table Generator", "zh": "表格生成器", "tw": "表格產生器", "ja": "表ジェネレーター", "ko": "표 생성기", "de": "Tabellengenerator", "fr": "Générateur de tableaux", "es": "Generador de tablas"}
VIEWER_LABEL = {"en": "Markdown Viewer", "zh": "Markdown 预览", "tw": "Markdown 預覽", "ja": "Markdown ビューア", "ko": "Markdown 뷰어", "de": "Markdown-Viewer", "fr": "Visionneuse Markdown", "es": "Visor de Markdown"}
MARKMAP_LABEL = {"en": "Markmap Editor", "zh": "Markmap 思维导图", "tw": "Markmap 心智圖", "ja": "Markmap エディタ", "ko": "Markmap 마인드맵", "de": "Markmap-Editor", "fr": "Éditeur Markmap", "es": "Editor de Markmap"}
TYPOGRAPHY_LABEL = {"en": "Chinese Typography", "zh": "中英文排版整理", "tw": "中英文排版整理", "ja": "中国語の組版整理", "ko": "중국어 조판 정리", "de": "Chinesische Typografie", "fr": "Typographie chinoise", "es": "Tipografía china"}
H2M_LABEL = {"en": "HTML to Markdown", "zh": "网页转 Markdown", "tw": "網頁轉 Markdown", "ja": "HTML を Markdown に変換", "ko": "HTML을 Markdown으로", "de": "HTML zu Markdown", "fr": "HTML vers Markdown", "es": "HTML a Markdown"}
WORD_LABEL = {"en": "Markdown to Word", "zh": "Markdown 转 Word", "tw": "Markdown 轉 Word", "ja": "Markdown を Word に変換", "ko": "Markdown을 Word로", "de": "Markdown zu Word", "fr": "Markdown vers Word", "es": "Markdown a Word"}
LEARN_LABEL = {"en": "Learn Markdown", "zh": "Markdown 闯关", "tw": "Markdown 闖關", "ja": "Markdown を学ぶ", "ko": "Markdown 배우기", "de": "Markdown lernen", "fr": "Apprendre Markdown", "es": "Aprender Markdown"}
IMAGE_LABEL = {"en": "Markdown to Image", "zh": "Markdown 转长图", "tw": "Markdown 轉長圖", "ja": "Markdown を画像に変換", "ko": "Markdown을 이미지로", "de": "Markdown zu Bild", "fr": "Markdown vers image", "es": "Markdown a imagen"}
SLIDES_LABEL = {"en": "Markdown Slides", "zh": "妙言 PPT", "tw": "妙言 PPT", "ja": "Markdown スライド", "ko": "Markdown 슬라이드", "de": "Markdown-Folien", "fr": "Diapositives Markdown", "es": "Diapositivas Markdown"}
NNW_LABEL = {"en": "NetNewsWire Theme", "zh": "NetNewsWire 主题", "tw": "NetNewsWire 主題", "ja": "NetNewsWire テーマ", "ko": "NetNewsWire 테마", "de": "NetNewsWire-Theme", "fr": "Thème NetNewsWire", "es": "Tema de NetNewsWire"}
PDF_LABEL = {"en": "Markdown to PDF", "zh": "Markdown 转 PDF", "tw": "Markdown 轉 PDF", "ja": "Markdown を PDF に変換", "ko": "Markdown을 PDF로", "de": "Markdown zu PDF", "fr": "Markdown vers PDF", "es": "Markdown a PDF"}
WECHAT_LABEL = {"en": "Markdown to WeChat", "zh": "公众号排版", "tw": "公眾號排版", "ja": "WeChat 書式変換", "ko": "WeChat 서식 변환", "de": "Markdown zu WeChat", "fr": "Markdown vers WeChat", "es": "Markdown a WeChat"}
COUNTER_LABEL = {"en": "Word Counter", "zh": "Markdown 字数统计", "tw": "Markdown 字數統計", "ja": "文字数カウント", "ko": "글자 수 세기", "de": "Wortzähler", "fr": "Compteur de mots", "es": "Contador de palabras"}
DIFF_LABEL = {"en": "Markdown Diff", "zh": "文本对比", "tw": "文字比對", "ja": "テキスト比較", "ko": "텍스트 비교", "de": "Markdown-Vergleich", "fr": "Comparateur Markdown", "es": "Comparar Markdown"}
LATEX_LABEL = {"en": "LaTeX Equations", "zh": "LaTeX 公式编辑", "tw": "LaTeX 公式編輯", "ja": "LaTeX 数式エディタ", "ko": "LaTeX 수식 편집기", "de": "LaTeX-Formeln", "fr": "Équations LaTeX", "es": "Ecuaciones LaTeX"}
M2H_LABEL = {"en": "Markdown to HTML", "zh": "Markdown 转 HTML", "tw": "Markdown 轉 HTML", "ja": "Markdown を HTML に変換", "ko": "Markdown을 HTML로", "de": "Markdown zu HTML", "fr": "Markdown vers HTML", "es": "Markdown a HTML"}
NOTES_CLEAN_LABEL = {"en": "Roam & Notion to MD", "zh": "Roam / Notion 迁移", "tw": "Roam / Notion 遷移", "ja": "Roam・Notion 変換", "ko": "Roam·Notion 변환", "de": "Roam & Notion zu MD", "fr": "Roam & Notion en MD", "es": "Roam y Notion a MD"}
TOOLS_HUB_LABEL = {"en": "Tools", "zh": "在线工具", "tw": "線上工具", "ja": "オンラインツール", "ko": "온라인 도구", "de": "Online-Tools", "fr": "Outils en ligne", "es": "Herramientas"}
RELEASES_LABEL = {"en": "Release Notes", "zh": "更新日志", "tw": "更新日誌", "ja": "リリースノート", "ko": "릴리스 노트", "de": "Versionshinweise", "fr": "Notes de version", "es": "Notas de versión"}

ICONS = (
    '<link rel="icon" href="/favicon.ico" sizes="32x32">\n'
    '<link rel="icon" href="/assets/icon-64.png" type="image/png" sizes="64x64">\n'
    '<link rel="apple-touch-icon" href="/assets/icon-180.png">'
)

# gtag.js is 168KB, so it loads once the page is idle after load instead of
# competing with the hero shot. It runs with GA's normal storage, as mole.fit
# does, because consent denied stopped visits reaching the reports. A
# page prerendered on hover waits until it is shown, so it never counts a visit
# the reader did not make. Two screen sizes that send zero-second, zero-engagement
# visits and no real device reports are left out, as on mole.fit. store_click is
# sent here because the Mac link is macappstore://, which GA's outbound click
# measurement does not see. page_location leaves out the fragment: the Mermaid
# editor's #m= carries a whole diagram, which stays in the reader's browser.
ANALYTICS = (
    "<script>window.dataLayer=window.dataLayer||[];function gtag(){dataLayer.push(arguments)}"
    "(function(){if(/^(127\\.0\\.0\\.1|localhost)$/.test(location.hostname)||/^(1366x1366|1280x1200)$/.test(screen.width+'x'+screen.height))return;"
    "document.addEventListener('click',function(e){if(e.target.closest&&e.target.closest('[data-store]'))gtag('event','store_click')});"
    "function load(){gtag('js',new Date());gtag('config','G-5M47BM3L9Y',{anonymize_ip:true,page_location:location.href.split('#')[0]});"
    "var s=document.createElement('script');s.async=true;s.src='https://www.googletagmanager.com/gtag/js?id=G-5M47BM3L9Y';document.head.appendChild(s)}"
    "function idle(){window.requestIdleCallback?requestIdleCallback(load,{timeout:3000}):setTimeout(load,1)}"
    "function arm(){document.readyState==='complete'?idle():addEventListener('load',idle,{once:true})}"
    "document.prerendering?document.addEventListener('prerenderingchange',arm,{once:true}):arm()})()</script>"
)

SPECULATION_RULES = json.dumps(
    {
        "prerender": [
            {
                "where": {
                    "and": [
                        {"or": [{"href_matches": "/*/"}, {"href_matches": "/*.html"}]},
                        {"not": {"selector_matches": "[target=_blank], [download], [data-lang]"}},
                    ]
                },
                "eagerness": "moderate",
            }
        ]
    },
    separators=(",", ":"),
)
# Hovering an internal page link prerenders it, so the click swaps it in at once.
# The language menu is left out: the English home redirects by the remembered
# language, and a prerender would run that before the click stores the new one.
# Browsers without speculation rules prefetch the hovered page after 100ms.
# The stylesheet is inlined so first paint needs only the HTML; site.css stays
# the one source and every page reads it at build time.
HEAD_ASSETS = (
    '<style id="site-css">\n' + (ROOT / "site.css").read_text().strip() + "\n</style>\n"
    f'<script type="speculationrules">{SPECULATION_RULES}</script>\n'
    '<script id="prefetch-fallback">if(!(HTMLScriptElement.supports&&HTMLScriptElement.supports(\'speculationrules\'))){var done={},timer;'
    "document.addEventListener('pointerover',function(e){var a=e.target.closest&&e.target.closest('a[href]');"
    "if(!a||a.origin!==location.origin||a.target||a.hasAttribute('download')||a.hasAttribute('data-lang')||a.pathname===location.pathname||done[a.pathname]||!/\\/$|\\.html$/.test(a.pathname))return;"
    "clearTimeout(timer);timer=setTimeout(function(){done[a.pathname]=1;var l=document.createElement('link');l.rel='prefetch';l.href=a.pathname;document.head.appendChild(l)},100)});"
    "document.addEventListener('pointerout',function(){clearTimeout(timer)})}</script>"
)

STORE_JS = """  // iPhone and iPad open the App Store app from the region-less link, and the
  // Mac opens the Mac App Store directly; iPadOS reports itself as a Mac.
  var ua = navigator.userAgent;
  var ios = /iPhone|iPad|iPod/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1);
  var storeLink = ios ? '%s' : /Macintosh/.test(ua) ? '%s' : '';
  if (storeLink) document.querySelectorAll('[data-store]').forEach(function (a) {
    a.href = storeLink;
    a.removeAttribute('target');
  });
""" % (APP_STORE, MAC_APP_STORE)

HIDE_CTA_JS = """  // The nav's App Store button stays hidden while the hero's own is on screen.
  var bar = document.querySelector('.nav-bar');
  var heroCta = document.querySelector('.hero-cta');
  if ('IntersectionObserver' in window) {
    new IntersectionObserver(function (entries) {
      bar.classList.toggle('hide-cta', entries[0].isIntersecting);
    }, { rootMargin: '-72px 0px 0px 0px' }).observe(heroCta);
  } else {
    bar.classList.remove('hide-cta');
  }
"""

LANG_JS = """  var sw = document.querySelector('.lang-switch');
  var trigger = sw.querySelector('.lang-trigger');
  function setOpen(open) {
    sw.classList.toggle('is-open', open);
    trigger.setAttribute('aria-expanded', open ? 'true' : 'false');
  }
  trigger.addEventListener('click', function (e) { e.stopPropagation(); setOpen(!sw.classList.contains('is-open')); });
  document.addEventListener('click', function (e) { if (!sw.contains(e.target)) setOpen(false); });
  document.addEventListener('keydown', function (e) { if (e.key === 'Escape') setOpen(false); });
  sw.querySelectorAll('[data-lang]').forEach(function (a) {
    a.addEventListener('click', function () { try { localStorage.setItem('miaoyanLang', a.dataset.lang); } catch (e) {} });
  });
"""


def lang_entry(key):
    return next(l for l in LANGS if l[0] == key)


def store_url(key):
    return APP_STORE_CN if key == "zh" else APP_STORE


def blog_path(key):
    return "/zh/blog/" if key in ("zh", "tw") else "/blog/"


def learn_path(key):
    """Learn Markdown has English and Simplified Chinese; the other languages
    link the English page."""
    return "/zh/learn/" if key == "zh" else "/learn/"


def tool_path(key, slug="mermaid-editor"):
    return f"/zh/tools/{slug}/" if key in ("zh", "tw") else f"/tools/{slug}/"


def tools_hub_path(key):
    return "/zh/tools/" if key in ("zh", "tw") else "/tools/"


def releases_path(key):
    return "/zh/releases/" if key in ("zh", "tw") else "/releases/"


def font_preload(key):
    script = {"zh": "sc", "tw": "tc"}.get(key)
    if not script:
        return ""
    return "".join(
        f'<link rel="preload" as="font" type="font/woff2" href="/fonts/{name}?v={hashlib.sha256((ROOT / "fonts" / name).read_bytes()).hexdigest()[:12]}" crossorigin fetchpriority="high">\n'
        for name in (f"miaoyan-serif-{script}-{w}.woff2" for w in ("regular", "semibold"))
    )


# Landmark names for screen readers, in the page's own language.
NAV_ARIA = {
    "en": ("Main", "Footer"),
    "zh": ("主导航", "页脚"),
    "tw": ("主導覽", "頁尾"),
    "ja": ("メインナビゲーション", "フッター"),
    "ko": ("주 메뉴", "바닥글"),
    "de": ("Hauptnavigation", "Fußzeile"),
    "fr": ("Navigation principale", "Pied de page"),
    "es": ("Navegación principal", "Pie de página"),
}


def header_html(key, *, home="", menu=None, hide_cta=False, blog_current=False):
    """The sticky nav pill. `home` prefixes the section anchors: empty on the
    home page itself, the home path elsewhere. `menu` is the language menu as
    (language key, href) pairs and defaults to every home page."""
    c = COPY[key]
    current = lang_entry(key)
    store = store_url(key)
    hrefs = [(f"{home}#features", c["nav"][0]), (f"{home}#devices", c["nav"][1]), (f"{home}#faq", c["nav"][2])]
    if key in BLOG_NAV_LANGS:
        hrefs.append((blog_path(key), BLOG_LABEL[key]))
    hrefs.append((GITHUB, "GitHub"))
    nav = "".join(
        f'<a href="{esc(h)}"{" target=\"_blank\" rel=\"noopener\"" if h.startswith("http") else ""}'
        f'{" aria-current=\"page\"" if blog_current and h == blog_path(key) else ""}>{esc(label)}</a>'
        for h, label in hrefs
    )
    if menu is None:
        menu = [(l[0], l[1]) for l in LANGS]
    menu_html = "".join(
        f'<a href="{href}" hreflang="{lang_entry(k)[2]}" lang="{lang_entry(k)[2]}" data-lang="{k}"'
        f'{" class=\"active\" aria-current=\"page\"" if k == key else ""}>{esc(lang_entry(k)[3])}</a>'
        for k, href in menu
    )
    return f"""<header class="nav">
  <nav class="nav-bar{" hide-cta" if hide_cta else ""}" aria-label="{NAV_ARIA[key][0]}">
    <a class="brand" href="{current[1]}"><img src="/assets/bird.svg" alt="" width="24" height="24"><b>MiaoYan</b></a>
    <div class="nav-links">{nav}</div>
    <div class="nav-end">
      <div class="lang-switch">
        <button class="lang-trigger" type="button" aria-expanded="false" aria-haspopup="true" aria-controls="language-menu" aria-label="{esc(c['language'])}">{GLOBE}<span class="lang-name">{esc(current[3])}</span><span class="lang-code">{esc(current[4])}</span></button>
        <div class="lang-menu" id="language-menu">{menu_html}</div>
      </div>
      <a class="nav-cta" href="{store}" target="_blank" rel="noopener" data-store>{APPLE}{esc(c['nav_cta'])}</a>
    </div>
  </nav>
</header>"""


# The footer's last group links the maintainer's sibling apps: English names and
# one Han character each, the same in every language (only the title is copy).
# The ten tools in two groups of five, each with its own head, verbs like
# Get and Connect beside them (maintainer 2026-11-25: one Tools head over
# two columns left the second looking headless).
WRITE_TITLE = {
    "en": "Write", "zh": "写作", "tw": "寫作", "ja": "執筆",
    "ko": "쓰기", "de": "Schreiben", "fr": "Écrire", "es": "Escribir",
}
CONVERT_TITLE = {
    "en": "Convert", "zh": "转换", "tw": "轉換", "ja": "変換",
    "ko": "변환", "de": "Umwandeln", "fr": "Convertir", "es": "Convertir",
}

MORE_APPS_TITLE = {
    "en": "More Apps", "zh": "更多产品", "tw": "更多產品", "ja": "その他のアプリ",
    "ko": "다른 앱", "de": "Weitere Apps", "fr": "Autres apps", "es": "Más apps",
}
MORE_APPS = (
    ("Mole", "鼹", "zh-Hans", "https://mole.fit", {
        "zh": "/zh/", "tw": "/tw/", "ja": "/ja/", "ko": "/ko/", "de": "/de/", "fr": "/fr/", "es": "/es/",
    }, ""),
    ("Yado", "宿", "zh-Hant", "https://yado.house", {
        "zh": "/zh/", "tw": "/tw/", "de": "/de/", "fr": "/fr/", "es": "/es/",
    }, ""),
    ("Clam", "潮", "zh-Hans", "https://clam.day", {
        "zh": "/zh/", "tw": "/zh/", "de": "/de/", "fr": "/fr/",
    }, "foot-new"),
    ("Pake", "殼", "zh-Hant", "https://pake.run", {
        "zh": "/zh", "tw": "/tw", "de": "/de", "fr": "/fr",
    }, ""),
    ("Kaku", "書", "zh-Hant", "https://kaku.fun", {
        "zh": "/zh", "tw": "/zh",
    }, ""),
)


def footer_html(key, *, faq_href="#faq", tools_new_tab=False):
    c = COPY[key]
    store = store_url(key)
    (col_product, col_help), (faq_label, privacy_label) = c["foot"]
    ext = ' target="_blank" rel="noopener"'
    # From the homepage a tool opens in its own tab, so the page someone was
    # reading stays where it was (maintainer 2026-11-25); elsewhere in the
    # site the tools open in place, as every other internal link does.
    tab = ext if tools_new_tab else ""
    foot = (
        f'<div class="foot-col"><p class="foot-col-title">{esc(col_product)}</p>'
        f'<a href="{store}"{ext} data-store>App Store</a><a href="{GITHUB}"{ext}>GitHub</a>'
        f'<a href="{releases_path(key)}">{esc(RELEASES_LABEL[key])}</a>'
        f'<a href="https://x.com/HiTw93"{ext}>X</a><a href="https://t.me/+9f9gf4ZrFSQ2OWVl"{ext}>Telegram</a></div>'
        f'<div class="foot-col"><p class="foot-col-title">{esc(col_help)}</p>'
        f'<a href="{faq_href}">{esc(faq_label)}</a><a href="{blog_path(key)}">{esc(BLOG_LABEL[key])}</a>'
        f'<a href="{tools_hub_path(key)}">{esc(TOOLS_HUB_LABEL[key])}</a>'
        f'<a href="{learn_path(key)}">{esc(LEARN_LABEL[key])}</a>'
        f'<a href="/privacy.html">{esc(privacy_label)}</a></div>'
        f'<div class="foot-col"><p class="foot-col-title">{esc(WRITE_TITLE[key])}</p>'
        f'<a href="{tool_path(key)}"{tab}>{esc(TOOL_LABEL[key])}</a>'
        f'<a href="{tool_path(key, "markdown-table-generator")}"{tab}>{esc(TABLE_LABEL[key])}</a>'
        f'<a href="{tool_path(key, "markdown-viewer")}"{tab}>{esc(VIEWER_LABEL[key])}</a>'
        f'<a href="{tool_path(key, "markmap-editor")}"{tab}>{esc(MARKMAP_LABEL[key])}</a>'
        f'<a href="{tool_path(key, "chinese-typography-cleaner")}"{tab}>{esc(TYPOGRAPHY_LABEL[key])}</a>'
        f'<a href="{tool_path(key, "markdown-word-counter")}"{tab}>{esc(COUNTER_LABEL[key])}</a>'
        f'<a href="{tool_path(key, "markdown-diff")}"{tab}>{esc(DIFF_LABEL[key])}</a>'
        f'<a href="{tool_path(key, "latex-equation-editor")}"{tab}>{esc(LATEX_LABEL[key])}</a></div>'
        f'<div class="foot-col"><p class="foot-col-title">{esc(CONVERT_TITLE[key])}</p>'
        f'<a href="{tool_path(key, "html-to-markdown")}"{tab}>{esc(H2M_LABEL[key])}</a>'
        f'<a href="{tool_path(key, "notes-to-markdown")}"{tab}>{esc(NOTES_CLEAN_LABEL[key])}</a>'
        f'<a href="{tool_path(key, "markdown-to-html")}"{tab}>{esc(M2H_LABEL[key])}</a>'
        f'<a href="{tool_path(key, "markdown-to-pdf")}"{tab}>{esc(PDF_LABEL[key])}</a>'
        f'<a href="{tool_path(key, "markdown-to-wechat")}"{tab}>{esc(WECHAT_LABEL[key])}</a>'
        f'<a href="{tool_path(key, "markdown-to-word")}"{tab}>{esc(WORD_LABEL[key])}</a>'
        f'<a href="{tool_path(key, "markdown-to-image")}"{tab}>{esc(IMAGE_LABEL[key])}</a>'
        f'<a href="{tool_path(key, "markdown-slides")}"{tab}>{esc(SLIDES_LABEL[key])}</a>'
        f'<a href="{tool_path(key, "netnewswire-theme")}"{tab}>{esc(NNW_LABEL[key])}</a></div>'
        f'<div class="foot-col"><p class="foot-col-title">{esc(MORE_APPS_TITLE[key])}</p>'
        + "".join(
            f'<a{f" class=\"{cls}\"" if cls else ""} href="{url}{routes.get(key, "")}"{ext}>{name} <span class="foot-cn" lang="{han_lang}">{han}</span></a>'
            for name, han, han_lang, url, routes, cls in MORE_APPS
        )
        + "</div>"
    )
    return f"""<footer>
  <div class="wrap">
    <div class="foot">
      <div class="foot-mark">
        <p class="foot-name">MiaoYan · <span class="cn" lang="zh-Hant">語</span></p>
        <p class="foot-about">{esc(c['about'])}</p>
      </div>
      <nav class="foot-cols" aria-label="{NAV_ARIA[key][1]}">{foot}</nav>
    </div>
  </div>
</footer>"""


FOOT_CHROME_JS = """// A dark footer on screen tints the browser chrome, as on mole.fit. Safari's toolbar reads
// body's colour, not only theme-color and the root, so body takes the footer's colour and a
// gradient of the page's own ground covers everything above the footer.
(function () {
  var foot = document.querySelector("footer");
  var meta = document.querySelector('meta[name="theme-color"]');
  if (!foot || !meta || !window.IntersectionObserver) return;
  var page = meta.getAttribute("content");
  var dark = getComputedStyle(foot).backgroundColor;
  var root = document.documentElement;
  var body = document.body;
  var ground = getComputedStyle(body).backgroundColor;
  var seen = false;
  function paint() {
    meta.setAttribute("content", seen ? dark : page);
    root.style.backgroundColor = seen ? dark : "";
    if (!seen) {
      body.style.background = "";
      return;
    }
    var below = Math.ceil(body.getBoundingClientRect().bottom - foot.getBoundingClientRect().top);
    body.style.background = "linear-gradient(" + ground + ", " + ground + ") top / 100% calc(100% - " + below + "px) no-repeat " + dark;
  }
  new IntersectionObserver(function (entries) {
    seen = entries[entries.length - 1].isIntersecting;
    paint();
  }).observe(foot);
  window.addEventListener("resize", paint);
})();
"""


def page_script(*parts):
    return "<script>\n" + FOOT_CHROME_JS + "(function () {\n" + "".join(parts) + "})();\n</script>"


def page(key):
    c = COPY[key]
    current = lang_entry(key)
    _, path, lang_attr, _, _, shot = current
    t = french_spacing if key == "fr" else (lambda s: s)
    url = SITE + path
    store = store_url(key)
    og = "zh" if shot == "zh" else "en"
    alternates = "\n".join(
        f'<link rel="alternate" hreflang="{la}" href="{SITE}{p}">' for _, p, la, _, _, _ in LANGS
    )
    # zh-CN alone reaches readers in mainland China; zh-Hans also covers
    # Simplified readers elsewhere, such as Singapore.
    alternates += f'\n<link rel="alternate" hreflang="zh-Hans" href="{SITE}/zh/">'
    trust = "".join(f"<li>{esc(t(x))}</li>" for x in c["trust"])
    trust += f'<li><a class="trust-link" href="{releases_path(key)}">{esc(UPDATES_LABEL[key])}</a></li>'
    tabs = "".join(
        f'<button type="button" data-shot="{s}" aria-pressed="{"true" if i == 0 else "false"}">{esc(c["tabs"][s])}</button>'
        for i, s in enumerate(SHOTS)
    )
    shots = "".join(
        f'<img src="/assets/shots/{shot}-{s}-1400.webp" srcset="/assets/shots/{shot}-{s}-1400.webp 1400w, /assets/shots/{shot}-{s}-2400.webp 2400w" '
        f'sizes="(max-width: 1128px) 100vw, 1000px" width="2400" height="1560" alt="{esc(c["alts"][s])}" data-shot="{s}"'
        f'{" fetchpriority=\"high\"" if i == 0 else " loading=\"lazy\" hidden"}>'
        for i, s in enumerate(SHOTS)
    )
    captions = json.dumps({k: t(v) for k, v in c["captions"].items()}, ensure_ascii=False)
    gallery_js = f"""  var captions = {captions};
  var frame = document.querySelector('.gallery-frame');
  var caption = document.querySelector('.gallery-caption');
  document.querySelectorAll('.tabs button').forEach(function (tab) {{
    tab.addEventListener('click', function () {{
      var shot = tab.dataset.shot;
      document.querySelectorAll('.tabs button').forEach(function (t) {{ t.setAttribute('aria-pressed', t === tab ? 'true' : 'false'); }});
      frame.querySelectorAll('img').forEach(function (img) {{ img.hidden = img.dataset.shot !== shot; }});
      caption.textContent = captions[shot];
    }});
  }});
  // As on mole.fit, a click on the left half of the screenshot shows the previous shot, the right half the next.
  frame.addEventListener('click', function (event) {{
    var tabs = Array.prototype.slice.call(document.querySelectorAll('.tabs button'));
    var i = tabs.findIndex(function (t) {{ return t.getAttribute('aria-pressed') === 'true'; }});
    var box = frame.getBoundingClientRect();
    var step = event.clientX < box.left + box.width / 2 ? tabs.length - 1 : 1;
    tabs[(i + step) % tabs.length].click();
  }});
"""
    cards = "".join(f'<div class="card"><h3>{esc(a)}</h3><p>{esc(t(d))}</p></div>' for a, d in c["features"])
    compare = "".join(f'<div class="card"><h3>{esc(a)}</h3><p>{esc(t(d))}</p></div>' for a, d in c["compare"])
    faq = "".join(f"<details><summary>{esc(t(q))}</summary><p>{code_spans(esc(t(a)))}</p></details>" for q, a in c["faq"])
    ld = json.dumps(
        {
            "@context": "https://schema.org",
            "@graph": [
                {
                    "@type": "Organization",
                    "@id": SITE + "/#organization",
                    "name": "MiaoYan",
                    "alternateName": "妙言",
                    "url": SITE + "/",
                    "logo": SITE + "/assets/icon-180.png",
                    "address": {
                        "@type": "PostalAddress",
                        "addressLocality": "Hangzhou",
                        "addressRegion": "Zhejiang",
                        "addressCountry": "CN",
                    },
                    "founder": {
                        "@type": "Person",
                        "name": "Tw93",
                        "url": "https://tw93.fun/",
                        "sameAs": ["https://github.com/tw93", "https://x.com/HiTw93"],
                    },
                    "sameAs": [GITHUB, APP_STORE, "https://x.com/HiTw93"],
                    "contactPoint": {
                        "@type": "ContactPoint",
                        "contactType": "customer support",
                        "url": GITHUB + "/issues",
                    },
                },
                {
                    "@type": "SoftwareApplication",
                    "@id": SITE + "/#app",
                    "name": "MiaoYan",
                    "alternateName": "妙言",
                    "url": url,
                    "inLanguage": lang_attr,
                    "downloadUrl": APP_STORE,
                    "license": "https://opensource.org/licenses/MIT",
                    "applicationCategory": "ProductivityApplication",
                    "operatingSystem": "macOS 12.0 or later, iOS 18.0 or later, iPadOS 18.0 or later",
                    "keywords": "Mac Markdown editor, native Markdown notebook, Swift Markdown app, iCloud Markdown notes, MiaoYan",
                    "description": c["description"],
                    "author": {
                        "@type": "Person",
                        "name": "Tw93",
                        "url": "https://tw93.fun/",
                        "sameAs": ["https://github.com/tw93", "https://x.com/HiTw93"],
                    },
                    "sameAs": [GITHUB, APP_STORE],
                },
                {
                    "@type": "FAQPage",
                    "mainEntity": [
                        {
                            "@type": "Question",
                            "name": t(q),
                            "acceptedAnswer": {"@type": "Answer", "text": t(a).replace("`", "")},
                        }
                        for q, a in c["faq"]
                    ],
                },
            ],
        },
        ensure_ascii=False,
    )
    # A first visit to / goes to the page for the browser's language; picking
    # a language in the menu is remembered and wins from then on. zh-CN is the
    # value the two-language site stored for Chinese.
    redirect = (
        "<script>try{var s=localStorage.getItem('miaoyanLang');if(s==='zh-CN')s='zh';"
        "var p={zh:'/zh/',tw:'/tw/',ja:'/ja/',ko:'/ko/',de:'/de/',fr:'/fr/',es:'/es/'};"
        "if(!s){var l=((navigator.languages&&navigator.languages[0])||navigator.language||'').toLowerCase();"
        "s=/^zh-(tw|hk|mo|hant)/.test(l)?'tw':l.slice(0,2)}"
        "if(p[s])location.replace(p[s]+location.search+location.hash)}catch(e){}</script>"
        if key == "en"
        else ""
    )
    return f"""<!DOCTYPE html>
<html lang="{lang_attr}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="theme-color" content="#fbfaf6">
<meta name="robots" content="max-image-preview:large">
<meta name="apple-itunes-app" content="app-id=6759252269">
<script>document.documentElement.classList.add('js')</script>
{redirect}
<title>{esc(c['title'])}</title>
<meta name="description" content="{esc(c['description'])}">
<link rel="canonical" href="{url}">
{alternates}
<link rel="alternate" hreflang="x-default" href="{SITE}/">
<link rel="alternate" type="text/markdown" href="{SITE}/index.md">
<link rel="alternate" type="text/plain" href="{SITE}/llms.txt" title="MiaoYan product facts">
<link rel="ai-catalog" href="{SITE}/.well-known/ai-catalog.json">
<meta property="og:type" content="website">
<meta property="og:url" content="{url}">
<meta property="og:title" content="{esc(c['title'])}">
<meta property="og:description" content="{esc(c['description'])}">
<meta property="og:image" content="{SITE}/assets/shots/og-{og}.jpg">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:creator" content="@HiTw93">
<meta name="twitter:image" content="{SITE}/assets/shots/og-{og}.jpg">
{ICONS}
{font_preload(key)}<link rel="preload" as="image" href="/assets/shots/{shot}-edit-1400.webp" imagesrcset="/assets/shots/{shot}-edit-1400.webp 1400w, /assets/shots/{shot}-edit-2400.webp 2400w" imagesizes="(max-width: 1128px) 100vw, 1000px">
{HEAD_ASSETS}
<script type="application/ld+json">{ld}</script>
</head>
<body>
<div class="wrap">
{header_html(key, hide_cta=True)}
<main>
  <div class="hero">
    <h1>{esc(c['h1'])}<span class="cn-orbit"><span class="cn" lang="zh-Hant">語</span></span></h1>
    <p class="tagline">{esc(t(c['tagline']))}</p>
    <ul class="trust">{trust}</ul>
    <div class="cta hero-cta">
      <a class="btn btn-primary" href="{store}" target="_blank" rel="noopener" data-store>{APPLE}{esc(c['cta'][0])}</a>
      <a class="btn btn-ghost" href="{GITHUB}" target="_blank" rel="noopener">{GITHUB_MARK}{esc(c['cta'][1])}</a>
    </div>
  </div>

  <section id="features" aria-labelledby="gallery-title">
    <h2 class="section-title" id="gallery-title">{esc(c['gallery_title'])}</h2>
    <p class="section-lede">{esc(t(c['gallery_lede']))}</p>
    <div class="gallery-frame">{shots}</div>
    <div class="gallery-bar">
      <p class="gallery-caption" aria-live="polite">{esc(t(c['captions']['edit']))}</p>
      <div class="tabs">{tabs}</div>
    </div>
  </section>

  <section id="devices" aria-labelledby="devices-title">
    <h2 class="section-title" id="devices-title">{esc(c['devices_title'])}</h2>
    <p class="section-lede">{esc(t(c['devices_lede']))}</p>
    <div class="devices">
      <figure class="device phone"><img src="/assets/shots/{shot}-iphone.webp" width="700" height="1431" loading="lazy" alt="{esc(c['device_alts'][0])}"></figure>
      <figure class="device pad"><img src="/assets/shots/{shot}-ipad.webp" width="1400" height="1826" loading="lazy" alt="{esc(c['device_alts'][1])}"></figure>
    </div>
    <div class="cta devices-cta"><a class="btn btn-primary" href="{store}" target="_blank" rel="noopener" data-store>{APPLE}{esc(c['devices_cta'])}</a><div class="store-qr"><img src="/assets/qr-app-store.svg" width="74" height="74" loading="lazy" alt=""><span>{esc(c['devices_scan'])}</span></div></div>
  </section>

  <section aria-labelledby="why-title">
    <h2 class="section-title" id="why-title">{esc(c['features_title'])}</h2>
    <div class="cards">{cards}</div>
  </section>

  <section aria-labelledby="who-title">
    <h2 class="section-title" id="who-title">{esc(c['compare_title'])}</h2>
    <div class="cards">{compare}</div>
  </section>

  <section id="faq" class="faq" aria-labelledby="faq-title">
    <h2 class="section-title" id="faq-title">{esc(c['faq_title'])}</h2>
    {faq}
    {contact_html(key)}
  </section>
{blog_latest_html(key)}</main>
</div>
{footer_html(key, tools_new_tab=True)}
{page_script(gallery_js, STORE_JS, HIDE_CTA_JS, LANG_JS, CONTACT_JS)}
{ANALYTICS}
</body>
</html>
"""


def blog_latest_html(key):
    """The three newest posts close the home page, as on mole.fit, in the two
    languages the blog is written in."""
    if key not in ("en", "zh"):
        return ""
    posts = json.loads((ROOT / "content/blog/index.json").read_text())["posts"]
    today = time.strftime("%Y-%m-%d")
    live = [p for p in posts if p["date"] <= today]
    newest = sorted(live, key=lambda p: (p["date"], p.get("modified") or ""), reverse=True)[:3]
    items = "".join(
        f'<li><a href="{blog_path(key)}{p["slug"]}/"><span class="blog-latest-title">{esc(p[key]["title"])}</span>'
        f'<time class="blog-latest-date" datetime="{p["date"]}">{p["date"]}</time></a></li>'
        for p in newest
    )
    title = "From the blog" if key == "en" else "近期文章"
    return (f'  <section id="latest" class="blog-latest"><h2 class="section-title"><a href="{blog_path(key)}">{title}</a></h2>'
            f'<ul class="blog-latest-list">{items}</ul></section>\n')


def chrome_page_text(name):
    """Return updated chrome text for a hand-written page without writing disk."""
    script = page_script(STORE_JS, LANG_JS)
    path = ROOT / name
    text = path.read_text(encoding="utf-8")
    text = re.sub(
        r'<link rel="stylesheet" href="/site.css">|<style id="site-css">.*?</script>\n<script id="prefetch-fallback">.*?</script>',
        lambda m: HEAD_ASSETS, text, count=1, flags=re.S,
    )
    text = re.sub(r'<header class="nav">.*?</header>', lambda m: header_html("en", home="/"), text, count=1, flags=re.S)
    # Every bare <script> here is page_script's. It starts with a comment since
    # the footer chrome, so matching on its first line left a copy per build.
    text = re.sub(r'\n<script>\n.*?\n</script>', "", text, flags=re.S)
    footer = footer_html("en", faq_href="/#faq")
    if "<footer>" in text:
        text = re.sub(r"<footer>.*?</footer>", lambda m: footer, text, count=1, flags=re.S)
    else:
        text = text.replace("</main>\n</div>\n", "</main>\n</div>\n" + footer + "\n", 1)
    text = text.replace("</footer>\n", "</footer>\n" + script + "\n", 1)
    if text.count("<script>\n") != 1:
        raise SystemExit(f"{name}: expected one page script, found {text.count(chr(60) + 'script>' + chr(10))}")
    return text


def outputs():
    files = {}
    for key, path, *_ in LANGS:
        out = ROOT / "index.html" if path == "/" else ROOT / path.strip("/") / "index.html"
        files[out] = page(key)
    for name in ("privacy.html", "404.html"):
        files[ROOT / name] = chrome_page_text(name)
    return files


def main():
    check = "--check" in sys.argv
    files = outputs()
    if check:
        stale = [
            str(path.relative_to(ROOT))
            for path, text in files.items()
            if not path.is_file() or path.read_text(encoding="utf-8") != text
        ]
        for s in stale:
            print(f"stale: {s}", file=sys.stderr)
        if stale:
            sys.exit("site is out of date: run python3 -I scripts/build-site.py")
    else:
        for path, text in files.items():
            path.parent.mkdir(exist_ok=True)
            path.write_text(text, encoding="utf-8")
        print("wrote", ", ".join(p for _, p, *_ in LANGS))
        print("wrote privacy.html, 404.html chrome")
    # A Chinese character missing from the font subset would fall back to the
    # system face; fail loudly so the subsets get regenerated with the copy.
    checked = subprocess.run([sys.executable, "-I", str(ROOT / "scripts" / "build-fonts.py"), "--check"])
    if checked.returncode:
        sys.exit("font subsets are out of date: run python3 scripts/build-fonts.py")
    if check:
        print(f"site-ok ({len(LANGS)} locales)")


if __name__ == "__main__":
    main()
