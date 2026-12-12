/**
 * MiaoYan Word (.docx) Exporter
 *
 * Converts the rendered `#write` preview DOM into a styled `.docx` archive
 * (returned as Base64) using the bundled `docx` + `docxHtml` engine.
 * Loaded on demand only during Word export; zero runtime cost during preview.
 */
(function (global) {
  'use strict';

  var SVG_NS = 'http://www.w3.org/2000/svg';
  var MATH_NS = 'http://www.w3.org/1998/Math/MathML';
  var INHERITED = [
    'color', 'font-family', 'font-size', 'font-style', 'font-weight',
    'line-height', 'text-align', 'text-indent',
    'word-break', 'overflow-wrap', 'white-space'
  ];
  var SIDES = ['top', 'right', 'bottom', 'left'];
  var BLOCK = {
    P: 1, H1: 1, H2: 1, H3: 1, H4: 1, H5: 1, H6: 1,
    UL: 1, OL: 1, LI: 1, BLOCKQUOTE: 1, PRE: 1, TABLE: 1,
    HR: 1, DIV: 1, SECTION: 1, FIGURE: 1, IMG: 1
  };
  var NONE = {
    '0px': 1, 'none': 1, 'normal': 1, 'auto': 1,
    'rgba(0, 0, 0, 0)': 1, 'transparent': 1,
    'baseline': 1, 'visible': 1, 'separate': 1
  };

  // Cross-platform faces with universal glyph metrics across Microsoft Word,
  // WPS (macOS, Windows, and Cloud/DingTalk), Apple Pages, and Quick Look.
  // macOS-only faces like Helvetica Neue or Menlo collapse ASCII advance width
  // to zero in WPS Cloud / DingTalk.
  var WORD_FONT = {
    ascii: 'Arial',
    hAnsi: 'Arial',
    cs: 'Arial',
    eastAsia: 'PingFang SC'
  };
  var WORD_CODE_FONT = 'Courier New';
  var LAZY_PLACEHOLDER_PREFIX = 'data:image/gif;base64,R0lGODlhAQAB';
  var PAGE_A4 = { width: 11906, height: 16838, text: 601 };
  var PAGE_LETTER = { width: 12240, height: 15840, text: 624 };

  function each(root, selector, fn) {
    Array.prototype.slice.call(root.querySelectorAll(selector)).forEach(fn);
  }

  function retag(el, tag) {
    var next = el.ownerDocument.createElement(tag);
    Array.prototype.forEach.call(el.attributes, function (a) {
      next.setAttribute(a.name, a.value);
    });
    while (el.firstChild) next.appendChild(el.firstChild);
    el.parentNode.replaceChild(next, el);
    return next;
  }

  function decodeBase64(base64) {
    var bin = atob(base64);
    var len = bin.length;
    var bytes = new Uint8Array(len);
    for (var i = 0; i < len; i++) {
      bytes[i] = bin.charCodeAt(i);
    }
    return bytes;
  }

  function styleOf(win, el, parent) {
    var cs = win.getComputedStyle(el);
    var ps = parent ? win.getComputedStyle(parent) : null;
    var out = [];
    function put(k, v) { out.push(k + ': ' + v); }
    INHERITED.forEach(function (k) {
      var v = cs.getPropertyValue(k);
      if (!ps || ps.getPropertyValue(k) !== v) put(k, v);
    });
    var block = BLOCK[el.tagName];
    if (block || cs.display !== 'inline') put('display', cs.display);
    ['margin', 'padding'].forEach(function (box) {
      SIDES.forEach(function (s) {
        var v = cs.getPropertyValue(box + '-' + s);
        if (block || !NONE[v]) put(box + '-' + s, v);
      });
    });
    SIDES.forEach(function (s) {
      var style = cs.getPropertyValue('border-' + s + '-style');
      if (style !== 'none' && style !== 'hidden') {
        put(
          'border-' + s,
          cs.getPropertyValue('border-' + s + '-width') + ' ' + style + ' ' + cs.getPropertyValue('border-' + s + '-color')
        );
      }
    });
    ['border-radius', 'background-color', 'vertical-align', 'border-collapse', 'overflow-x', 'max-width'].forEach(function (k) {
      var v = cs.getPropertyValue(k);
      if (!NONE[v]) put(k, v);
    });
    if (cs.textDecorationLine && cs.textDecorationLine !== 'none') {
      put('text-decoration', cs.textDecorationLine + ' ' + cs.textDecorationColor);
    }
    if (el.tagName === 'UL' || el.tagName === 'OL' || el.tagName === 'LI') {
      put('list-style-type', cs.listStyleType);
    }
    if (el.tagName === 'IMG') {
      put('max-width', '100%');
      put('height', 'auto');
    }
    return out.join('; ');
  }

  function diagramImage(svg) {
    var r = svg.getBoundingClientRect();
    var w = Math.round(r.width);
    var h = Math.round(r.height);
    if (!w || !h) {
      var vb = svg.getAttribute('viewBox');
      if (vb) {
        var parts = vb.trim().split(/[\s,]+/).map(Number);
        if (parts.length === 4 && parts[2] > 0 && parts[3] > 0) {
          w = Math.round(parts[2]);
          h = Math.round(parts[3]);
        }
      }
    }
    if (!w || !h) return Promise.resolve(null);
    var copy = svg.cloneNode(true);
    copy.setAttribute('xmlns', SVG_NS);
    copy.setAttribute('width', w);
    copy.setAttribute('height', h);
    copy.style.maxWidth = 'none';
    var xml = new XMLSerializer().serializeToString(copy);
    return new Promise(function (resolve) {
      var img = new Image();
      img.onload = function () {
        try {
          var scale = Math.min(2, 2400 / Math.max(w, h, 1));
          if (scale < 1) scale = 1;
          var canvas = document.createElement('canvas');
          canvas.width = Math.round(w * scale);
          canvas.height = Math.round(h * scale);
          var ctx = canvas.getContext('2d');
          ctx.scale(scale, scale);
          ctx.drawImage(img, 0, 0, w, h);
          resolve({ src: canvas.toDataURL('image/png'), width: w });
        } catch (e) {
          resolve(null);
        }
      };
      img.onerror = function () { resolve(null); };
      img.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(xml);
    });
  }

  function unlazyImages(root) {
    each(root, 'img[data-src]', function (img) {
      var real = (img.getAttribute('data-src') || '').trim();
      if (real) {
        img.setAttribute('src', real);
      }
      img.removeAttribute('data-src');
      img.classList.remove('lazy-image', 'media-pending', 'media-reserve');
    });
  }

  function isLazyPlaceholder(src) {
    return src.indexOf(LAZY_PLACEHOLDER_PREFIX) === 0;
  }

  function collectImageSources() {
    var write = document.getElementById('write') || document.body;
    if (!write) return [];
    unlazyImages(write);
    var seen = {};
    var out = [];
    each(write, 'img[src]', function (img) {
      var src = (img.getAttribute('src') || '').trim();
      if (!src || /^data:/i.test(src) || seen[src]) return;
      seen[src] = true;
      out.push(src);
    });
    return out;
  }

  function ensureLeadingTitle(box, title) {
    if (!title) return;
    var first = box.firstElementChild;
    while (first && (first.id === 'toc-nav' || first.classList.contains('toc-nav'))) {
      first = first.nextElementSibling;
    }
    if (first && first.tagName === 'H1') return;
    var h1 = box.ownerDocument.createElement('h1');
    h1.textContent = title;
    box.insertBefore(h1, box.firstChild);
  }

  function buildStyledHTML(page, title, imageMap) {
    var write = document.getElementById('write') || document.body;
    if (!write) return Promise.reject(new Error('No content container'));

    var doc = document;
    var win = window;
    var box = write.cloneNode(true);
    var hadId = write.id === 'write';
    if (hadId) write.removeAttribute('id');

    box.style.cssText = 'position: absolute; left: -100000px; top: 0; width: ' + page.text + 'px; padding: 0; margin: 0; max-width: none;';
    doc.body.appendChild(box);
    var mounted = box;

    function restoreWrite() {
      if (mounted && mounted.parentNode) mounted.parentNode.removeChild(mounted);
      if (hadId) write.id = 'write';
    }

    each(
      box,
      '.heading-anchor, .toc-hover-trigger, .toc-pin-btn, #toc-red-dot-hint, .toc-nav, .footnote-popover, .code-copy-btn, .copy-code-btn, .mermaid-zoom-btn',
      function (el) { el.remove(); }
    );
    unlazyImages(box);
    ensureLeadingTitle(box, title);

    var diagramNodes = Array.prototype.slice.call(
      box.querySelectorAll('.mermaid-image-container svg, .markmap svg, svg.markmap, .markmap-container svg')
    ).filter(function (svg, idx, arr) {
      return arr.indexOf(svg) === idx;
    });

    return Promise.all(diagramNodes.map(diagramImage)).then(function (rendered) {
      rendered.forEach(function (image, i) {
        var svg = diagramNodes[i];
        if (!image || !svg || !svg.parentNode) return;
        var img = doc.createElement('img');
        img.src = image.src;
        img.alt = '';
        img.setAttribute('data-width', String(Math.min(image.width, page.text)));
        svg.parentNode.replaceChild(img, svg);
      });

      // Convert KaTeX formulas to MathML so docxHtml writes native Word OMML equations.
      each(box, '.katex-display, .katex', function (k) {
        if (!k.isConnected) return;
        var math = k.querySelector('.katex-mathml math');
        if (!math) return;
        var eq = math.cloneNode(true);
        each(eq, 'annotation', function (a) { a.remove(); });
        if (k.classList.contains('katex-display')) {
          eq.setAttribute('display', 'block');
          var line = doc.createElement('p');
          line.style.textAlign = 'center';
          line.appendChild(eq);
          var host = k.parentNode;
          if (host && host !== box && host.textContent.trim() === k.textContent.trim() && !host.querySelector('img')) {
            host.parentNode.replaceChild(line, host);
          } else if (host) {
            host.replaceChild(line, k);
          }
        } else if (k.parentNode) {
          k.parentNode.replaceChild(eq, k);
        }
      });

      // Strip or replace images that have neither a real data URI nor preloaded bytes so docx never embeds 1x1 placeholders or crashes.
      each(box, 'img', function (img) {
        var src = (img.getAttribute('src') || '').trim();
        if (!src || isLazyPlaceholder(src)) {
          img.remove();
          return;
        }
        if (/^data:/i.test(src) || imageMap[src]) return;
        var alt = (img.getAttribute('alt') || '').trim();
        if (alt) {
          var span = doc.createElement('span');
          span.textContent = '[' + alt + ']';
          img.parentNode.replaceChild(span, img);
        } else {
          img.remove();
        }
      });

      // Remove inline alert SVGs (WPS/Pages/Quick Look show empty fallback boxes for raw SVG blips)
      // and give alert callouts a colored left accent bar matching their title color.
      each(box, '.markdown-alert-icon', function (icon) { icon.remove(); });
      var alertAccents = Array.prototype.slice.call(box.querySelectorAll('.markdown-alert')).map(function (el) {
        var title = el.querySelector('.markdown-alert-title');
        return [el, title ? win.getComputedStyle(title).color : ''];
      });

      // Snapshot computed styles before mutating elements.
      var all = [box].concat(Array.prototype.slice.call(box.querySelectorAll('*'))).filter(function (el) {
        return el.namespaceURI !== SVG_NS && el.namespaceURI !== MATH_NS;
      });
      var styles = all.map(function (el) {
        return styleOf(win, el, el === box ? null : el.parentElement);
      });
      var bars = Array.prototype.slice.call(box.querySelectorAll('blockquote')).map(function (q) {
        var bar = win.getComputedStyle(q, '::before');
        return [q, bar.width, bar.backgroundColor, parseFloat(win.getComputedStyle(q).paddingLeft) || 0];
      });

      all.forEach(function (el, i) { el.setAttribute('style', styles[i]); });
      all.forEach(function (el) {
        if (el.closest('pre') || /^(CODE|KBD|SAMP)$/.test(el.tagName)) {
          el.style.fontFamily = WORD_CODE_FONT;
        } else {
          el.style.removeProperty('font-family');
        }
      });

      alertAccents.forEach(function (a) {
        if (a[1]) a[0].style.borderLeft = '3px solid ' + a[1];
      });

      bars.forEach(function (b) {
        var width = parseFloat(b[1]) || 0;
        if (width && b[2] !== 'rgba(0, 0, 0, 0)') {
          b[0].style.borderLeft = width + 'px solid ' + b[2];
          b[0].style.paddingLeft = Math.max(0, b[3] - width) + 'px';
        }
        retag(b[0], 'section');
      });

      each(box, 'img[data-width]', function (img) {
        img.style.width = img.getAttribute('data-width') + 'px';
        img.style.margin = '0 auto';
        img.removeAttribute('data-width');
      });
      each(box, 'table, .table-scroll', function (el) {
        el.setAttribute('data-ignore-width', '');
      });
      each(box, 'a[href^="#"]', function (a) {
        a.removeAttribute('href');
      });
      [box].concat(Array.prototype.slice.call(box.querySelectorAll('[class], [id], [data-line], [data-sourcepos], [data-mermaid], [target], [rel]'))).forEach(function (el) {
        ['class', 'id', 'data-line', 'data-sourcepos', 'data-mermaid', 'target', 'rel'].forEach(function (k) {
          el.removeAttribute(k);
        });
      });

      box.style.position = '';
      box.style.left = '';
      box.style.top = '';
      box.style.width = '';
      var root = mounted = retag(box, 'section');
      var html = root.outerHTML;
      restoreWrite();
      return html;
    }).catch(function (err) {
      restoreWrite();
      throw err;
    });
  }

  function exportDocx(options) {
    options = options || {};
    var d = global.docx;
    var docxHtml = global.docxHtml;
    if (!d || !docxHtml || typeof docxHtml.htmlToContent !== 'function') {
      return Promise.reject(new Error('docx library not loaded'));
    }

    var page = options.pageSize === 'letter' ? PAGE_LETTER : PAGE_A4;
    var title = typeof options.title === 'string' ? options.title.trim() : '';
    var rawImages = options.images || {};
    var imageMap = {};
    Object.keys(rawImages).forEach(function (src) {
      try {
        var b64 = rawImages[src];
        if (typeof b64 === 'string' && b64.length > 0) {
          imageMap[src] = decodeBase64(b64);
        }
      } catch (e) {
        // Skip corrupt image entry without failing the whole export.
      }
    });

    return buildStyledHTML(page, title, imageMap).then(function (html) {
      var children = docxHtml.htmlToContent(html, {
        images: imageMap,
        onWarning: function () {}
      });
      var styles = { document: { run: { font: WORD_FONT } } };
      for (var level = 1; level <= 6; level++) {
        styles['heading' + level] = { run: { font: WORD_FONT } };
      }
      styles.title = { run: { font: WORD_FONT } };
      var doc = new d.Document({
        title: title || undefined,
        creator: 'MiaoYan',
        styles: { default: styles },
        sections: [{
          properties: {
            page: {
              size: { width: page.width, height: page.height },
              margin: { top: 1440, right: 1440, bottom: 1440, left: 1440 }
            }
          },
          children: children
        }]
      });
      return d.Packer.toBase64String(doc);
    });
  }

  global.MiaoYanWordExport = {
    collectImageSources: collectImageSources,
    exportDocx: exportDocx
  };
})(window);
