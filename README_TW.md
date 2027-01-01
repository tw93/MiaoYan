<div align="center">
  <a href="https://miaoyan.app/" target="_blank"><img src="https://raw.githubusercontent.com/tw93/MiaoYan/main/Resources/app.icon/Assets/43.png" width="138" /></a>
  <h1>妙言</h1>
  <p><b>輕靈的 Markdown 筆記本伴你寫出妙言</b></p>
  <p><a href="README.md">English</a> · <a href="README_CN.md">中文</a> · 繁體 · <a href="README_JA.md">日本語</a> · <a href="README_KR.md">한국어</a> · <a href="README_DE.md">Deutsch</a> · <a href="README_FR.md">Français</a></p>
  <a href="https://x.com/HiTw93" target="_blank"><img alt="Twitter 追蹤" src="https://img.shields.io/badge/follow-Tw93-red?style=flat-square&logo=x"></a>
  <a href="https://t.me/+9f9gf4ZrFSQ2OWVl" target="_blank"><img alt="Telegram 群組" src="https://img.shields.io/badge/chat-Telegram-blueviolet?style=flat-square&logo=Telegram"></a>
  <a href="https://github.com/tw93/MiaoYan/releases" target="_blank"><img alt="GitHub 下載量" src="https://img.shields.io/github/downloads/tw93/MiaoYan/total.svg?style=flat-square"></a>
  <a href="https://github.com/tw93/MiaoYan/commits" target="_blank"><img alt="GitHub 提交活躍度" src="https://img.shields.io/github/commit-activity/m/tw93/MiaoYan?style=flat-square"></a>
  <a href="https://github.com/tw93/MiaoYan/issues?q=is%3Aissue+is%3Aclosed" target="_blank"><img alt="GitHub 已關閉議題" src="https://img.shields.io/github/issues-closed/tw93/MiaoYan.svg?style=flat-square"></a>
  <img alt="macOS 12.0+" src="https://img.shields.io/badge/macOS-12.0%2B-orange?style=flat-square">
</div>

<img src="https://miaoyan.app/assets/shots/readme-zh.webp?v=20261115" width="900" alt="妙言在 Mac、iPad 和 iPhone 上" />

## 特點

- **純本地**：筆記就是你選定資料夾裡的 Markdown 檔案，不收集資料，要跨裝置就交給 iCloud 雲碟或堅果雲同步
- **專注**：資料夾、筆記列表和編輯器分成三欄，內建深色模式，不用維護外掛
- **原生**：Swift 6 開發，比網頁套殼更輕，分欄預覽支援 60fps 雙向捲動同步，內建 macOS Finder Quick Look 空白鍵預覽 `.md`
- **夠用**：內建 SQLite FTS5 全文搜尋（支援 `#tag`、`todo:` 篩選）、快速開啟（`⇧⌘O`）、可停靠目錄（`⌘5`）、雙向連結與反向連結、LaTeX 公式、Mermaid / PlantUML / Markmap 圖表、版本歷史行內比對、自動排版、PPT 簡報、原生 S3 / Cloudflare R2 圖床上傳、Word（`.docx`）/ PDF / 離線 HTML / PNG 匯出，以及 Notion / Roam / Logseq / Bear 匯入
- **隨身**：iPhone 和 iPad 版在 [App Store](https://apps.apple.com/app/miaoyan/id6759252269) 上，和 Mac 一次解鎖通用，打開同一個 iCloud 雲碟筆記資料夾，在手機和平板上也能接著寫，還能把筆記分享成圖片，用小工具、Siri 和捷徑新增筆記

## 安裝使用

推薦從 App Store 安裝，免費寫 5 篇，一次解鎖 iPhone、iPad 和 Mac 都能用，自動更新：

<a href="https://apps.apple.com/app/miaoyan/id6759252269"><img src="https://cdn.tw93.fun/uPic/C3Renh.png" width="160" alt="Download on the Mac App Store" /></a>

Mac 開源版也可以用 Homebrew（`brew install --cask miaoyan`）安裝，或從 [GitHub Releases](https://github.com/tw93/MiaoYan/releases/latest) 下載（macOS 12.0+）。

## 用堅果雲或其他雲端硬碟同步妙言

妙言不會登入 WebDAV 或雲端硬碟帳號，只讀寫你指定的 Markdown 資料夾，跨裝置同步交給 iCloud 雲碟、堅果雲、Dropbox 等雲端硬碟用戶端。安裝後在 iCloud 雲碟、堅果雲桌面用戶端的同步目錄或其他位置建立 `MiaoYan` 資料夾，開啟設定（⌘,）將儲存位置指向它，就可以開始寫了。

- **iPhone**：在系統「檔案」App 中選擇同一個雲端硬碟資料夾，雲端硬碟 App 沒有提供可寫入資料夾的話，就用 iCloud 雲碟，或先在雲端硬碟 App 裡把這個資料夾設為可離線存取再選
- **目錄檢查**：妙言會在切換目錄前確認資料夾可讀寫，無法使用時保留原路徑，也不會將問題誤報為妙言自己的雲端同步失敗

## 命令列工具

```bash
# 安裝
curl -fsSL https://raw.githubusercontent.com/tw93/MiaoYan/main/scripts/install.sh | bash

# 使用
miao list [資料夾] [--json]       # 列出一級目錄，或列出指定目錄下的 Markdown
miao search <關鍵字> [--json]     # 搜尋筆記（支援多詞、#tag、todo:）
miao tags [--json]                # 列出筆記庫中的所有標籤
miao todos [--json]               # 列出未完成待辦（- [ ]）
miao backlinks <標題> [--json]    # 查找連結到 [[標題]] 的反向連結
miao open <標題|路徑>             # 在妙言中開啟筆記或資料夾
miao cat <標題|路徑>              # 輸出筆記內容
miao new <標題> [內容]            # 建立新筆記
miao update                       # 更新 CLI
```

## 分欄編輯預覽模式

編輯區與預覽區並排顯示，按 `⌘\` 切換分欄模式，或在設定的編輯器頁將預設模式設為分欄。為什麼不做 Typora 式所見即所得？我想讓你一直看著 Markdown 原文寫，用原生 Swift 做所見即所得很重，也難保證穩定，分欄模式能專心寫字，旁邊就是即時預覽。

<img src="https://miaoyan.app/assets/shots/zh-split-2400.webp?v=20261115" width="100%" alt="分欄編輯預覽模式" />

## 使用指南

- [介紹妙言](Resources/Initial/介绍妙言.md) - 使用說明和快捷鍵
- [Markdown 語法指南](Resources/Initial/妙言%20Markdown%20语法指南.md) - 語法示範，含數學公式和圖表
- [PPT 簡報模式](Resources/Initial/妙言%20PPT.md) - 使用 `---` 分隔投影片的簡報指南
- [妙言 Agent Skill](skills/miaoyan) - 讓 Agent 掌握妙言語法、搜尋、匯出、附件、PPT 與 CLI 使用方式
- [妙言 Markdown 預覽（Chrome 擴充功能）](https://chromewebstore.google.com/detail/miaoyan-markdown-viewer-r/jfbhohfabjdpiinkigocnlgkhaopnaee)（[Edge 擴充功能](https://microsoftedge.microsoft.com/addons/detail/miaoyan-markdown-viewer-/bpglhpjabingekgeidcdngbadjlijnki)）- 瀏覽器本地離線預覽 `.md` 檔案與線上 Markdown 原文，以及[免費線上 Markdown 工具箱](https://miaoyan.app/zh/tools/)

執行 `npx skills add tw93/MiaoYan/skills/miaoyan -g` 安裝官方 Skill，在 Claude Code 裡也可以用 `/plugin install miaoyan --marketplace tw93/MiaoYan` 安裝。

## 支持

- 購買我製作的 Mac 清理工具 [Mole for Mac](https://mole.fit)，是對我最直接的支持
- 如果你喜歡妙言，歡迎給它一個 Star，推薦給身邊喜歡純文字的朋友，[分享出去](https://x.com/intent/tweet?url=https://github.com/tw93/MiaoYan&text=%E5%A6%99%E8%A8%80%20-%20%E8%BC%95%E9%9D%88%E7%9A%84%20Markdown%20%E7%AD%86%E8%A8%98%E6%9C%AC%E4%BC%B4%E4%BD%A0%E5%AF%AB%E5%87%BA%E5%A6%99%E8%A8%80)，或者提 issue 和 PR
- 我有兩隻貓，湯圓和可樂，如果妙言讓你開心，可以<a href="https://cats.tw93.fun?name=MiaoYan" target="_blank">請她們吃罐頭 🥩</a>

這些可愛的朋友已經餵過了 🐱

<a href="https://cats.tw93.fun?name=MiaoYan"><img src="https://raw.githubusercontent.com/tw93/sponsors/main/assets/sponsors.svg" width="1000" loading="lazy" /></a>

## 致謝

- [glushchenko/fsnotes](https://github.com/glushchenko/fsnotes) - 專案初始結構參考
- [stackotter/swift-cmark-gfm](https://github.com/stackotter/swift-cmark-gfm) - Swift Markdown 解析器
- [simonbs/Prettier](https://github.com/simonbs/Prettier) - Markdown 格式化工具
- [raspu/Highlightr](https://github.com/raspu/Highlightr) - 語法高亮支援
- [hakimel/reveal.js](https://github.com/hakimel/reveal.js) - PPT 簡報框架

## 授權

MIT License
