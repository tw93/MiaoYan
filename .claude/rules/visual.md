---
paths:
  - "Resources/app.icon/**"
  - "Controllers/*Prefs*"
  - "Views/PrefsControls*"
  - "Helpers/Theme.swift"
  - "README*.md"
---

# 图标、设置窗口、确认框与 README 首图

维护者逐项定下的视觉决定, 2026-12-22 从 `AGENTS.md` 原文移来; 整体的视觉偏好仍在那里的“产品偏好”一节。

- **App 图标保持原插画 (维护者 2026-10-14)**: 底色按平台分 (维护者 2026-11-18 晚, 和 Kata `rules/icon.md` 的家族规则一致): Mac 是家族的 `#F7F2EC`, 在程序坞里和 Mole、Hina、Pake、Yado 同一个底 (同晚试过更黄的 `#F5EFE7` 和近白的 `#FBF9F6`, 在程序坞里并排比过, 留上午的 `#F7F2EC`); iPhone 和 iPad 是纯白 `#FFFFFF`, 暖白 `#F7F2EC` 装到手机上「有点过于黄」, 黄色少四成的 `#F5F2EF` 也嫌黄。一份 `.icon` 的底色不能按平台分, 所以是两份: 本仓库只有 Mac 的 `Resources/app.icon`, iPhone 和 iPad 的白底那份在 MiaoYan-Pro 的 `MiaoYanMobile/Resources/app.icon`; 此前 11-11 到 11-18 是 `#F3ECE2`, 当天上午是 `#F7F2EC`, 再浅的 `#F9F6F1` 读成没调准的白; 更早的近白 `#FEFEFE` 在网页白底上整块融掉, 系统里的图标有边缘和投影, 不会融掉; 同时试过把红雀降饱和两成、四成和改单色剪影, 都判定不如原色, 不再试)。`Resources/app.icon` 用 `Assets/43.png` 的完整红雀插画 (太阳、红雀、树枝、叶子)。同日试过两次简化都被否: 去掉太阳和叶子后尖冠孤零零戳在底色上「太尖」, 只放回太阳后像一顶「太阳帽」。原图里右上的太阳和右下的叶子互相配平, 拆掉一半就失衡。要再动图标, 在完整插画上一次只改一个属性 (底色、比例、玻璃), 并排渲染给维护者挑, 改前先读 `~/www/Kata/rules/icon.md`。
- **设置窗口分组白卡排布 (维护者 2026-10-15 定行结构，2026-11-30 升为分组白卡)**: 一个固定尺寸的普通窗口 (568pt 宽, 所有标签同一高度, 内容超出就在窗口内滚动), 标题栏居中三个标签 通用 · 编辑器 · 字体, 选中是白底 (深色 `#363531`); 不要侧栏, 不要半透明材质。底色走暖灰 (`Theme.Settings.background`), 每个分区用圆角白卡 (`PrefsSectionCardView`, 14pt 圆角 + 0.5pt 细描边) 承载, 卡片内行间用细线隔开, 不单列分区标题; 每一行左边是标题, 右边是控件, 控件只有小开关、胶囊下拉框、小按钮三种, 下拉和小按钮同一个灰底、常规字重, 不用品牌绿也不加粗; 每一行标题下都有一行说明, 写清这项设置管什么或有什么后果 (重启后生效、只作用于代码块), 有的行有说明有的没有反而让人看不懂 (维护者 2026-10-23 晚, 推翻同日上午「没有说明的行标题居中」的做法)。行标题用 `Theme.Ink.primary`, 浅色是产品站同款长石灰 `#363433`, `#141413` 在纸色上太黑。需要重启的设置在行内出「重启」按钮, 不弹窗。新增设置照这个行结构加, 标题和说明在五种语言下都要一行放得下 (`PrefsFitTests`)。实现在 `Controllers/*PrefsViewController.swift` 和 `Views/PrefsControls.swift`, 颜色在 `Theme.Settings`。
- **确认框 (维护者 2026-10-23)**: `MiaoYanAlert.style` 把弹窗放到纸色上: macOS 26 弹窗底下是一层 `NSGlassView` 玻璃, 透出后面窗口显得灰, `backgroundColor` 会被系统重置, 所以在内容层铺 `Theme.paper` 并按玻璃的 `cornerRadius` (26) 走连续圆角, 旧系统没有玻璃就不动; 标题改成 `Theme.Ink.primary`。图标是 `alertIcon`, 只有红雀插画本身, 直接放在纸色上: 不用带底板和阴影的 App 图标, 圆盘包裹 (照 Mole 试过纸色和沙色) 也被维护者否了, 弹窗铺了纸色后裸鸟更好看。按钮保持系统默认样式: macOS 26 的弹窗按钮不接受 `bezelColor`, 系统的 `hasDestructiveAction` 红色按钮试过, 维护者嫌太吓人, 东西进的是废纸篓能恢复, 不要再提。
- **README 首屏图按语言分开是有意的**: `README_CN.md` 和 `README_TW.md` 用中文界面, 其余语言用英文界面, 审查和改稿时不要统一成一张 (维护者 2026-10-10)。2026-11-06 起首屏是一张 Mac、iPad、iPhone 拼图 (`readme-zh.webp` / `readme-en.webp`, 设备换了细边框, 铺 Mac 壁纸模糊出的底, 维护者从深色 Mac、预览模式、壁纸底三个方案里选了壁纸底), 不再是 11 到 16 MB 的 GIF; 它和分栏截图都放在官网 `vercel` 分支的 `assets/shots/`, README 用 `https://miaoyan.app/assets/shots/` 引用, 官网截图重拍后在 `vercel` 分支跑 `python3 -I scripts/build-readme-shot.py`, 从同一组 `{lang}-edit-2400` / `-ipad` / `-iphone` 重新拼, 再把 README 里两张图地址的 `?v=` 改成当天日期, GitHub 的图片代理按完整 URL 缓存, 官网又给图片一天缓存加七天过期可用, 不改地址 README 会一直显示旧图。
