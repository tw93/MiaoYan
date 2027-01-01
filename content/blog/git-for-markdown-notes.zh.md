想要永久留住笔记的每一次大改记录、按词对比长段落删改、拉分支重写大纲，再加一份不怕丢电脑的异地加密备份，直接在本地纯文本 Markdown 文件夹里建一个 Git 仓库就够了。每篇笔记本来就是 UTF-8 纯文本，`git log -S`、`git diff --word-diff` 和分支切换开箱即用，不依赖任何专有插件或数据库。唯一不能踩的红线是别把 `.git` 目录直接建在 iCloud 云盘、Dropbox 或坚果云的同步文件夹里，[网盘按单文件异步搬运的机制](https://git-scm.com/docs/gitfaq#sync-working-tree)迟早会把正在写入的 `.git/objects` 和 `.git/index` 搞坏。

## 给 Markdown 笔记库接上 Git 能多出什么能力

网盘同步只管把最新状态复制到所有设备，连误删文件也会原样同步过去；Git 管的是整棵目录树在时间轴上的快照：

**追回几年前删掉的一段话**，哪怕某篇笔记改过名或者某段内容半年前就被整段删光，跑一行 `git log -S "关键词" -p` 就能顺着历史提交把当年加上或删掉这句话的那次改动精确翻出来；查单篇改名文件的完整前世今生可以加 `git log --follow 路径/笔记.md`。

**按词而不是按整行看散文修改**，Markdown 里的自然段常常是一整行软换行长句，默认 `git diff` 只要改了一个标点就会把整段标成一红一绿，根本看不出改了哪几个字；加上 `--word-diff`（或 `--color-words`）就能[在行内直接标出增删的词句](https://git-scm.com/docs/git-diff#Documentation/git-diff.txt---word-diffmode)：

```bash
git diff --word-diff HEAD~1 -- "项目复盘.md"
```

**拉分支放心大改结构**，大刀阔斧删减长文或者重排整个目录前，跑一句 `git switch -c draft-v2` 切出新分支随便折腾，随时能和 `main` 对照或回退。

**真正脱离单机的异地备份**，把仓库推到 GitHub、GitLab、Codeberg 的私有库或者自己搭的 Gitea 上，哪怕电脑进水或本地目录被脚本误清空，一行 `git clone` 就能连历史版本一起恢复。

## 为什么千万别把 .git 直接放进云盘同步目录

很多人第一次折腾笔记版本管理时，最容易图省事直接在 `iCloud 云盘/MiaoYan` 或 `~/Dropbox/Notes` 里敲 `git init`，想在手机上继续走云盘同步、在 Mac 上顺便提交 Git。这套组合跑不了多久，终端里就会蹦出 `fatal: bad object HEAD` 或索引损坏报错。

症结在 Git 写底层数据库的顺序上。每一次执行 `git commit` 或 `git pull --rebase` 都不是改单个文件，而是先往 `.git/objects/` 里写压缩对象，再用 `.git/index.lock` 锁住并重写暂存区索引，最后更新 `.git/refs/heads/` 和 `.git/HEAD` 里的分支指针。网盘客户端只盯着单个文件的修改时间异步上传下载，完全不懂多文件事务，马上就会撞上三类事故：

**部分文件抢跑同步**，第一台电脑刚提交完，网盘可能先把短短一行的 `.git/refs/heads/main` 传到了第二台 Mac，而 `.git/objects/` 里对应的新对象还没传完，分支指针直接指向一个不存在的哈希值。

**系统自动清理本地副本**，macOS 开启“优化 Mac 储存空间”后，iCloud 云盘会把很久没直接打开过的 `.git/objects/` 松散对象卸载成 `.icloud` 占位文件，Git 命令直接按本地路径读取时就会当场报对象丢失。

**内部元数据生成冲突副本**，两台设备先后唤醒时，Dropbox 或 iCloud 很容易在内部目录造出 `.git/index (conflicted copy)` 或 `.git/HEAD 2`，整个仓库状态当场分裂。

稳妥的原则是一个目录只认一个管家。如果平时只在电脑上写（或手机端专门用 Working Copy 这类原生 Git 客户端读写），就把笔记库放在纯本地的 `~/Documents/Notes` 直接建库；如果你在 Mac、iPhone 和 iPad 上都用妙言打开同一个 `iCloud 云盘` 目录，就让云盘目录保持干净不放 `.git`，在本地另建一个备份仓库，提交前用 `rsync` 单向同步过去：

```bash
rsync -a --delete \
  --exclude='.git/' \
  --exclude='.DS_Store' \
  --exclude='.miaoyan-conflicts/' \
  "$HOME/Library/Mobile Documents/iCloud~com~tw93~miaoyan/Documents/" \
  "$HOME/Backups/NotesGit/"
```

跑之前先在访达或终端里确认你自己的 iCloud 笔记路径（App Store 版默认走妙言自己的 iCloud 容器目录，手动建在云盘根目录的文件夹则在 `com~apple~CloudDocs` 下）。多设备网盘同步的细节见 [跨设备同步 Markdown 笔记的几种做法](/zh/blog/sync-markdown-notes-across-devices/)。

## 中文文件名乱码修复与妙言专属 .gitignore

在本地文件夹初始化仓库后，顺手把下面三项配置设好，能避开日常写中文笔记百分之九十的别扭体验：

```bash
cd ~/Documents/Notes
git init
git config core.quotepath false
git config pull.rebase true
git config rebase.autoStash true
```

**`core.quotepath false` 解决中文路径[八进制转义](https://git-scm.com/docs/git-config#Documentation/git-config.txt-corequotePath)**，Git 默认把该项设为 `true`，遇到 `0x80` 以上的非 ASCII 字节就会用双引号包起来打成八进制，`git status` 里的 `读书笔记.md` 会变成一长串天书一样的 `"\350\257\273\344\271\246\347\254\224\350\256\260.md"`；关掉之后，中英文与日韩文标题都会原样正常显示。

**`pull.rebase true` 配合 `rebase.autoStash true` 省去手动暂存**，两台电脑来回拉取时，哪怕当前笔记改了两句还没提交，拉取时 Git 也会自动先把工作区改动存进临时栈、把远端提交线性垫到底下，再把你刚写的字放回来，不会留下一堆毫无意义的合并提交。

接着在笔记库根目录放一份贴合妙言目录结构的 `.gitignore`：

```gitignore
.DS_Store
.miaoyan-conflicts/
Trash/
```

这三行分别对应磁盘上的真实目录：`.DS_Store` 是访达自动生成的窗口视图残留；`.miaoyan-conflicts/` 是外部修改覆盖正在编辑的笔记时，妙言在笔记库根目录生成的隐藏冲突备份文件夹（默认保留最近 100 份及 30 天内的记录）；`Trash/` 则是妙言在笔记库内建的废纸篓目录，忽略它可以避免把删掉的废稿也提交进历史，如果你连废纸篓里的阶段稿也想一并入库，把 `Trash/` 那行删掉即可。

另外要留心 `i/` 和 `files/` 里的二进制体积。妙言默认把粘贴的图片放进同级 `i/` 目录，拖入的视频和 PDF 放进 `files/` 目录。纯 Markdown 文字写上十年也就几兆，但往 `files/` 里塞几十段高清录屏，哪怕以后删掉文件，`.git/objects/pack` 也会永远背着那几百兆历史包袱。提交前可以先跑一次妙言菜单里的“清理未使用的附件”，大体积公开发布配图直接走妙言内置的 S3 或 Cloudflare R2 上传（密钥存在系统钥匙串里），或者把 `*.mov`、`*.mp4` 交给 Git LFS 管理。

## 一份按需运行的同步提交脚本

不要用定时任务每分钟自动跑一次 `git commit`。一分钟一提交会把写了一半的残句切成几千条碎记录，还容易在保存瞬间撞上锁文件。更顺手的做法是在写完一节后手动敲一下别名命令（也可以配合 [在终端里使用 Markdown 笔记：miao 命令行](/zh/blog/markdown-notes-from-terminal/) 里的脚本一起用）：

```bash
#!/usr/bin/env bash
set -euo pipefail

cd "${HOME}/Documents/Notes"

if git remote get-url origin >/dev/null 2>&1; then
  git pull --rebase --autostash --quiet origin main
fi

git add -A
if git diff --cached --quiet; then
  exit 0
fi

changed=$(git diff --cached --numstat | wc -l | tr -d ' ')
git commit -m "notes: $(date '+%Y-%m-%d %H:%M') (${changed} files)" --quiet

if git remote get-url origin >/dev/null 2>&1; then
  git push --quiet origin main
fi
```

脚本会先拉取远端更新，再用 `git diff --cached --quiet` 检查有没有实质改动，没改过任何文件就直接静默退出，有改动才统计变动文件数生成带时间戳的提交并推送到远端。

## 妙言自带版本历史和 Git 各自管哪一段

接上 Git 以后，妙言自带的“版本历史”（`⇧⌘H`）依然大有用处，因为两边负责的时间尺度完全互补。

你边想边删改草稿的那一两个小时里，根本顾不上手敲 `git commit`。妙言会在后台按约五分钟一次的编辑间隔以及每次切换笔记的时机，自动在 `~/Library/Application Support/com.tw93.miaoyan/Versions/` 下为单篇笔记保留最多 20 个快照（从 V4.12.0 起整个资料库快照总量控制在 200 MB 以内），列表里直接标出 `+N -M` 增删行数，点开后新增行标绿、改写行标黄。由于快照存在应用支持目录而不是笔记文件夹里，它半点不会弄脏 `git status`，刚删错一段话按 `⇧⌘H` 秒级就能找回来；完整机制见 [Markdown 笔记的版本历史怎么用](/zh/blog/markdown-note-version-history/)。

等一篇文章定稿或一周复盘结束，再跑一次 Git 提交，把超过 20 版以外的长期里程碑、`i/` 目录下的配图以及异地容灾备份稳稳落盘。而且当你在终端执行 `git switch` 切分支或 `git pull` 拉下新文件时，妙言的文件监听会立刻刷新侧栏与笔记列表，不需要重启应用。如果手边没有终端、想快速比对两份文稿的逐字差异，可以直接贴进网页端 [Markdown 文本对比](/zh/tools/markdown-diff/)。

妙言可在 [App Store](https://apps.apple.com/app/id6759252269) 一次购买同时用于 Mac、iPhone 和 iPad，Mac 版源码在 [GitHub](https://github.com/tw93/MiaoYan) 开源。

## 常见问题

### 已经放在 iCloud 云盘里的 Git 仓库报错损坏了怎么救？

先把整个文件夹复制到本地目录（比如 `~/Documents/NotesRecovery`）脱离网盘同步，确认所有带云朵图标的占位文件都已完整下载，再跑 `git fsck --full` 检查。如果 `.git/objects` 已经缺块且之前推过远端，最干净的办法是在非网盘目录重新 `git clone` 一份，再把本地最新的 `.md` 正文拷过去提交。

### 为什么 `git diff` 看中文长段落总是整段变红变绿？

Git 默认按换行符切分对比单元，一段两百字没硬换行的 Markdown 在它眼里就是同一行。查看改动时加上 `git diff --word-diff` 或 `git log -p --word-diff`，就会只标出真正改动的那几个词。

### `.git` 文件夹会出现在妙言左侧的文件夹栏里吗？

不会。妙言扫描笔记库时默认跳过所有以英文句点 `.` 开头的隐藏目录，`.git/`、`.github/` 和 `.miaoyan-conflicts/` 都不会出现在侧边栏里。

### `i/` 目录里的本地图片该不该一起提交进 Git？

普通截图和流程图直接一起提交最好，换电脑克隆仓库后图文链接完全自包含不会断。只有几十上百兆的视频附件或大量未压缩原图，才需要挂 Git LFS 或改走 S3、R2 图床。
