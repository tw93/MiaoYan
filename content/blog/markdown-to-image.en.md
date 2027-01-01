To turn a Markdown note into one long image on a Mac, the shortest route is an app that renders the preview and saves it as a PNG. In MiaoYan, select the note and choose File > Export > Image, and a PNG of the whole rendered note lands in Downloads. Without such an app you can render the Markdown to HTML and take a full-page screenshot in a browser, which works but leaves you to pick the width and the height yourself. Whichever route you take, decide the width first, because a phone screen is where most long images are read.

## Export a note as an image in MiaoYan

Select the note in the list, then choose File > Export, which opens the Export submenu beside the selected row with HTML, Image, PDF, Word and MiaoYan PPT PDF. The Chinese interface calls the item 图片 under 导出 (while Share as Image on iPhone and iPad makes 1080px long images and 3:4 paged cards across nine paper palettes). With the note list focused and slide mode off, `Control + Shift + I` exports the full preview PNG. With no row selected, nothing is exported.

Since V4.19.0, MiaoYan renders PNG exports offscreen in tiled 2x Retina strips without flashing the preview pane or hitting macOS Metal's 16,384-pixel texture cap, so very long notes stay sharp from top to bottom. A toast shows `Exporting...` with a percentage, then `Saved to Downloads` (已导出到下载文件夹 in Chinese) or `Export failed`. The file is `Note title.png`; if that name is already in Downloads, the time is added to the name as `_yyyy-MM-dd_HH-mm-ss`. If the write to Downloads fails, as it can in a sandboxed build, a save panel opens instead. The shortcut and file naming are the same as for PDF, which [Markdown to PDF on Mac](/blog/markdown-to-pdf-mac/) walks through.

## What ends up in the PNG

The image is a snapshot of the live preview, drawn at double scale. The note's title is inserted as an `h1` above the content, with a thin rule under it, unless the note already opens with a level-one `#` heading, which then serves as the title. Before V4.10.0 the title was added every time, so a note starting with its own heading showed it twice. The table of contents and the heading anchors are hidden. Tables are set to the width of the column instead of scrolling sideways, so a wide table is squeezed into equal columns, as it is in a PDF.

The height is the full height of the rendered note. There is one image, not pages, and the export code sets no height limit of its own. For a very long note, open the PNG and check that the bottom is there.

The width is the width of the preview pane. The snapshot is drawn at twice the pane's width in points, and on a Retina display each point becomes two pixels, so a pane 800 points wide gives a PNG 3200 pixels wide, and the height is scaled the same way. Inside the pane, the text column is capped by Settings > Editor > Preview Width, which offers 600px, 800px, 1000px, 1200px, 1400px and Full Width, with 1000px as the default. The column is left-aligned, so in a pane wider than the column the extra space shows up as empty background on the right. For an image meant for a phone, narrow the pane by dragging the divider or choose 600px, then export and check the right edge.

Colors follow the app. In light mode the page is white with `#262626` text, and in dark mode it is `#1E1D1B` with `#D6D1C6` text. PDF export forces the light page; image export does not.

## Does it wait for diagrams and images

Yes for images, Mermaid and Markmap. Before the snapshot, the export loads every lazy image and checks that all images have finished loading and that no Mermaid block lacks `data-processed` and no Markmap block lacks its shown or failed marker. It checks up to five times, half a second apart, and after about two and a half seconds it exports anyway, so an image on a slow network or a heavy diagram can still be missing from the PNG. PlantUML diagrams are images fetched from plantuml.com, so they count as images and need a network connection. Overall the export gives up after 30 seconds and reports `Export failed`.

The readiness check does not mention math. KaTeX is loaded with the preview page, so formulas are normally drawn by then, but a formula-heavy note is worth a quick look in the result. The three diagram types are separated in [Mermaid diagrams in Markdown](/blog/mermaid-diagrams-in-markdown/).

## Other ways to get a long image

### Share as Image on iPhone and iPad

Since 4.11.0 the iPhone and iPad app makes the image itself. Choose Share as Image from a note's menu, or from the menu that appears when you select a passage, then pick a paper and a font and either Long Image or Cards, which splits the note into 3:4 cards. The page is laid out 360 points wide and captured at three times that, so the image is 1080 pixels wide on every device, and the preview you see is the file you save or share.

### Browser Markdown to image

If you are not at your Mac or only have a snippet on the clipboard, open MiaoYan's browser [Markdown to image tool](/tools/markdown-to-image/). It renders Markdown, KaTeX math and Mermaid diagrams locally in your browser and downloads a clean PNG at either phone width (375px at 3x) or desktop width (840px at 2x), with a button to save the source note into MiaoYan afterward.

### A browser full-page screenshot

Export the note to HTML, open it in Chrome, and use DevTools device mode. Open DevTools, click Toggle device toolbar, then in the More options menu choose Capture a full size screenshot. [Chrome's documentation](https://developer.chrome.com/docs/devtools/device-mode#screenshot) lists it next to Capture screenshot, which saves only the visible viewport. The width is whatever device width you set in the toolbar, which makes this route good for a phone-shaped image.

The catch is scripts in the HTML. While V4.19.0 inlines the core reading CSS and local images for offline viewing, MiaoYan's HTML export still loads Mermaid, KaTeX and highlight.js scripts from a CDN, so diagram-heavy pages need a network while you capture them; details are in [Markdown to HTML](/blog/markdown-to-html/).

### Pandoc, then the same screenshot

Pandoc can build a page that needs no network:

```bash
pandoc -s --embed-resources --css=style.css note.md -o note.html
```

In [Pandoc's manual](https://pandoc.org/MANUAL.html#option--embed-resources), `-s` produces a complete document rather than a fragment, `--embed-resources` puts scripts, stylesheets and images into the file as `data:` URIs, and `--css` links a style sheet and should be used with `-s`. Open `note.html` in Chrome and take the full-size screenshot from device mode as above. Chrome's headless mode can run the browser from a script, but its current documentation describes only the `--headless` switch and no screenshot option, so for a one-off image the DevTools route is the documented one.

## Tips for an image people read on a phone

Width matters more than anything else. A column that is comfortable on a desktop becomes tiny type once a chat app scales it to the phone's width, so narrow the preview before exporting. A long line of text, a wide table or a wide code block is where it goes wrong first.

Light or dark is a choice about where it will be posted. A white page is the safe default for chats and posts, since it looks the same in either theme of the receiving app. Because image export follows the app's appearance, set Settings > General > Appearance to Light first if the note will go into a bright feed.

Chat and social apps can recompress an image, or cut off the part below a certain height, when it is very long. The behavior differs by app and changes, so send the image to yourself or a test chat first. If the bottom is cut or the text is soft, split the note into two notes and export each, or share a PDF instead.

## FAQ

### Is the PNG sharp enough to zoom in?

It is drawn at twice the pane's width in points, which is four pixels per point on a Retina display, so text stays crisp when zoomed, within whatever the receiving app does to it afterwards.

### Where does the file go?

To the Downloads folder, named after the note title.

### Can I export only part of a note?

On iPhone and iPad, select any passage in the note and choose Share as Image to export just that selection as a long image or 3:4 cards. On Mac, File > Export > Image takes the whole note, so paste the passage into the browser [Markdown to image tool](/tools/markdown-to-image/) or a temporary note first.

### Image or PDF for sharing?

An image is easier to post and to read on a phone. A PDF has pages and a selectable text layer, and it is the better choice for printing, as in [Markdown to PDF on Mac](/blog/markdown-to-pdf-mac/).
