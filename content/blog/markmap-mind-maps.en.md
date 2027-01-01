Markmap turns any Markdown outline (`#` headings and nested lists) into an interactive SVG mind map. Put the outline inside a fenced `markmap` code block, or paste it straight into the free browser [Markmap editor](/tools/markmap-editor/) to preview it live, fold branches, and export PNG or SVG without installing anything. In MiaoYan on Mac, the Markmap library is bundled inside the app, so mind maps render offline and your outline never leaves your computer. The trade-off inside MiaoYan's static note preview is control: colors, spacing and starting expansion are fixed, clicks do not fold nodes, and upstream front matter options are ignored, so use the interactive [Markmap editor](/tools/markmap-editor/) whenever you want folding or a standalone diagram image.

## What Markmap does

[Markmap's documentation](https://markmap.js.org/docs/introduction) says it turns Markdown into an interactive mind map: it parses Markdown, extracts the hierarchy, and renders an interactive map. A heading level or list indent decides which node is the parent of which. Because the input is an ordinary outline, you can write the structure as notes first and see it as a map second, and the note still reads as text in any editor.

## Syntax

````markdown
```markmap
# Release plan
## Design
- Wireframes
- Icon set
## Build
- Editor
  - Tabs
  - Search
- Preview
## Ship
- Notarize
- Update the appcast
```
````

The first `#` heading becomes the root, `##` headings are its branches, and list items hang below the nearest heading. Lists nest by indentation, two spaces per level is the convention used here. You can mix levels: a list under a `##` heading is one level deeper than the heading.

You do not have to type the fence. In MiaoYan, type `/markmap` and press `Tab`, or open the Quick Input submenu in the Format menu and pick "/markmap - Mind Map". It inserts a small template with a root, two branches and three items, with the root title selected; the placeholder text follows MiaoYan's interface language.

## How it works in MiaoYan

A fenced block with a language tag reaches the page as a code element with the class `language-markmap`. After the preview loads, a script (`diagram-handler.js`) finds those elements and hands each one to the bundled Markmap loader (`markmap.min.js`, with `markmap-view.min.js` and `d3.min.js` beside it). The loader reads the text of the block, strips the common indentation, converts the outline into a tree and draws it into an SVG that replaces the code. All of those files are packaged in the preview bundle (markmap-lib 0.14.1 and markmap-view 0.14.0) and referenced by relative path, so a plain outline sends no request. Before V4.12.0 math was the exception, since a node with `$x^2$` made the Markmap library fetch KaTeX styles and fonts from jsDelivr; since V4.12.0 the loader drops every remote asset, so formulas stay offline too.

Reading the loader, a few behaviors are fixed:

- The box height is computed from the block: roughly 30 pixels per non-empty line plus a depth allowance, with a minimum of 300 pixels. A long outline gets a taller box, not a smaller font.
- Node colors come from a palette of five colors by depth: MiaoYan green at the root, then purple, teal, gold and grey, starting over at the sixth level, with lighter values in dark mode. The diagram background follows the light or dark appearance through the app's CSS, but a branch palette you choose is not read.
- Everything starts expanded, and in the normal preview it stays that way. The app's handler sets `pointer-events: none` on the block, so clicks never reach the nodes and nothing folds.
- The map is created with wheel zoom on and drag panning off, but with pointer events off the wheel does nothing either. The map is fitted to the box when it first renders.

## Options: what to expect

Upstream Markmap lets a document set options in front matter under a `markmap` key. [Its options page](https://markmap.js.org/docs/guide/options) lists `color`, `colorDepth`, `wrapWidth` and `foldLevel`, for example `foldLevel: 2` to collapse deeper levels on first render:

````markdown
---
markmap:
  foldLevel: 2
  colorDepth: 2
---
````

Version 0.18 and earlier used other names, and [the migration page](https://markmap.js.org/docs/migration) maps `initialExpandLevel` to `foldLevel`, `colorFreezeLevel` to `colorDepth` and `maxWidth` to `wrapWidth`.

The Markmap library bundled with MiaoYan is one of those earlier versions, and it recognises this block inside a fence and strips it from the outline. But the app's own loader creates the map with fixed options and does not feed the parsed ones back. Loading the preview files with `initialExpandLevel: 1` still drew every level. If you need collapsed levels or custom colors, use the Markmap web tools or a full Markmap-enabled editor for that map, then bring a screenshot into the note.

One option does exist in MiaoYan, but only in presentation mode: a comment `<!--markmap-height=400-->` inside the block sets the pixel height when you present the note as slides. In the normal preview the height is computed.

## Markmap or Mermaid mindmap

Mermaid has its own `mindmap` diagram type, started with the keyword `mindmap` and built from indentation, with one root and several node shapes. [The Mermaid documentation](https://mermaid.js.org/syntax/mindmap.html#icons) calls it experimental. The Mermaid bundled with MiaoYan is version 11.14.0 and draws a `mindmap` block, but since the syntax may still change, keep a small example to check after updates.

The two solve different problems. Markmap reads the headings and lists you already have, so it suits an outline that doubles as a note. Mermaid mindmap is a separate syntax, useful when the map should live in the same document language as your flowcharts and sequence diagrams. The [Mermaid diagrams in Markdown](/blog/mermaid-diagrams-in-markdown/) post covers that side, and the [Markdown cheat sheet](/blog/markdown-cheat-sheet/) shows the fence form for all three diagram languages.

## Export and what goes wrong

- **The block shows as a normal code block.** The language word must be exactly `markmap` and the fence must be closed. Check the backtick count first.
- **The map is a single node.** The block needs headings or list items. A paragraph of prose on its own becomes one node with the whole sentence in it.
- **A very large outline.** Each node is drawn as an HTML label inside the SVG, and a few hundred nodes is hard to read even when it fits. Split the outline into several blocks, one per branch.
- **Links and formatting inside nodes.** Bold, inline code and links render inside nodes. A link cannot be clicked in the normal preview, because the map ignores pointer events, so do not use a map as navigation.
- **Math and code in nodes.** Since V4.12.0 a `$...$` formula in a node is typeset by the KaTeX bundled with the app and drawn inside its node, and a fenced code block in a node is highlighted and sized to its longest line. Before that, a formula could land in the map's corner, and a code block could turn the whole map into plain text.
- **Export.** For PDF export, MiaoYan waits until every Markmap block has rendered before printing, and since V4.12.0 each map sits centred in its box on the page. Still open an exported file once: a diagram is a drawn snapshot, and large maps are the likeliest to be scaled. When you need the map as a picture of its own, the [Markmap editor](/tools/markmap-editor/) downloads the same outline as PNG or SVG.

To check it works, insert the template, switch to preview (`⌘3`) or split mode (`⌘\`), and confirm the tree appears with colored branches.

## FAQ

### Does Markmap need an internet connection in MiaoYan?

No. The library files ship inside the app, unlike PlantUML, which sends the diagram to a public server. Since V4.12.0 that holds for formulas and code in nodes too: they use the KaTeX and highlighter bundled with the preview. In earlier versions a node with math loaded KaTeX's styles and fonts from jsDelivr, and a node with code loaded Prism from it.

### Can I make the map start collapsed?

No. The front matter options are ignored and the preview map does not respond to clicks, so every level shows. Split a large outline into several blocks instead.

### Can I edit the map directly?

No. The map is drawn from the text, so you edit the outline and the preview updates.
