## Fragment or standalone page

Paste Markdown or open a local `.md` file on the left and get clean HTML on the right immediately. By default, the tool outputs a semantic HTML fragment (`<h1>`, `<p>`, `<ul>`, `<table>`, `<pre><code>`) ready to drop into a CMS, blog template, or email body.

Turn on Full page to wrap the output in a self-contained `<!doctype html>` file with MiaoYan's warm paper stylesheets inlined, and switch to Preview at any time to check how the rendered HTML looks before copying or downloading.

## FAQ

### What is the difference between Fragment and Full page mode?

Fragment mode outputs only the clean body markup with no `<html>` or `<style>` tags, which fits static site generators, CMS blocks and newsletters. Full page mode produces a standalone `.html` file with MiaoYan's typography styles embedded so it opens nicely on its own in any browser.

### Does it strip YAML frontmatter?

Yes. Leading YAML frontmatter (`--- ... ---`) is removed automatically so metadata does not leak into the generated HTML.

### Is raw HTML inside Markdown executed?

No. Raw HTML tags in Markdown are escaped for safety, and the preview iframe runs without scripts. Everything stays inside your browser.
