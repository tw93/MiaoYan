// The Markdown word counter on /tools/markdown-word-counter/ (scripts/build-tools.py).
// Counts CJK characters and Latin/digit words the same way MiaoYan does on Mac,
// iPhone and iPad, with reading/speaking times and a clickable heading outline.
// Nothing leaves the browser.
(function () {
  "use strict";
  var data = JSON.parse(document.getElementById("counter-data").textContent);
  var S = data.strings;
  var L = data.labels;
  var tool = document.getElementById("counter-tool");
  var code = document.getElementById("counter-code");
  var fileInput = document.getElementById("counter-file");
  var status = document.getElementById("counter-status");
  var undoBtn = document.getElementById("counter-undo");
  var optFrontmatter = document.getElementById("counter-frontmatter");
  var optCode = document.getElementById("counter-ignore-code");
  var optSyntax = document.getElementById("counter-strip-md");
  var outlineEl = document.getElementById("counter-outline");

  var DRAFT_KEY = "miaoyan.markdown-word-counter.draft";
  var MAX_BYTES = 5e6;
  var TEXT_FILES = { md: 1, markdown: 1, mdown: 1, mkd: 1, txt: 1 };
  var number = new Intl.NumberFormat(data.lang === "zh" ? "zh-CN" : "en-US");
  var lastCleared = null;
  var edited = false;

  // Same CJK + Latin word rule as MiaoYanCore and assets/tools/markdown-viewer.js.
  var CJK_CLASS = "\\u3040-\\u30FF\\u3400-\\u4DBF\\u4E00-\\u9FFF\\uAC00-\\uD7AF\\uF900-\\uFAFF\\u{20000}-\\u{2FA1F}";
  var CJK_RE = new RegExp("[" + CJK_CLASS + "]", "gu");
  var LATIN_RE = new RegExp("(?:(?![" + CJK_CLASS + "])[\\p{L}\\p{M}\\p{N}])(?:(?![" + CJK_CLASS + "])[\\p{L}\\p{M}\\p{N}'\\u2019])*", "gu");

  function track(name, params) {
    if (typeof window.gtag === "function") window.gtag("event", name, params || {});
  }

  function say(text) { status.textContent = text || ""; }

  function fill(template, values) {
    return template.replace(/\{(\w+)\}/g, function (_, k) { return values[k]; });
  }

  function looksLikeYaml(block) {
    var lines = block.split(/\r?\n/);
    var keys = 0;
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i];
      if (!line.trim()) continue;
      var ch = line[0];
      if (ch === " " || ch === "\t" || line === "-" || line.indexOf("- ") === 0 || ch === "#") continue;
      var colon = line.indexOf(":");
      if (colon <= 0) return false;
      var after = line[colon + 1];
      if (after !== undefined && after !== " " && after !== "\t") return false;
      keys += 1;
    }
    return keys > 0;
  }

  function splitFrontmatter(src) {
    var openLen = 0;
    if (src.indexOf("---\n") === 0) openLen = 4;
    else if (src.indexOf("---\r\n") === 0) openLen = 5;
    else return { body: src, startLine: 0 };

    var pos = openLen;
    while (pos < src.length) {
      var lf = src.indexOf("\n---", pos);
      var crlf = src.indexOf("\r\n---", pos);
      var idx = -1;
      var mlen = 0;
      if (lf !== -1 && (crlf === -1 || lf < crlf)) { idx = lf; mlen = 4; }
      else if (crlf !== -1) { idx = crlf; mlen = 5; }
      else return { body: src, startLine: 0 };

      var after = idx + mlen;
      var next = src[after];
      if (after === src.length || next === "\n" || next === "\r") {
        var yaml = src.slice(openLen, idx);
        if (!looksLikeYaml(yaml)) return { body: src, startLine: 0 };
        var bodyStart = after;
        if (src.slice(bodyStart, bodyStart + 2) === "\r\n") bodyStart += 2;
        else if (src[bodyStart] === "\n" || src[bodyStart] === "\r") bodyStart += 1;
        var consumedLines = src.slice(0, bodyStart).split(/\r?\n/).length - 1;
        return { body: src.slice(bodyStart), startLine: consumedLines };
      }
      pos = after;
    }
    return { body: src, startLine: 0 };
  }

  function stripMarkdownSyntax(text) {
    return text
      .replace(/!\[([^\]]*)\]\([^)]*\)/g, "$1")
      .replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")
      .replace(/^\s{0,3}#{1,6}\s+/gm, "")
      .replace(/^\s{0,3}>\s?/gm, "")
      .replace(/^\s*[-*+]\s+\[[ xX]\]\s+/gm, "")
      .replace(/^\s*[-*+]\s+/gm, "")
      .replace(/^\s*\d+\.\s+/gm, "")
      .replace(/^\s*(?:[-*_]\s*){3,}$/gm, "")
      .replace(/(`+)([^`]*?)\1/g, "$2")
      .replace(/(\*\*|__|~~|==)(.+?)\1/g, "$2")
      .replace(/(\*|_)(.+?)\1/g, "$2");
  }

  function analyze(raw) {
    var skipFm = optFrontmatter.getAttribute("aria-pressed") === "true";
    var skipCode = optCode.getAttribute("aria-pressed") === "true";
    var stripMd = optSyntax.getAttribute("aria-pressed") === "true";

    var split = skipFm ? splitFrontmatter(raw) : { body: raw, startLine: 0 };
    var body = split.body;
    var lines = body ? body.split(/\r?\n/) : [];

    var inFence = false;
    var fenceChar = "";
    var fenceLen = 0;
    var codeBlocks = 0;
    var headings = [];
    var proseLines = [];

    for (var i = 0; i < lines.length; i++) {
      var line = lines[i];
      var fenceMatch = line.match(/^\s{0,3}(`{3,}|~{3,})/);
      if (fenceMatch) {
        var marker = fenceMatch[1];
        if (!inFence) {
          inFence = true;
          fenceChar = marker[0];
          fenceLen = marker.length;
          codeBlocks += 1;
        } else if (marker[0] === fenceChar && marker.length >= fenceLen && /^\s*$/.test(line.slice(fenceMatch[0].length))) {
          inFence = false;
        }
        if (!skipCode) proseLines.push(line);
        continue;
      }

      if (inFence) {
        if (!skipCode) proseLines.push(line);
        continue;
      }

      var hMatch = line.match(/^\s{0,3}(#{1,6})\s+(.+?)\s*#*\s*$/);
      if (hMatch) {
        headings.push({
          level: hMatch[1].length,
          text: hMatch[2].replace(/[*_`~=\[\]]/g, "").trim(),
          line: split.startLine + i,
        });
      }
      proseLines.push(line);
    }

    var proseRaw = proseLines.join("\n");
    var images = (proseRaw.match(/!\[[^\]]*\]\([^)]+\)/g) || []).length;
    var links = (proseRaw.replace(/!\[[^\]]*\]\([^)]+\)/g, "").match(/\[[^\]]+\]\([^)]+\)/g) || []).length;

    var textForCount = stripMd ? stripMarkdownSyntax(proseRaw) : proseRaw;
    var cjk = (textForCount.match(CJK_RE) || []).length;
    var latin = (textForCount.match(LATIN_RE) || []).length;
    var words = cjk + latin;
    var charsWithSpaces = textForCount.replace(/\r?\n/g, "").length;
    var charsNoSpaces = textForCount.replace(/\s+/g, "").length;

    var paragraphs = proseRaw
      .split(/\r?\n\s*\r?\n/)
      .filter(function (block) { return block.trim().length > 0; }).length;
    var nonEmptyLines = lines.filter(function (l) { return l.trim().length > 0; }).length;
    var sentenceChunks = textForCount
      .split(/[.!?。！？…]+(?:\s|$)/)
      .filter(function (s) { return /[\p{L}\p{N}]/u.test(s); });
    var sentences = sentenceChunks.length;

    var readMin = words === 0 ? 0 : Math.max(1, Math.ceil(words / 300));
    var speakMin = words === 0 ? 0 : Math.max(1, Math.ceil(words / 180));

    return {
      words: words,
      cjk: cjk,
      latin: latin,
      charsWithSpaces: charsWithSpaces,
      charsNoSpaces: charsNoSpaces,
      paragraphs: paragraphs,
      lines: nonEmptyLines,
      sentences: sentences,
      readMin: readMin,
      speakMin: speakMin,
      headings: headings,
      codeBlocks: codeBlocks,
      links: links,
      images: images,
    };
  }

  function setVal(id, text) {
    var el = document.getElementById(id);
    if (el) el.textContent = text;
  }

  function fmtMinutes(n) {
    if (n === 0) return S.zeroMin;
    return fill(n === 1 ? S.minute : S.minutes, { n: number.format(n) });
  }

  function jumpToLine(lineIndex) {
    var lines = code.value.split("\n");
    var offset = 0;
    for (var i = 0; i < lineIndex && i < lines.length; i++) {
      offset += lines[i].length + 1;
    }
    var end = offset + (lines[lineIndex] ? lines[lineIndex].length : 0);
    code.focus();
    code.setSelectionRange(offset, end);
    var ratio = lines.length > 1 ? lineIndex / lines.length : 0;
    code.scrollTop = Math.max(0, ratio * code.scrollHeight - code.clientHeight * 0.25);
  }

  var lastStats = null;

  function render() {
    var st = analyze(code.value);
    lastStats = st;

    setVal("stat-words", number.format(st.words));
    setVal("stat-read", fmtMinutes(st.readMin));
    setVal("stat-speak", fmtMinutes(st.speakMin));
    setVal("stat-chars-no-space", number.format(st.charsNoSpaces));

    setVal("stat-cjk", number.format(st.cjk));
    setVal("stat-latin", number.format(st.latin));
    setVal("stat-chars", number.format(st.charsWithSpaces));
    setVal("stat-paragraphs", number.format(st.paragraphs));
    setVal("stat-lines", number.format(st.lines));
    setVal("stat-sentences", number.format(st.sentences));
    setVal("stat-headings", number.format(st.headings.length));
    setVal("stat-code", number.format(st.codeBlocks));
    setVal("stat-links", number.format(st.links));
    setVal("stat-images", number.format(st.images));

    outlineEl.textContent = "";
    if (!st.headings.length) {
      var empty = document.createElement("p");
      empty.className = "counter-outline-empty";
      empty.textContent = S.noHeadings;
      outlineEl.appendChild(empty);
    } else {
      var ul = document.createElement("ul");
      ul.className = "counter-outline-list";
      st.headings.forEach(function (h) {
        var li = document.createElement("li");
        li.className = "counter-outline-item is-h" + Math.min(4, h.level);
        var btn = document.createElement("button");
        btn.type = "button";
        btn.className = "counter-outline-btn";
        btn.textContent = h.text;
        btn.title = h.text;
        btn.addEventListener("click", function () { jumpToLine(h.line); });
        li.appendChild(btn);
        ul.appendChild(li);
      });
      outlineEl.appendChild(ul);
    }

    if (edited) store();
  }

  function store() {
    try { localStorage.setItem(DRAFT_KEY, code.value); } catch (e) {
      try { localStorage.removeItem(DRAFT_KEY); } catch (e2) { /* storage blocked */ }
    }
  }

  function toggleChip(btn) {
    var next = btn.getAttribute("aria-pressed") !== "true";
    btn.setAttribute("aria-pressed", String(next));
    render();
  }

  [optFrontmatter, optCode, optSyntax].forEach(function (btn) {
    btn.addEventListener("click", function () { toggleChip(btn); });
  });

  code.addEventListener("input", function () {
    edited = true;
    undoBtn.hidden = true;
    lastCleared = null;
    if (status.textContent) say("");
    render();
  });

  function decode(buffer) {
    var bytes = new Uint8Array(buffer);
    try { return new TextDecoder("utf-8", { fatal: true }).decode(bytes); } catch (e) { /* not UTF-8 */ }
    try { return new TextDecoder("gb18030").decode(bytes); } catch (e) { return new TextDecoder("utf-8").decode(bytes); }
  }

  function openFile(file) {
    var ext = (file.name.split(".").pop() || "").toLowerCase();
    if (!(ext in TEXT_FILES) || file.size > MAX_BYTES || !file.arrayBuffer) { say(S.fileType); return; }
    file.arrayBuffer().then(function (buf) {
      code.value = decode(buf).replace(/^\uFEFF/, "").replace(/\r\n?/g, "\n");
      edited = true;
      undoBtn.hidden = true;
      code.dispatchEvent(new Event("input", { bubbles: true }));
      say(fill(S.opened, { name: file.name }));
      track("tool_import", { tool: "markdown-word-counter", source: "file" });
    }, function () { say(S.fileType); });
  }

  fileInput.addEventListener("change", function () {
    if (fileInput.files[0]) openFile(fileInput.files[0]);
    fileInput.value = "";
  });

  tool.addEventListener("dragover", function (e) {
    if (e.dataTransfer && Array.prototype.indexOf.call(e.dataTransfer.types, "Files") >= 0) {
      e.preventDefault();
      tool.classList.add("is-drop");
    }
  });
  tool.addEventListener("dragleave", function (e) {
    if (!tool.contains(e.relatedTarget)) tool.classList.remove("is-drop");
  });
  tool.addEventListener("drop", function (e) {
    var file = e.dataTransfer && e.dataTransfer.files[0];
    tool.classList.remove("is-drop");
    if (!file) return;
    e.preventDefault();
    openFile(file);
  });

  function copyStats() {
    if (!lastStats) return;
    var st = lastStats;
    var lines = [
      L.words + ": " + number.format(st.words),
      L.cjk + ": " + number.format(st.cjk),
      L.latin + ": " + number.format(st.latin),
      L.charsNoSpaces + ": " + number.format(st.charsNoSpaces),
      L.chars + ": " + number.format(st.charsWithSpaces),
      L.paragraphs + ": " + number.format(st.paragraphs),
      L.lines + ": " + number.format(st.lines),
      L.sentences + ": " + number.format(st.sentences),
      L.read + ": " + fmtMinutes(st.readMin),
      L.speak + ": " + fmtMinutes(st.speakMin),
    ];
    navigator.clipboard.writeText(lines.join("\n")).then(function () {
      say(S.copied);
      track("tool_copy", { tool: "markdown-word-counter", kind: "stats" });
    }, function () {
      say(S.copyFailed);
    });
  }

  function clearEditor() {
    if (!code.value) return;
    lastCleared = code.value;
    code.value = "";
    edited = true;
    code.dispatchEvent(new Event("input", { bubbles: true }));
    undoBtn.hidden = false;
    say(S.cleared);
  }

  undoBtn.addEventListener("click", function () {
    if (lastCleared === null) return;
    code.value = lastCleared;
    lastCleared = null;
    undoBtn.hidden = true;
    edited = true;
    code.dispatchEvent(new Event("input", { bubbles: true }));
    say("");
  });

  tool.querySelector(".tool-actions").addEventListener("click", function (e) {
    var btn = e.target.closest("[data-action]");
    if (!btn) return;
    var act = btn.dataset.action;
    if (act === "copy") copyStats();
    else if (act === "clear") clearEditor();
  });

  try {
    var saved = localStorage.getItem(DRAFT_KEY);
    if (saved !== null && saved !== code.value) {
      code.value = saved;
      code.dispatchEvent(new Event("input", { bubbles: true }));
    }
  } catch (e) { /* storage blocked */ }

  render();
})();
