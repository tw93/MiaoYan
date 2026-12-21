# V4.16.0 Lagiacrus 🌊

1. 新增 Word（.docx）导出，完整保留标题层级、表格、代码块、公式、提示块与本地及网络图片，并针对 WPS 与 macOS 预览优化字体和图片方向
2. 一级文件夹支持在 Mac、iPhone 和 iPad 上直接拖拽调整顺序并通过 iCloud 自动同步，默认文件夹与标题排序改为自然数字顺序（1、2、10）
3. Mac：文件菜单支持直接导入 Notion、Roam Research 和 Logseq 的 .zip 导出包，自动整理图片附件与中文文件名；按标题排序时新建或改名笔记立即重排到位，不再需要重启
4. Mac：优化「已移到废纸篓 / 撤销」提示条的不透明底色、光标与按钮交互；修复外观跟随系统偶发卡深色、跨文件夹双向链接跳转落点偏差，并在设置与关于里加入手机同步扫码引导
5. iPhone 和 iPad：优化展开态 iPhone Duo 双栏布局与编辑时自动收起侧栏，搜索栏固定不遮挡列表并支持下滑收键盘；卡片与按钮加入轻柔的按下即响应反馈，修复 iOS 26 / iPadOS 26 键盘工具栏透字问题
6. 修复 App Store 首次安装后设置页偶发误显示「完全解锁」或在重启时闪烁的问题，老付费用户继续保持直接解锁

---

1. Export notes to Word (.docx) with headings, tables, code blocks, math, callout alerts, and local or remote images, tuned for WPS and macOS Quick Look
2. Drag top-level folders directly on Mac, iPhone, and iPad to reorder them with automatic iCloud sync, and sort folders and titles in natural numeric order (1, 2, 10)
3. Mac: Import Notion, Roam Research, and Logseq .zip archives from File > Import with attachments preserved; creating or renaming a note under Title sort now moves it into place immediately without restarting
4. Mac: Refined the Moved to Trash / Undo toast with an opaque pill, proper pointer cursors, and a clearer Undo action; fixed Follow System appearance drift and cross-folder wikilink landing, and added a QR sync guide for iPhone and iPad
5. iPhone and iPad: Refined unfolded iPhone Duo two-column ergonomics with automatic editor focus and anchored search; added subtle pointer-down feedback across cards and controls, interactive keyboard dismissal in Search, and an opaque paper backdrop for the iOS 26 / iPadOS 26 insert bar
6. Fixed a fresh App Store install issue where Settings could briefly show Unlocked before StoreKit confirmed ownership; existing paid buyers stay permanently unlocked
