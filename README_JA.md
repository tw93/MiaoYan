<div align="center">
  <a href="https://miaoyan.app/" target="_blank"><img src="https://raw.githubusercontent.com/tw93/MiaoYan/main/Resources/app.icon/Assets/43.png" width="138" /></a>
  <h1>MiaoYan</h1>
  <p><b>ローカルの Markdown ノートのためのネイティブ Mac アプリ</b></p>
  <p>MiaoYan は中国語の妙言、言葉を超えた言葉という意味です。</p>
  <p><a href="README.md">English</a> · <a href="README_CN.md">中文</a> · <a href="README_TW.md">繁體</a> · 日本語 · <a href="README_KR.md">한국어</a> · <a href="README_DE.md">Deutsch</a> · <a href="README_FR.md">Français</a></p>
  <a href="https://x.com/HiTw93" target="_blank"><img alt="Twitter Follow" src="https://img.shields.io/badge/follow-Tw93-red?style=flat-square&logo=x"></a>
  <a href="https://t.me/+9f9gf4ZrFSQ2OWVl" target="_blank"><img alt="Telegram" src="https://img.shields.io/badge/chat-Telegram-blueviolet?style=flat-square&logo=Telegram"></a>
  <a href="https://github.com/tw93/MiaoYan/releases" target="_blank"><img alt="GitHub Downloads" src="https://img.shields.io/github/downloads/tw93/MiaoYan/total.svg?style=flat-square"></a>
  <a href="https://github.com/tw93/MiaoYan/commits" target="_blank"><img alt="GitHub Commit Activity" src="https://img.shields.io/github/commit-activity/m/tw93/MiaoYan?style=flat-square"></a>
  <a href="https://github.com/tw93/MiaoYan/issues?q=is%3Aissue+is%3Aclosed" target="_blank"><img alt="GitHub Closed Issues" src="https://img.shields.io/github/issues-closed/tw93/MiaoYan.svg?style=flat-square"></a>
  <img alt="macOS 12.0+" src="https://img.shields.io/badge/macOS-12.0%2B-orange?style=flat-square">
</div>

<img src="https://miaoyan.app/assets/shots/readme-en.webp?v=20261106" width="900" alt="Mac、iPad、iPhone の MiaoYan" />

## 特徴

- **ローカルファースト**: ノートは選んだフォルダ内の Markdown ファイル、データ収集なし、デバイス間の同期は iCloud Drive や Nutstore で
- **集中**: フォルダ、ノート一覧、エディタの3ペイン構成、ダークモード対応、プラグイン管理は不要
- **ネイティブ**: Swift 6 製で Web ラッパーより軽量、2ペインプレビューは 60fps の双方向スクロール同期、macOS Finder の Quick Look での `.md` プレビューも内蔵
- **必要十分**: SQLite FTS5 全文検索（`#tag`、`todo:` フィルタ対応）、クイックオープン（`⇧⌘O`）、固定できる目次（`⌘5`）、双方向リンクとバックリンク、LaTeX 数式、Mermaid / PlantUML / Markmap 図、バージョン履歴のインライン差分、自動整形、PPT プレゼンテーション、ネイティブ S3 / Cloudflare R2 画像アップロード、Word（`.docx`）/ PDF / オフライン HTML / PNG 書き出し、Notion / Roam / Logseq / Bear インポートを内蔵
- **どこでも**: iPhone と iPad 版は [App Store](https://apps.apple.com/app/miaoyan/id6759252269) にあり、Mac と一度のロック解除で共通、同じ iCloud Drive のフォルダを開くので、スマホやタブレットでも続きを書けて、ノートを画像として共有したり、ウィジェットや Siri、ショートカットから新規作成したりもできる

## インストール

App Store からのインストールがおすすめです。5 件まで無料、一度のロック解除で iPhone・iPad・Mac で使え、自動でアップデートされます:

<a href="https://apps.apple.com/app/miaoyan/id6759252269"><img src="https://cdn.tw93.fun/uPic/C3Renh.png" width="160" alt="Download on the Mac App Store" /></a>

Mac のオープンソース版は Homebrew（`brew install --cask miaoyan`）または [GitHub Releases](https://github.com/tw93/MiaoYan/releases/latest) からも入手できます（macOS 12.0+）。

## Nutstore や他のクラウドストレージとの同期

MiaoYan は WebDAV やクラウドストレージのアカウントにログインせず、指定された Markdown フォルダの読み書きのみを行います。インストール後、iCloud Drive、Nutstore デスクトップクライアントの同期フォルダ、または任意の場所に `MiaoYan` フォルダを作成し、設定（⌘,）で保存先に指定すれば書き始められます。デバイス間の同期は iCloud Drive、Nutstore、Dropbox などのクライアントに任せます。

- **iPhone**: システムの「ファイル」アプリで同じフォルダを選択し、クラウドアプリが書き込み可能なフォルダを提供していない場合は iCloud Drive を使うか、そのアプリ内でオフライン利用可能にしてから選択
- **フォルダ検証**: 切り替え前に読み書き権限を確認し、利用できない場合は保存先を変更せず、アプリ側の同期エラーとして誤認させない

## CLI ツール

```bash
# インストール
curl -fsSL https://raw.githubusercontent.com/tw93/MiaoYan/main/scripts/install.sh | bash

# 使い方
miao list [フォルダ] [--json]       # 最上位フォルダ、または指定フォルダの Markdown を一覧表示
miao search <キーワード> [--json]   # ノート検索（複数語・#tag・todo: 対応）
miao tags [--json]                  # ライブラリ全体のタグ一覧
miao todos [--json]                 # 未完了タスク（- [ ]）の一覧
miao backlinks <タイトル> [--json]  # [[タイトル]] へのバックリンクを検索
miao open <タイトル|パス>           # ノートまたはフォルダを開く
miao cat <タイトル|パス>            # ノート内容を表示
miao new <タイトル> [内容]          # 新規ノート作成
miao update                         # CLI をアップデート
```

## 2ペイン編集・プレビューモード

編集ペインとプレビューペインを並べて表示します。`⌘\` で切り替えるか、設定の「エディタ」で「標準のモード」を「分割」にすると有効になります。なぜ Typora のような WYSIWYG にしないのか。Markdown の原文を見ながら書いてほしいからで、Swift でネイティブの WYSIWYG を作ると重く、安定させるのも難しくなります。分割モードなら書くことに集中でき、すぐ隣にリアルタイムのプレビューがあります。

<img src="https://miaoyan.app/assets/shots/en-split-2400.webp" width="100%" alt="2ペイン編集・プレビューモード" />

## ドキュメント

- [MiaoYan の紹介](Resources/Initial/Introduction%20to%20MiaoYan.md) - 使い方とキーボードショートカット
- [Markdown 構文ガイド](Resources/Initial/MiaoYan%20Markdown%20Syntax%20Guide.md) - 数式や図を含む構文リファレンス
- [PPT プレゼンテーションモード](Resources/Initial/MiaoYan%20PPT.md) - `---` スライド区切りを使ったプレゼンテーションガイド
- [MiaoYan Agent Skill](skills/miaoyan) - MiaoYan の構文、検索、書き出し、添付ファイル、PPT、CLI ワークフローをエージェントに学習させる
- [MiaoYan Markdown Viewer（Chrome 拡張機能）](https://chromewebstore.google.com/detail/miaoyan-markdown-viewer-r/jfbhohfabjdpiinkigocnlgkhaopnaee)（[Edge アドオン](https://microsoftedge.microsoft.com/addons/detail/miaoyan-markdown-viewer-/bpglhpjabingekgeidcdngbadjlijnki)）- ローカルの `.md` ファイルや Markdown の URL をオフラインで表示。[無料のオンライン Markdown ツール](https://miaoyan.app/tools/)もあります

`npx skills add tw93/MiaoYan/skills/miaoyan -g` で公式 Skill をインストールできます。Claude Code では `/plugin install miaoyan --marketplace tw93/MiaoYan` でもインストールできます。

## サポート

- 私が作った有料の Mac クリーナー [Mole for Mac](https://mole.fit) を使っていただくのが、いちばん直接的な支援になります
- MiaoYan が役に立ったら、Star を付けたり、[共有](https://x.com/intent/tweet?url=https://github.com/tw93/MiaoYan&text=MiaoYan%20-%20%E3%83%AD%E3%83%BC%E3%82%AB%E3%83%AB%E3%81%AE%20Markdown%20%E3%83%8E%E3%83%BC%E3%83%88%E3%81%AE%E3%81%9F%E3%82%81%E3%81%AE%E3%83%8D%E3%82%A4%E3%83%86%E3%82%A3%E3%83%96%20Mac%20%E3%82%A2%E3%83%97%E3%83%AA)したり、Issue や PR をお寄せください
- 私にはタンユエン（湯円）とコーラ（可楽）という2匹の猫がいます。もし MiaoYan を気に入っていただけたら、<a href="https://cats.tw93.fun?name=MiaoYan" target="_blank">缶詰 🥩</a> をプレゼントしていただけると嬉しいです

支援してくださった方々 🐱

<a href="https://cats.tw93.fun?name=MiaoYan"><img src="https://raw.githubusercontent.com/tw93/sponsors/main/assets/sponsors.svg" width="1000" loading="lazy" /></a>

## 謝辞

- [glushchenko/fsnotes](https://github.com/glushchenko/fsnotes) - 初期のプロジェクト構造リファレンス
- [stackotter/swift-cmark-gfm](https://github.com/stackotter/swift-cmark-gfm) - Swift Markdown パーサー
- [simonbs/Prettier](https://github.com/simonbs/Prettier) - Markdown フォーマットユーティリティ
- [raspu/Highlightr](https://github.com/raspu/Highlightr) - シンタックスハイライト
- [hakimel/reveal.js](https://github.com/hakimel/reveal.js) - PPT プレゼンテーションフレームワーク

## ライセンス

MIT License
