// Markdown to HTML on /tools/markdown-to-html/ (scripts/build-tools.py).
// Produces either a clean semantic HTML fragment or a standalone MiaoYan-styled
// HTML document, with live code/preview switching. Nothing leaves the browser.
(function () {
  "use strict";
  var data = JSON.parse(document.getElementById("html-data").textContent);
  var S = data.strings;
  var tool = document.getElementById("html-tool");
  var code = document.getElementById("html-code");
  var outCode = document.getElementById("html-output");
  var outFrame = document.getElementById("html-preview");
  var fileInput = document.getElementById("html-file");
  var statusEl = document.getElementById("html-status");
  var fullBtn = document.getElementById("html-full");
  var viewBtn = document.getElementById("html-view");

  var DRAFT_KEY = "miaoyan.markdown-to-html.draft";
  var MAX_BYTES = 5e6;
  var TEXT_FILES = { md: 1, markdown: 1, mdown: 1, mkd: 1, txt: 1 };
  var md = null;
  var edited = false;
  var cssCache = null;
  var lastHtml = "";

  function track(name, params) {
    if (typeof window.gtag === "function") window.gtag("event", name, params || {});
  }
  function say(text) { statusEl.textContent = text || ""; }
  function fill(tpl, vals) {
    return tpl.replace(/\{(\w+)\}/g, function (_, k) { return vals[k]; });
  }
  function esc(s) {
    return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
  }

  var loaded = {};
  function loadScript(src) {
    if (!loaded[src]) {
      loaded[src] = new Promise(function (resolve, reject) {
        var s = document.createElement("script");
        s.src = src;
        s.onload = resolve;
        s.onerror = function () { s.remove(); delete loaded[src]; reject(new Error(src)); };
        document.head.appendChild(s);
      });
    }
    return loaded[src];
  }

  function loadStyles() {
    if (!cssCache) {
      cssCache = Promise.all(data.css.map(function (href) {
        return fetch(href).then(function (r) { return r.text(); });
      })).then(function (list) {
        return list.join("\n") + "\n" + data.pageCss;
      });
    }
    return cssCache;
  }

  function guessTitle(src) {
    var m = src.match(/^\s*#\s+(.+)$/m);
    return m ? m[1].replace(/[*_`~]/g, "").trim().slice(0, 80) : "Document";
  }

  function setup() {
    md = window.markdownit({
      html: false,
      linkify: true,
      highlight: function (str, lang) {
        var clean = (lang || "").trim().toLowerCase();
        if (clean && window.hljs && window.hljs.getLanguage(clean)) {
          try { return window.hljs.highlight(str, { language: clean, ignoreIllegals: true }).value; } catch (e) {}
        }
        return esc(str);
      },
    });
    if (window.MiaoYanMarkdownRules) window.MiaoYanMarkdownRules.use(md);
  }

  function buildFragment(src) {
    var body = src.replace(/^---\r?\n[\s\S]*?\r?\n---(?:\r?\n|$)/, "");
    return md.render(body).trim();
  }

  function buildStandalone(fragment, cssText, title) {
    var langAttr = data.lang === "zh" ? "zh-CN" : "en";
    return [
      "<!doctype html>",
      '<html lang="' + langAttr + '">',
      "<head>",
      '<meta charset="utf-8">',
      '<meta name="viewport" content="width=device-width, initial-scale=1">',
      "<title>" + esc(title) + "</title>",
      "<style>",
      cssText,
      "</style>",
      "</head>",
      "<body>",
      '<article id="write" class="markdown-body heti">',
      fragment,
      "</article>",
      "</body>",
      "</html>",
    ].join("\n");
  }

  function render() {
    if (!md) return;
    var fragment = buildFragment(code.value);
    var fullPage = fullBtn.getAttribute("aria-pressed") === "true";
    var showPreview = viewBtn.getAttribute("aria-pressed") === "true";

    function finish(output, previewDoc) {
      lastHtml = output;
      outCode.textContent = output;
      outCode.hidden = showPreview;
      outFrame.hidden = !showPreview;
      if (showPreview) outFrame.srcdoc = previewDoc;
      if (edited) store();
    }

    if (fullPage || showPreview) {
      loadStyles().then(function (cssText) {
        var doc = buildStandalone(fragment, cssText, guessTitle(code.value));
        finish(fullPage ? doc : fragment, doc);
      }, function () {
        finish(fragment, fragment);
      });
    } else {
      finish(fragment, fragment);
    }
  }

  function store() {
    try { localStorage.setItem(DRAFT_KEY, code.value); } catch (e) {
      try { localStorage.removeItem(DRAFT_KEY); } catch (e2) {}
    }
  }

  function decode(buffer) {
    var bytes = new Uint8Array(buffer);
    try { return new TextDecoder("utf-8", { fatal: true }).decode(bytes); } catch (e) {}
    try { return new TextDecoder("gb18030").decode(bytes); } catch (e) { return new TextDecoder("utf-8").decode(bytes); }
  }

  function openFile(file) {
    var ext = (file.name.split(".").pop() || "").toLowerCase();
    if (!(ext in TEXT_FILES) || file.size > MAX_BYTES || !file.arrayBuffer) { say(S.fileType); return; }
    file.arrayBuffer().then(function (buf) {
      code.value = decode(buf).replace(/^\uFEFF/, "").replace(/\r\n?/g, "\n");
      edited = true;
      code.dispatchEvent(new Event("input", { bubbles: true }));
      say(fill(S.opened, { name: file.name }));
      track("tool_import", { tool: "markdown-to-html", source: "file" });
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

  fullBtn.addEventListener("click", function () {
    fullBtn.setAttribute("aria-pressed", String(fullBtn.getAttribute("aria-pressed") !== "true"));
    render();
  });

  viewBtn.addEventListener("click", function () {
    viewBtn.setAttribute("aria-pressed", String(viewBtn.getAttribute("aria-pressed") !== "true"));
    render();
  });

  code.addEventListener("input", function () {
    edited = true;
    if (statusEl.textContent) say("");
    render();
  });

  tool.querySelector(".tool-actions").addEventListener("click", function (e) {
    var btn = e.target.closest("[data-action]");
    if (!btn) return;
    var act = btn.dataset.action;
    if (act === "copy") {
      navigator.clipboard.writeText(lastHtml).then(function () {
        say(S.copied);
        track("tool_copy", { tool: "markdown-to-html", kind: "html" });
      }, function () { say(S.copyFailed); });
    } else if (act === "download") {
      var blob = new Blob([lastHtml], { type: "text/html;charset=utf-8" });
      var url = URL.createObjectURL(blob);
      var a = document.createElement("a");
      a.href = url;
      a.download = guessTitle(code.value).replace(/[\\/:*?"<>|]+/g, " ").trim() + ".html";
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(function () { URL.revokeObjectURL(url); }, 1000);
      say(S.downloaded);
      track("tool_export", { tool: "markdown-to-html", format: "html" });
    }
  });

  try {
    var saved = localStorage.getItem(DRAFT_KEY);
    if (saved !== null && saved !== code.value) {
      code.value = saved;
      code.dispatchEvent(new Event("input", { bubbles: true }));
    }
  } catch (e) {}

  data.parser.reduce(function (p, src) {
    return p.then(function () { return loadScript(src); });
  }, Promise.resolve()).then(function () {
    setup();
    render();
  }, function () { say(S.loadFailed); });
})();
