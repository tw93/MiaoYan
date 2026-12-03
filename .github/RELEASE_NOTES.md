# V4.13.0 Teostra 🦁

1. Mac：从网页复制单行标题粘贴时只保留文字，不再多带井号和空白锚点链接，行首不带斜杠输入 img 或 video 按 Tab 也在当前行展开
2. Mac：设置窗口改为分组卡片排布，云盘目录统一显示为 iCloud 云盘，西班牙语系统下默认直接显示西语界面
3. Mac：从访达双击打开笔记时恢复上次保存的预览状态，预览时预览按钮会亮起，从预览切回编辑时自动暂停正在播放的音视频
4. Mac：右键笔记列表不再出现白色方框，连着鼠标时滚动条也保持纤细，uPic 或 Picsee 上传期间改了图片链接也不会误删本地原图
5. Mac：导出的 PDF 带上标题书签和页码，从中复制出来的中文是正常文字，导出 PNG 和 PDF 时视频显示为封面或第一帧画面
6. Mac：预览中点击 /files/ 附件链接直接打开对应文件，妙言 PPT 跟随演示字号设置，较长的幻灯片也能上下滚动
7. 双向链接支持输入 [[ 时实时弹出候选补全并上下滚动选择，重命名笔记后其他笔记里的对应链接自动跟着改名，并保留别名、小标题锚点和正在编辑笔记的撤销记录
8. 信息面板展示字数、字符、段落和预计阅读时长四项统计，并列出所有链向当前笔记的反向链接，点击即可跳转
9. 支持 ==高亮== 语法与预览内联脚注，源码编辑区可直接点击勾选待办方框
10. 搜索支持按 #标签 和 todo: 待办筛选，点开搜索结果自动跳到第一处匹配并高亮
11. 支持直接将粘贴或插入的图片上传到 S3 或 Cloudflare R2 存储桶，密钥保存在系统钥匙串中
12. 在 Mac、iPhone 和 iPad 之间可以用接力接着当前位置读或写同一篇笔记，Mac 上遇到同步冲突或其他设备刚改过同一篇笔记时，先把那一版存进版本历史
13. iPhone 和 iPad：支持导出 PDF 和复制 HTML，云端笔记自动下载供离线阅读，附件只在 Wi-Fi 等不计流量的网络下下载
14. iPhone 和 iPad：编辑器表格按列等宽对齐，列表自动悬挂缩进，iPad 支持分栏边写边看实时预览，预览跟着编辑位置滚动，支持从其他应用直接拖入图片，多窗口下打开链接落到最前面的窗口
15. iPhone 和 iPad：设置里可以清理没被笔记用到的附件，笔记可以查看和恢复历史版本，iPad 可以开多个窗口同时看不同的笔记
16. iPhone 和 iPad：阅读时往下滚导航栏平滑收起不再闪烁，标题改为粗体，收起后也能从左边缘右滑返回，分享长图切换纸张和样式时立刻出图

---

1. Mac: Copying a single heading from a web page pastes just its words without hash marks or empty permalink URLs, and typing img or video at the start of a line and pressing Tab expands on that line
2. Mac: Settings groups related options into cards, names the cloud folder iCloud Drive as Finder does, and follows a Spanish system language out of the box
3. Mac: Double-clicking a note in Finder restores your saved preview mode, the Preview button lights up while you preview, and leaving the preview pauses any playing video or audio
4. Mac: Right-clicking the note list no longer draws a white frame around the row, scroll bars stay thin with a mouse attached, and editing an image link while uPic or Picsee uploads keeps the local picture
5. Mac: Exported PDFs carry heading bookmarks and page numbers, copying Chinese from them gives the right characters, and videos export to PNG and PDF as their poster or first frame
6. Mac: Clicking a /files/ attachment link in the preview opens the file, and MiaoYan PPT follows Presentation Font Size and scrolls any slide taller than the screen
7. Typing [[ opens a scrollable list of matching note titles, and renaming a note updates links to it across your library while keeping aliases, heading anchors and the open note's undo history
8. Note Info shows word, character and paragraph counts alongside reading time, and lists every backlink so a click or tap opens that note
9. Notes support ==highlight== marks and inline footnote previews, and task checkboxes can be ticked right in the Markdown source
10. Search filters notes by #tag and todo: items, and opening a match jumps straight to the first hit and highlights it
11. Pasted or inserted images can upload straight to an S3 or Cloudflare R2 bucket, with the secret key kept in your Keychain
12. Handoff lets you pick up the note you are reading or writing at the same place across Mac, iPhone and iPad, and on Mac a sync conflict or an edit just made on another device is first saved to version history
13. iPhone and iPad: Export notes to PDF and copy them as HTML, with iCloud notes downloaded for offline reading and attachments following on Wi-Fi or another unmetered network
14. iPhone and iPad: Align Markdown tables and hanging list indents in the editor, and on iPad use side-by-side Split View preview that follows your place as you write, drag images in from other apps, and open links in the frontmost window
15. iPhone and iPad: Clean up attachments no note uses from Settings, browse and restore earlier versions of a note, and on iPad open several windows to see different notes at once
16. iPhone and iPad: While you read, the bar slides away smoothly as you scroll and shows a bold title, swiping from the left edge still goes back once it is hidden, and Share as Image redraws at once when you change the paper or style
