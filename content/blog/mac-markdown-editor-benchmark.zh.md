六款 Mac 上的 Markdown 编辑器放在一起测，打开一篇普通笔记，妙言和 MacDown 3000 启动最快、占内存最少，换成 2 MB 的大文件，Obsidian 比其他几款快出一大截，另外三款是 Typora、MarkText 和 Zettlr。测试日期是 2026 年 12 月 25 日，用的是同一台 MacBook Pro，每款编辑器每个文件各启动五次，从外部计时。妙言是我做的，所以脚本和每一次启动的数据都放在文末，它输掉的那一项也照样写出来。

## 打开一篇普通笔记要多久

这篇笔记 12 KB，里面有标题、正文、列表、表格和代码。表里的可用时间，指的是文字已经显示出来、窗口也不再变化的那一刻，数字取五次的中位数，括号里是最小值和最大值。

| 编辑器 | 窗口出现 | 笔记可用 |
| --- | ---: | ---: |
| [妙言](https://github.com/tw93/MiaoYan) 4.17.0 | 0.52 秒 (0.52 到 0.60) | 0.77 秒 (0.75 到 0.82) |
| [MacDown 3000](https://github.com/schuyler/macdown3000) 3000.0.9 | 0.61 秒 (0.54 到 0.66) | 0.88 秒 (0.81 到 0.93) |
| [Obsidian](https://obsidian.md/) 1.16.2 | 0.57 秒 (0.55 到 0.71) | 1.00 秒 (0.97 到 1.14) |
| [Typora](https://typora.io/) 1.14.18 | 0.68 秒 (0.59 到 0.71) | 1.02 秒 (0.97 到 1.10) |
| [MarkText](https://github.com/marktext/marktext) 0.24.0 | 0.89 秒 (0.79 到 0.94) | 1.14 秒 (1.04 到 1.19) |
| [Zettlr](https://www.zettlr.com/) 4.11.1 | 1.38 秒 (1.33 到 1.91) | 1.67 秒 (1.63 到 2.23) |

前五款之间只差 0.4 秒左右，平时用很难感觉出来，所以光凭启动速度在它们里面挑，意义其实不大。

## 内存和安装体积差多少

内存是同一篇笔记打开、画面停下来大约十秒之后读的，应用本身和它带起来的辅助进程都算在内，安装体积是应用包在磁盘上的大小，不含笔记、缓存和插件。

| 编辑器 | 内存 | 安装体积 |
| --- | ---: | ---: |
| MacDown 3000 | 110 MB (109 到 111) | 24 MB |
| 妙言 | 147 MB (147 到 148) | 44 MB |
| MarkText | 251 MB (251 到 252) | 450 MB |
| Obsidian | 260 MB (244 到 261) | 529 MB |
| Typora | 306 MB (304 到 307) | 51 MB |
| Zettlr | 439 MB (435 到 440) | 580 MB |

MarkText、Obsidian 和 Zettlr 都基于 Electron，应用里各带了一份 Chromium，体积大多花在这上面。Typora 说明安装包小不等于内存少，它用的是 macOS 自带的 WebKit，这些 WebKit 进程也算在 306 MB 里面，妙言同样会为预览启动 WebKit 进程，预览没打开时也在，所以也一起算了进去。另外 MarkText 和 Zettlr 装的是 Apple 芯片版，其余四款是通用版，体积里还多带了一份 Intel 的代码。

## 打开 2 MB 的大文件会怎样

大文件有 2 MB、23,529 行，比绝大多数笔记都长，差不多是一本书、一份聊天记录导出或者一份日志的量。

| 编辑器 | 文件可用 | 内存 |
| --- | ---: | ---: |
| Obsidian | 1.05 秒 (0.98 到 1.41) | 295 MB (288 到 313) |
| 妙言 | 3.48 秒 (3.39 到 3.57) | 223 MB (221 到 226) |
| MarkText | 9.22 秒 (9.02 到 9.43) | 1,989 MB (1,989 到 1,991) |
| MacDown 3000 | 10.36 秒 (10.25 到 10.83) | 1,563 MB (450 到 1,566) |

Obsidian 开这个文件和开小笔记用的时间差不多，妙言要三倍多，而且文字出来之前窗口一直是空的，经常要开这么大的文件，选 Obsidian 更合适。MacDown 3000 的源码其实更早就显示出来了，表里算的是旁边的预览渲染完的时间，它五次里有一次内存停在 450 MB，另外四次都在 1,560 MB 左右。

有两款没有列进这张表：

- **Typora：** 窗口不再变化的时候，试用提示后面的页面还是空白，测到的时间和内存说明不了文件打开的情况，关掉提示之后表现如何没有测。
- **Zettlr：** 试跑那一次大约四秒能看到文字，但到了 90 秒的上限它还在忙，所以没有放进五轮测试。

## 这些数字是怎么测出来的

- **机器：** MacBook Pro，M2 Pro 芯片，32 GB 内存，macOS 26.7.3，用自带的屏幕。
- **安装包：** 都从官方渠道下载，校验值和 Homebrew 登记的一致，其中五款通过了苹果的公证检查，MarkText 这个版本没有公证，macOS 会先拦住，要自己放行才能打开。
- **顺序：** 每款编辑器每个文件先启动一次不计数，再打乱顺序跑五轮，所以测的都是热启动，电脑重启后的第一次会更慢。
- **计时：** 用一个小程序带着文件启动应用，同时以每秒 60 帧录下屏幕，从某一帧开始，后面每一帧和最终画面的差别都不超过窗口的 0.5%，这一帧就算可用。
- **内存：** 把应用、它的子进程和 macOS 替它启动的 WebKit 进程的物理内存占用加在一起，和活动监视器里内存那一列是同一类数字，只是活动监视器会把每个进程分开列。

有些条件没办法完全一样，两款数字接近的时候要把这些算进去：

- 妙言用的是默认界面，没有打开预览，MacDown 3000 则在源码旁边同时渲染预览，另外四款是在原地显示格式。
- 妙言和 Obsidian 打开的文件夹里只有这一篇测试笔记，笔记库里有几千篇的话会多出一些工作，这里没有算。
- 窗口统一是 1200 乘 800 点，例外有两个，Zettlr 每次都按 1728 乘 969 打开，MacDown 3000 打开大文件时是 1024 乘 658。
- Typora 是没有激活的试用状态，页面上一直盖着试用提示。
- 同一台 Mac 上还开着一个 Windows 虚拟机，每次启动前都会等到整机处理器占用低于 12%。

打字延迟、滚动、耗电和同步都没有测，VS Code、Bear、iA Writer 和 Ulysses 也不在这次测试里。

## 原始数据和脚本在哪

- [launches.csv](/assets/bench/2026-12-25/launches.csv) 一行是一次启动，[launches.json](/assets/bench/2026-12-25/launches.json) 里多了每个进程的内存，Typora 打开大文件的那五次也留在里面，标成了排除。
- [summary.csv](/assets/bench/2026-12-25/summary.csv) 和 [sizes.csv](/assets/bench/2026-12-25/sizes.csv) 是上面几张表用到的数字。
- [edbench.swift](/assets/bench/2026-12-25/edbench.swift) 给一次启动计时，[bench.py](/assets/bench/2026-12-25/bench.py) 负责跑完各轮，[make-notes.py](/assets/bench/2026-12-25/make-notes.py) 生成那两篇测试笔记，每次生成的内容完全一样。

想看自己电脑上某款编辑器的安装体积，用的是同一条命令，出来的千字节数乘以 1.024 就和表里的单位一致：

```bash
du -sk /Applications/MiaoYan.app
```

想拿这个大文件试试表里没有的编辑器，先生成再打开：

```bash
python3 make-notes.py notes
open -a Obsidian notes/large.md
```

Obsidian 只能打开仓库里的文件，要先把 `notes` 文件夹作为仓库打开，其他编辑器直接打开文件就行。

## 看完这些数字该选哪个

平时写笔记，几款的启动时间差不多，按自己喜欢的写法选就好，内存比较紧张的话，MacDown 3000 和妙言占得最少，经常要开几 MB 的大文件，先试 Obsidian。妙言 Mac 版在 [GitHub](https://github.com/tw93/MiaoYan) 与 `brew install --cask miaoyan` 免费开源，[App Store](https://apps.apple.com/app/id6759252269) 版支持免费阅读并试写 5 篇，¥88（$12.99）一次买断通用 Mac、iPhone 与 iPad。功能、价格和同步的比较见 [Mac 上怎么选 Markdown 编辑器](/zh/blog/markdown-editor-for-mac/)，开源协议和各自适合谁见 [Mac 开源 Markdown 编辑器](/zh/blog/open-source-markdown-editor-mac/)。

## 常见问题

### 打开普通笔记时，哪款 Mac Markdown 编辑器最快？

在 M2 Pro 测试机上打开 12 KB 笔记，妙言 4.17.0 中位数 0.77 秒可用（窗口 0.52 秒出现），其后依次是 MacDown 3000（0.88 秒）、Obsidian（1.00 秒）、Typora（1.02 秒）、MarkText（1.14 秒）和 Zettlr（1.67 秒）。

### 哪款占内存和磁盘空间最少？

MacDown 3000 两项都最低（110 MB 内存、24 MB 安装体积），其次是妙言（147 MB 内存、44 MB 安装体积）。三款 Electron 编辑器（MarkText、Obsidian、Zettlr）安装体积在 450 MB 到 580 MB 之间，内存占用在 251 MB 到 439 MB 之间。

### 打开 2 MB 的超大 Markdown 文件谁表现最好？

Obsidian 打开 2 MB、23,529 行的文件只用了 1.05 秒、内存 295 MB，几乎和小笔记一样快。妙言用时 3.48 秒、内存 223 MB，MarkText 用时 9.22 秒、内存 1,989 MB，MacDown 3000 用时 10.36 秒、内存 1,563 MB。

### 为什么 Typora 安装包只有 51 MB，内存却占了 306 MB？

Typora 使用 macOS 自带的 WebKit 渲染文档，不用自带 Chromium 所以安装包很小，但打开文档时系统启动的 WebKit 辅助进程同样占用物理内存，合并统计后就是 306 MB。

### 我怎么在自己电脑上复现这组测试？

下载上文 `/assets/bench/2026-12-25/` 目录里的 `make-notes.py`、`edbench.swift` 和 `bench.py`，运行 `python3 make-notes.py notes` 生成完全相同的 12 KB 和 2 MB 测试文件，再用 `du -sk /Applications/<应用名>.app` 核对安装体积。
