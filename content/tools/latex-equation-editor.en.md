## What you get

Write LaTeX math or `\ce` chemistry on the left and watch KaTeX render it live on MiaoYan's warm paper on the right, using the exact KaTeX 0.16.47 and `mhchem` bundle that MiaoYan ships on Mac, iPhone and iPad.

Pick a preset template to start quickly, toggle between block (`$$...$$`) and inline (`$...$`) layout, copy Markdown-ready math or raw LaTeX in one click, or export a crisp 2x PNG image for slides, chats and documents.

## Quick reference and pitfalls

- **Block vs inline.** Use `$$...$$` on its own lines for display equations, matrices and multi-line `aligned` blocks; use `$...$` without padding spaces inside a sentence (for example `$E = mc^2$`).
- **Chemistry with `mhchem`.** Wrap formulas in `\ce{...}`, such as `\ce{H2SO4}` or `\ce{2H2 + O2 -> 2H2O}`. Keep spaces around arrows (`->`, `<=>`) so reactions parse cleanly.
- **Strict safety defaults.** Rendering runs with `trust: false` and `throwOnError: true`, so unsafe HTML/macro commands are blocked and syntax mistakes surface immediately in the status line.
- **Prices and literal `$` signs.** When mixing formulas with money in a Markdown note, escape literal dollar signs (`\$5`) or keep currency outside math delimiters.

## Related guides

- [LaTeX math in Markdown](/blog/latex-math-in-markdown/): how editors, GitHub and MiaoYan handle `$` and `$$`.
- [LaTeX math symbols cheat sheet](/blog/latex-math-symbols/): Greek letters, arrows, operators and sets.
- [Matrices, cases and aligned equations](/blog/latex-matrices-and-cases-in-markdown/): multi-line layouts ready to copy.
- [Chemical formulas with mhchem](/blog/chemical-formulas-in-markdown-mhchem/): `\ce` and `\pu` examples.

## FAQ

### Does it support chemical formulas like `\ce{H2O}`?

Yes. The `mhchem` extension is bundled alongside KaTeX, so reaction arrows, isotopes and state symbols such as `\ce{2H2 + O2 -> 2H2O}` render out of the box.

### What happens if my LaTeX syntax has a typo?

The last valid equation stays dimmed on the canvas while the status line beneath the editor points out the KaTeX parse error, so you can fix a missing brace without losing your place.

### Are formulas sent to a server when exporting PNG?

No. Rendering, font embedding and 2x PNG generation all run locally in your browser.
