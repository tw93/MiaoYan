# V4.13.0 Teostra 🦁

1. Mac：从网页复制单行标题粘贴时只保留文字，不再多带井号和空白锚点链接，行首不带斜杠输入 img 或 video 按 Tab 也在当前行展开
2. Mac：设置窗口改为分组卡片排布，云盘目录统一显示为 iCloud 云盘，西班牙语系统下默认直接显示西语界面
3. Mac：从访达双击打开笔记时恢复上次保存的预览状态，从预览切回编辑时自动暂停正在播放的音视频
4. Mac：右键笔记列表不再出现白色方框，uPic 或 Picsee 上传期间改了图片链接也不会误删本地原图
5. 双向链接支持输入 [[ 时实时弹出候选补全并上下滚动选择，重命名笔记后其他笔记里的对应链接自动跟着改名，并保留别名、小标题锚点和正在编辑笔记的撤销记录
6. 信息面板展示字数、字符、段落和预计阅读时长四项统计，并列出所有链向当前笔记的反向链接，点击即可跳转
7. 支持 ==高亮== 语法与预览内联脚注，源码编辑区可直接点击勾选待办方框
8. 搜索支持按 #标签 和 todo: 待办筛选，点开搜索结果自动跳到第一处匹配并高亮
9. 支持直接将粘贴或插入的图片上传到 S3 或 Cloudflare R2 存储桶，密钥保存在系统钥匙串中
10. 在 Mac、iPhone 和 iPad 之间可通过系统接力（Handoff）接着当前位置读或写同一篇笔记，只调整缩进或空行的修改也会记入历史版本，同步冲突时自动保存快照供对比
11. iPhone 和 iPad：支持导出 PDF、复制富文本与 HTML，分享为图片支持自由开关底部署名，启动后自动离线同步云端笔记与附件
12. iPhone 和 iPad：编辑器表格按列等宽对齐，列表自动悬挂缩进，iPad 支持分栏边写边看实时预览并同步滚动，支持从其他应用直接拖入图片，多窗口下打开链接落到最前面的窗口

---

1. Mac: Copying a single heading from a web page pastes just its words without hash marks or empty permalink URLs, and typing img or video at the start of a line and pressing Tab expands on that line
2. Mac: Settings groups related options into cards, names the cloud folder iCloud Drive as Finder does, and follows a Spanish system language out of the box
3. Mac: Double-clicking a note in Finder restores your saved preview mode, and leaving the preview pauses any playing video or audio
4. Mac: Right-clicking the note list no longer draws a white frame around the row, and editing an image link while uPic or Picsee uploads keeps the local picture
5. Typing [[ opens a scrollable list of matching note titles, and renaming a note updates links to it across your library while keeping aliases, heading anchors and the open note's undo history
6. Note Info shows word, character and paragraph counts alongside reading time, and lists every backlink so a click or tap opens that note
7. Notes support ==highlight== marks and inline footnote previews, and task checkboxes can be ticked right in the Markdown source
8. Search filters notes by #tag and todo: items, and opening a match jumps straight to the first hit
9. Pasted or inserted images can upload straight to an S3 or Cloudflare R2 bucket, with the secret key kept in your Keychain
10. Handoff lets you pick up the note you are reading or writing at the same place across Mac, iPhone and iPad, version history records indent- and blank-line-only edits, and sync conflicts save snapshots for side-by-side comparison
11. iPhone and iPad: Export notes to PDF, copy rich text and HTML, freely show or hide the bottom signature in Share as Image, and automatically keep iCloud notes and attachments downloaded offline
12. iPhone and iPad: Align Markdown tables and hanging list indents in the editor, and on iPad use side-by-side Split View preview with synced scrolling, drag images in from other apps, and open links in the frontmost window
