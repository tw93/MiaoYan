MiaoYan and MacDown 3000 were the lightest of six Mac Markdown editors with an ordinary note, and Obsidian was the fastest by a wide margin with a 2 MB one. The other three were Typora, MarkText and Zettlr. Each launch was timed from the outside on the same MacBook Pro on December 25, 2026, five times per editor and file. I make MiaoYan, so the script and every single launch are published below, including the test it loses.

## Results with an ordinary note

The note is 12 KB: headings, prose, lists, tables and code. Ready means the text is on screen and the window has stopped changing. Times are medians with the lowest and highest of five launches in brackets.

| Editor | Window appears | Note ready |
| --- | ---: | ---: |
| [MiaoYan](https://github.com/tw93/MiaoYan) 4.17.0 | 0.52 s (0.52 to 0.60) | 0.77 s (0.75 to 0.82) |
| [MacDown 3000](https://github.com/schuyler/macdown3000) 3000.0.9 | 0.61 s (0.54 to 0.66) | 0.88 s (0.81 to 0.93) |
| [Obsidian](https://obsidian.md/) 1.16.2 | 0.57 s (0.55 to 0.71) | 1.00 s (0.97 to 1.14) |
| [Typora](https://typora.io/) 1.14.18 | 0.68 s (0.59 to 0.71) | 1.02 s (0.97 to 1.10) |
| [MarkText](https://github.com/marktext/marktext) 0.24.0 | 0.89 s (0.79 to 0.94) | 1.14 s (1.04 to 1.19) |
| [Zettlr](https://www.zettlr.com/) 4.11.1 | 1.38 s (1.33 to 1.91) | 1.67 s (1.63 to 2.23) |

Five of the six are ready within about 0.4 seconds of each other, which is hard to feel in daily use. Launch time alone is a weak reason to pick one of them over another.

## Memory and installed size

Memory was read about ten seconds after the same note had settled, and it covers the app plus every helper process it started. Installed size is the app bundle on disk, before any notes, caches or plugins.

| Editor | Memory | Installed size |
| --- | ---: | ---: |
| MacDown 3000 | 110 MB (109 to 111) | 24 MB |
| MiaoYan | 147 MB (147 to 148) | 44 MB |
| MarkText | 251 MB (251 to 252) | 450 MB |
| Obsidian | 260 MB (244 to 261) | 529 MB |
| Typora | 306 MB (304 to 307) | 51 MB |
| Zettlr | 439 MB (435 to 440) | 580 MB |

MarkText, Obsidian and Zettlr are built on Electron and carry their own copy of Chromium, which accounts for most of their size. Typora shows that a small download does not have to mean low memory use: it relies on the WebKit that comes with macOS, and the WebKit processes are part of its 306 MB. MiaoYan's figure also includes WebKit processes, which it starts for the preview even while the preview is closed. The MarkText and Zettlr copies were Apple silicon builds and the other four were universal, so those four carry Intel code as well.

## Opening a 2 MB Markdown file

The large file is 2 MB and 23,529 lines, far longer than most notes. This is closer to a book, a chat export or a log.

| Editor | File ready | Memory |
| --- | ---: | ---: |
| Obsidian | 1.05 s (0.98 to 1.41) | 295 MB (288 to 313) |
| MiaoYan | 3.48 s (3.39 to 3.57) | 223 MB (221 to 226) |
| MarkText | 9.22 s (9.02 to 9.43) | 1,989 MB (1,989 to 1,991) |
| MacDown 3000 | 10.36 s (10.25 to 10.83) | 1,563 MB (450 to 1,566) |

Obsidian takes about as long with this file as with a small note. MiaoYan needs more than three times as long, and its window stays empty until the text arrives, so if you often open files of this size, Obsidian is the better choice. MacDown 3000 shows the source earlier; its time is for the rendered preview beside it. One of its five launches settled at 450 MB and the other four at about 1,560 MB.

Two editors have no row:

- **Typora:** its window was still blank behind the trial notice when it stopped changing, so its time and memory say nothing about an open document. What it does once the notice is dismissed was not measured.
- **Zettlr:** in one trial launch, text appeared after about four seconds, but the app was still working when the 90-second limit ran out. It was left out of the five rounds.

## How the editors were measured

- **Machine:** MacBook Pro with M2 Pro and 32 GB of memory, macOS 26.7.3, built-in display.
- **Copies:** each app came from its official download, and its checksum matched the one Homebrew lists. Five passed Apple's notarization check. The MarkText build is not notarized, so macOS blocks it until you allow it yourself.
- **Order:** one uncounted launch per editor and file, then five rounds in shuffled order. These are warm launches; the first one after a restart will be slower.
- **Timing:** a small program starts the app with the file and records the screen at 60 frames per second. Ready is the first frame after which no later frame differs from the final one in more than 0.5% of the window.
- **Memory:** the sum of the physical footprint of the app, its children and the WebKit processes macOS started for it. Activity Monitor's Memory column is the same kind of figure, but it lists every process separately.

Some conditions were not equal, and they matter when two results are close:

- MiaoYan ran in its default view with the preview closed, while MacDown 3000 rendered a preview beside the source. The other four format the text in place.
- MiaoYan and Obsidian opened a folder holding only the test note. A library of thousands of notes would add work that is not in these numbers.
- Windows were 1200 by 800 points, except Zettlr, which kept opening at 1728 by 969, and MacDown 3000, which opened the large file at 1024 by 658.
- Typora ran as an unregistered trial with its notice over the page.
- A Windows virtual machine was running on the same Mac. Each launch waited until total processor use was below 12%.

Typing delay, scrolling, battery use and sync were not measured, and VS Code, Bear, iA Writer and Ulysses were not part of the test.

## Raw data and scripts

- [launches.csv](/assets/bench/2026-12-25/launches.csv) has one line per launch, and [launches.json](/assets/bench/2026-12-25/launches.json) adds the memory of each process. The five Typora launches with the large file are kept there and marked as excluded.
- [summary.csv](/assets/bench/2026-12-25/summary.csv) and [sizes.csv](/assets/bench/2026-12-25/sizes.csv) hold the figures in the tables.
- [edbench.swift](/assets/bench/2026-12-25/edbench.swift) times one launch, [bench.py](/assets/bench/2026-12-25/bench.py) runs the rounds, and [make-notes.py](/assets/bench/2026-12-25/make-notes.py) writes the two test notes, identical every time.

To check the installed size of an editor on your own Mac, use the same command as the table and multiply the kilobytes by 1.024 to get the same units:

```bash
du -sk /Applications/MiaoYan.app
```

To try the large file in an editor that is not listed, generate it and open it:

```bash
python3 make-notes.py notes
open -a Obsidian notes/large.md
```

Obsidian only opens files inside a vault, so open the `notes` folder as a vault first. Other editors take the file directly.

## What to choose from this

For everyday notes, choose by how you want to write, because the launch times are close. If memory is tight, MacDown 3000 and MiaoYan leave the most room. If you regularly open files of several megabytes, start with Obsidian. MiaoYan for Mac is free and MIT open source on [GitHub](https://github.com/tw93/MiaoYan) (`brew install --cask miaoyan`), and the [App Store](https://apps.apple.com/app/id6759252269) edition lets you read freely and try writing up to 5 notes before a one-time $12.99 USD (¥88 CNY) unlock for Mac, iPhone and iPad. For features, prices and sync, see [Choosing a Markdown editor for Mac](/blog/markdown-editor-for-mac/), and for licenses, see [Open-source Markdown editors for Mac](/blog/open-source-markdown-editor-mac/).

## FAQ

### Which Mac Markdown editor launched fastest with a normal note?

With the 12 KB note on M2 Pro, MiaoYan 4.17.0 was ready in a median of 0.77 s (window at 0.52 s), followed by MacDown 3000 at 0.88 s, Obsidian at 1.00 s, Typora at 1.02 s, MarkText at 1.14 s and Zettlr at 1.67 s.

### Which editor used the least memory and disk space?

MacDown 3000 used the least of both (110 MB memory, 24 MB on disk), followed by MiaoYan (147 MB memory, 44 MB on disk). The three Electron editors (MarkText, Obsidian and Zettlr) took 450 MB to 580 MB on disk and 251 MB to 439 MB in memory.

### Which editor handled a 2 MB Markdown file best?

Obsidian opened the 2 MB, 23,529-line file in 1.05 s using 295 MB of memory, roughly the same speed as a small note. MiaoYan took 3.48 s at 223 MB, MarkText took 9.22 s at 1,989 MB and MacDown 3000 took 10.36 s at 1,563 MB.

### Why did Typora use 306 MB of memory despite a 51 MB app bundle?

Typora renders inside macOS system WebKit helper processes. Its app bundle stays small because it does not ship Chromium, while the WebKit processes still count toward total physical memory when the document is open.

### How can I reproduce these measurements?

Download `make-notes.py`, `edbench.swift` and `bench.py` from `/assets/bench/2026-12-25/` linked above, generate the identical 12 KB and 2 MB test notes with `python3 make-notes.py notes`, and compare disk size with `du -sk /Applications/<App>.app`.
