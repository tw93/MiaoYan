// LaTeX Equation Editor on /tools/latex-equation-editor/ (scripts/build-tools.py).
// Live KaTeX + mhchem renderer with preset templates, Markdown copy, and 2x PNG export.
// Nothing leaves the browser.
(function () {
  "use strict";
  var data = JSON.parse(document.getElementById("latex-data").textContent);
  var S = data.strings;
  var tool = document.getElementById("latex-tool");
  var code = document.getElementById("latex-code");
  var stage = document.getElementById("latex-stage");
  var statusEl = document.getElementById("latex-status");
  var inlineBtn = document.getElementById("latex-inline");

  var DRAFT_KEY = "miaoyan.latex-equation-editor.draft";
  var edited = false;
  var cssCache = null;

  function track(name, params) {
    if (typeof window.gtag === "function") window.gtag("event", name, params || {});
  }
  function say(text) { statusEl.textContent = text || ""; }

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

  function ensureKatex() {
    if (!document.getElementById("katex-css-link")) {
      var link = document.createElement("link");
      link.id = "katex-css-link";
      link.rel = "stylesheet";
      link.href = data.katexCss;
      document.head.appendChild(link);
    }
    return data.katex.reduce(function (p, src) {
      return p.then(function () { return loadScript(src); });
    }, Promise.resolve());
  }

  function render() {
    if (!window.katex) return;
    var src = code.value.trim();
    var displayMode = inlineBtn.getAttribute("aria-pressed") !== "true";
    if (!src) {
      stage.textContent = "";
      stage.classList.remove("is-error");
      say(S.empty);
      return;
    }
    try {
      var html = window.katex.renderToString(src, {
        displayMode: displayMode,
        throwOnError: true,
        strict: false,
        trust: false,
      });
      stage.innerHTML = html;
      stage.classList.remove("is-error");
      if (statusEl.textContent === S.empty || statusEl.dataset.err === "1") {
        statusEl.dataset.err = "";
        say("");
      }
      if (edited) store();
    } catch (err) {
      stage.classList.add("is-error");
      statusEl.dataset.err = "1";
      say(String(err.message || err).replace(/^KaTeX parse error:\s*/, ""));
    }
  }

  function store() {
    try { localStorage.setItem(DRAFT_KEY, code.value); } catch (e) {
      try { localStorage.removeItem(DRAFT_KEY); } catch (e2) {}
    }
  }

  function markdownWrap() {
    var src = code.value.trim();
    if (!src) return "";
    var inline = inlineBtn.getAttribute("aria-pressed") === "true";
    return inline ? "$" + src.replace(/\n+/g, " ") + "$" : "$$\n" + src + "\n$$";
  }

  function blobToDataUrl(blob) {
    return new Promise(function (resolve, reject) {
      var r = new FileReader();
      r.onload = function () { resolve(r.result); };
      r.onerror = reject;
      r.readAsDataURL(blob);
    });
  }

  // Inline KaTeX stylesheet + WOFF2 fonts as data URLs so SVG foreignObject paints cleanly onto canvas.
  function inlinedKatexCss() {
    if (cssCache) return cssCache;
    var baseUrl = new URL(data.katexCss, location.href);
    cssCache = fetch(baseUrl.href).then(function (r) { return r.text(); }).then(function (css) {
      var urls = [];
      css.replace(/url\(([^)]+\.woff2[^)]*)\)/g, function (_, raw) {
        var clean = raw.replace(/^['"]|['"]$/g, "");
        if (urls.indexOf(clean) < 0) urls.push(clean);
      });
      return Promise.all(urls.map(function (rel) {
        var abs = new URL(rel, baseUrl).href;
        return fetch(abs).then(function (r) { return r.blob(); }).then(blobToDataUrl).then(function (d) {
          return [rel, d];
        }).catch(function () { return null; });
      })).then(function (pairs) {
        var out = css;
        pairs.forEach(function (pair) {
          if (!pair) return;
          out = out.split(pair[0]).join(pair[1]);
        });
        return out;
      });
    });
    return cssCache;
  }

  function exportPng() {
    if (!stage.querySelector(".katex")) { say(S.empty); return; }
    say(S.exporting);
    inlinedKatexCss().then(function (css) {
      var katexEl = stage.querySelector(".katex-display") || stage.querySelector(".katex");
      var rect = katexEl.getBoundingClientRect();
      var padX = 36, padY = 28;
      var w = Math.max(160, Math.ceil(rect.width) + padX * 2);
      var h = Math.max(80, Math.ceil(rect.height) + padY * 2);
      var body = '<div xmlns="http://www.w3.org/1999/xhtml" style="margin:0;padding:' + padY + "px " + padX + 'px;background:#FDFCF9;color:#262626;font-size:24px;display:flex;align-items:center;justify-content:center;width:' + w + "px;height:" + h + 'px;box-sizing:border-box;"><style>' + css + "</style>" + katexEl.outerHTML + "</div>";
      var svg = '<svg xmlns="http://www.w3.org/2000/svg" width="' + w + '" height="' + h + '"><foreignObject width="100%" height="100%">' + body + "</foreignObject></svg>";
      return new Promise(function (resolve, reject) {
        var img = new Image();
        img.onload = function () { resolve({ img: img, w: w, h: h }); };
        img.onerror = reject;
        img.src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(svg);
      });
    }).then(function (res) {
      var scale = 2;
      var canvas = document.createElement("canvas");
      canvas.width = res.w * scale;
      canvas.height = res.h * scale;
      var ctx = canvas.getContext("2d");
      ctx.fillStyle = "#FDFCF9";
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.scale(scale, scale);
      ctx.drawImage(res.img, 0, 0);
      return new Promise(function (resolve) {
        setTimeout(function () {
          ctx.drawImage(res.img, 0, 0);
          canvas.toBlob(resolve, "image/png");
        }, 120);
      });
    }).then(function (blob) {
      if (!blob) throw new Error("png");
      var url = URL.createObjectURL(blob);
      var a = document.createElement("a");
      a.href = url;
      a.download = "miaoyan-formula.png";
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(function () { URL.revokeObjectURL(url); }, 1000);
      say(S.pngSaved);
      track("tool_export", { tool: "latex-equation-editor", format: "png" });
    }).catch(function () {
      say(S.exportFailed);
    });
  }

  tool.querySelector(".tool-templates").addEventListener("click", function (e) {
    var btn = e.target.closest("[data-tpl]");
    if (!btn) return;
    var tpl = data.templates[Number(btn.dataset.tpl)];
    if (!tpl) return;
    tool.querySelectorAll("[data-tpl]").forEach(function (b) { b.setAttribute("aria-pressed", String(b === btn)); });
    code.value = tpl.tex;
    edited = true;
    render();
  });

  inlineBtn.addEventListener("click", function () {
    var next = inlineBtn.getAttribute("aria-pressed") !== "true";
    inlineBtn.setAttribute("aria-pressed", String(next));
    render();
  });

  code.addEventListener("input", function () {
    edited = true;
    render();
  });

  tool.querySelector(".tool-actions").addEventListener("click", function (e) {
    var btn = e.target.closest("[data-action]");
    if (!btn) return;
    var act = btn.dataset.action;
    if (act === "markdown") {
      navigator.clipboard.writeText(markdownWrap()).then(function () {
        say(S.copiedMd);
        track("tool_copy", { tool: "latex-equation-editor", kind: "markdown" });
      }, function () { say(S.copyFailed); });
    } else if (act === "tex") {
      navigator.clipboard.writeText(code.value.trim()).then(function () {
        say(S.copiedTex);
        track("tool_copy", { tool: "latex-equation-editor", kind: "latex" });
      }, function () { say(S.copyFailed); });
    } else if (act === "png") {
      exportPng();
    }
  });

  try {
    var saved = localStorage.getItem(DRAFT_KEY);
    if (saved !== null && saved.trim()) code.value = saved;
  } catch (e) {}

  ensureKatex().then(render, function () { say(S.loadFailed); });
})();
