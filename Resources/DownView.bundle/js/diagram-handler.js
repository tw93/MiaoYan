/**
 * Diagram Handler (Mermaid, PlantUML, Markmap)
 */

const DiagramHandler = {
  // Performance optimization: cache rendered diagram content hashes
  _renderedHashes: new Map(),

  createLoadingIndicator(diagramType) {
    const loader = document.createElement('div');
    loader.className = 'diagram-loading';
    loader.innerHTML = `<span style="opacity: 0.6; font-size: 12px;">Rendering ${diagramType}...</span>`;
    loader.style.cssText = 'padding: 10px; text-align: center; color: var(--text-color);';
    return loader;
  },

  showError(loader, message) {
    loader.innerHTML = `<span style="opacity: 0.5; font-size: 12px; color: #f44;">${message}</span>`;
    setTimeout(() => loader.remove(), 2000);
  },

  initializeAll() {
    const isDark = this.isDarkMode();

    window.ThemeConfig?.applyCSSVariables?.(isDark);

    this.initializeMermaid();
    this.initializePlantUML();
    this.initializeMarkmap();
    this.updateContainerStyles();
  },

  // Simple hash function for content comparison
  _simpleHash(str) {
    let hash = 0;
    for (let i = 0; i < str.length; i++) {
      hash = ((hash << 5) - hash) + str.charCodeAt(i);
      hash |= 0; // Convert to 32bit integer
    }
    return hash;
  },

  // Cache for SVG content to support zero-delay re-rendering
  _svgCache: new Map(),

  async initializeMermaid() {
    if (!window.mermaid) return;

    const isDark = this.isDarkMode();
    const config = window.ThemeConfig?.getMermaidConfig(isDark) || {};

    mermaid.initialize(config);

    const mermaidElements = document.querySelectorAll('.language-mermaid');

    const renderPromises = Array.from(mermaidElements).map(async (element) => {
      if (element.dataset.processed === 'true') return;

      const content = element.dataset.mermaidSource || element.textContent || '';
      if (!content.trim()) return;
      // The source, kept for drawing the diagram again in the other theme.
      element.dataset.mermaidSource = content;

      // Light and dark draw the same source differently.
      const hash = this._simpleHash((isDark ? 'dark:' : 'light:') + content);

      // 1. Check Cache
      if (this._svgCache.has(hash)) {
        element.innerHTML = this._svgCache.get(hash);
        element.dataset.mermaidRendered = 'true';
        element.setAttribute('data-processed', 'true');
        return;
      }

      // 2. Render fresh
      const elementId = 'mermaid-' + Math.random().toString(36).substr(2, 9);
      const loader = this.createLoadingIndicator('Mermaid diagram');
      if (!element.querySelector('svg')) element.parentNode.insertBefore(loader, element);
      // Mermaid measures its labels where it draws, so it draws in an empty
      // copy of the block, as wide as the page: left to itself it measured
      // other label sizes, and a gantt chart takes its width from there.
      const bench = (element.closest('pre') || element).cloneNode(false);
      const stage = element.cloneNode(false);
      for (const copy of [bench, stage]) copy.removeAttribute('id');
      // Neither a diagram waiting to be drawn nor one to draw again.
      stage.setAttribute('data-processed', 'true');
      delete stage.dataset.mermaidSource;
      bench.appendChild(stage);
      bench.style.cssText = 'position:absolute;top:0;left:0;right:0;visibility:hidden';
      (element.closest('.heti') || document.body).appendChild(bench);

      try {
        const { svg } = await mermaid.render(elementId, content, stage);
        this._svgCache.set(hash, svg);
        element.innerHTML = svg;
        element.dataset.mermaidRendered = 'true';
        element.setAttribute('data-processed', 'true');
      } catch (error) {
        console.error('Mermaid rendering failed:', error);
        // Keep the original fenced-block source in place; do not inject verbose error HTML
        // into the DOM (it leaks into PDF exports and prints).
        element.textContent = content;
        element.dataset.mermaidRendered = 'failed';
        element.setAttribute('data-processed', 'true');
        const pre = element.closest('pre');
        if (pre) {
          pre.classList.add('mermaid-source-fallback');
        }
      } finally {
        bench.remove();
        if (loader.parentNode) {
          loader.remove();
        }
      }
    });

    await Promise.all(renderPromises);
  },

  initializePlantUML() {
    if (typeof window.plantumlEncoder === 'undefined') {
      console.warn('PlantUML encoder not loaded, retrying...');
      setTimeout(() => this.initializePlantUML(), 500);
      return;
    }

    const plantumlElements = document.querySelectorAll('.language-plantuml');
    plantumlElements.forEach(code => {
      if (code.dataset.processed === 'true') return;
      this.processPlantumlElement(code);
    });
  },

  // Drops `skinparam name value` lines and whole `skinparam name { ... }`
  // blocks, nested ones too; with only a block's first line gone, the rest of
  // it was a syntax error. A block never closed loses its first line alone.
  withoutSkinparams(source) {
    const lines = source.split('\n');
    const kept = [];
    for (let i = 0; i < lines.length; i++) {
      if (!/^\s*skinparam\s/i.test(lines[i])) {
        kept.push(lines[i]);
        continue;
      }
      let depth = 0;
      for (let end = i; end < lines.length; end++) {
        depth += (lines[end].match(/\{/g) || []).length - (lines[end].match(/\}/g) || []).length;
        if (depth <= 0) {
          i = end;
          break;
        }
      }
    }
    return kept.join('\n');
  },

  // The server URL for a PlantUML block drawn in the given theme.
  plantumlImageURL(code, isDark) {
    let plantumlContent = code.dataset.originalContent || code.innerText;
    const skinparams = window.ThemeConfig?.getPlantUMLSkinparams(isDark) || '';

    // Strip existing skinparam directives before injecting the themed preset
    plantumlContent = skinparams + '\n' + this.withoutSkinparams(plantumlContent);

    return 'https://www.plantuml.com/plantuml/svg/~1' + window.plantumlEncoder.encode(plantumlContent);
  },

  processPlantumlElement(code) {
    // A retheme still waiting on its image no longer applies to this block.
    code._plantumlRetheme = null;
    const existingImage = code.parentNode.querySelector('.plantuml-image');
    if (existingImage) existingImage.remove();

    const existingLoader = code.parentNode.querySelector('.diagram-loading');
    if (existingLoader) existingLoader.remove();

    const loader = this.createLoadingIndicator('PlantUML diagram');
    code.parentNode.insertBefore(loader, code);

    const image = document.createElement('img');
    image.className = 'plantuml-image';
    image.loading = 'lazy';

    const isDark = this.isDarkMode();
    image.src = this.plantumlImageURL(code, isDark);

    image.onload = () => {
      loader.remove();
      this.stylePlantumlImage(image, code, isDark);
    };

    image.onerror = () => {
      console.warn('PlantUML image failed to load, showing code block instead');
      this.showError(loader, 'Failed to load diagram');
      code.style.display = 'block';
      image.style.display = 'none';
    };

    code.parentNode.insertBefore(image, code);
    code.style.display = 'none';

    if (!code.dataset.originalContent) {
      code.dataset.originalContent = code.innerText;
    }

    code.dataset.processed = 'true';
  },

  stylePlantumlImage(image, code, isDark) {
    code.style.display = 'none';
    image.style.display = 'block';
    image.style.maxWidth = '100%';
    image.style.width = 'auto';
    image.style.height = 'auto';
    image.style.margin = '0 auto';

    if (image.parentNode) {
      image.parentNode.classList.add('plantuml-container');
    }
  },

  // Draws the diagrams already on the page again in the current theme:
  // Mermaid, PlantUML and Markmap bake their palette into what they draw.
  retheme() {
    document.querySelectorAll('.language-mermaid[data-mermaid-source]').forEach((element) => {
      // One already drawn stays until it is drawn again, or its source showed
      // for a moment at every change of theme.
      if (!element.querySelector('svg')) element.textContent = element.dataset.mermaidSource;
      element.removeAttribute('data-processed');
      delete element.dataset.mermaidRendered;
      element.closest('pre')?.classList.remove('mermaid-source-fallback');
    });
    this.initializeMermaid();
    document.querySelectorAll('code.language-plantuml[data-processed="true"]').forEach((code) => {
      this.rethemePlantumlElement(code);
    });
    let markmapChanged = false;
    document.querySelectorAll('.language-markmap[data-markmap-source]').forEach((element) => {
      if (element.dataset.markmapRendered !== 'true') return;
      element.textContent = element.dataset.markmapSource;
      delete element.dataset.markmapRendered;
      delete element.dataset.markmapShown;
      delete element.dataset.markmapFailed;
      markmapChanged = true;
    });
    if (markmapChanged) this.renderMarkmap();
  },

  // A diagram already on screen stays until its redrawn image has loaded,
  // and stays for good if that request fails (offline, server error), so a
  // theme switch never turns a drawn diagram back into source text. A block
  // with nothing drawn yet (still loading lazily, or failed before) is
  // processed as on first load.
  rethemePlantumlElement(code) {
    const shown = code.parentNode?.querySelector('.plantuml-image');
    const isDrawn = shown && shown.complete && shown.naturalWidth > 0 && shown.style.display !== 'none';
    if (!isDrawn) {
      this.processPlantumlElement(code);
      return;
    }
    const isDark = this.isDarkMode();
    const replacement = document.createElement('img');
    replacement.className = 'plantuml-image';
    code._plantumlRetheme = replacement;
    replacement.onload = () => {
      if (code._plantumlRetheme !== replacement || !shown.isConnected) return;
      code._plantumlRetheme = null;
      shown.replaceWith(replacement);
      this.stylePlantumlImage(replacement, code, isDark);
    };
    replacement.onerror = () => {
      if (code._plantumlRetheme === replacement) code._plantumlRetheme = null;
      console.warn('PlantUML image failed to load in the new theme, keeping the current one');
    };
    replacement.src = this.plantumlImageURL(code, isDark);
  },

  initializeMarkmap() {
    const markMapElements = document.querySelectorAll('.language-markmap');
    if (!markMapElements || markMapElements.length === 0) return;

    markMapElements.forEach((element) => {
      this.processMarkmapElement(element);
    });

    // Add delay to ensure DOM is fully ready
    setTimeout(() => {
      this.renderMarkmap();
    }, 100);
  },

  processMarkmapElement(element) {
    // The PDF export prints the preview's own HTML, so its maps arrive drawn
    // and are left as they are. One saved while it was still settling never
    // gets its shown mark and would hold the export until its wait ran out,
    // so it is drawn again from its source.
    if (element.querySelector('svg')) {
      if (element.dataset.markmapShown === 'true' || !element.dataset.markmapSource) return;
      element.textContent = element.dataset.markmapSource;
      delete element.dataset.markmapRendered;
    }
    if (!element.dataset.markmapSource) element.dataset.markmapSource = element.textContent;

    element.style.visibility = 'hidden';
    element.style.overflow = 'visible';
    element.style.minHeight = 'var(--markmap-height)';
    element.style.height = 'var(--markmap-height)';
    element.style.maxHeight = 'none';
    element.style.pointerEvents = 'none';
    element.style.textAlign = 'center';
    element.style.lineHeight = '1';
    element.style.boxSizing = 'border-box';
  },

  renderMarkmap() {
    if (!window.markmap?.autoLoader || typeof window.markmap.autoLoader.render !== 'function') {
      setTimeout(() => this.renderMarkmap(), 100);
      return;
    }

    const autoLoader = window.markmap.autoLoader;
    requestAnimationFrame(() => {
      requestAnimationFrame(() => {
        const markMapElements = document.querySelectorAll('.language-markmap');
        markMapElements.forEach((element) => {
          if (element.dataset.markmapRendered === 'true' || element.querySelector('svg')) {
            return;
          }

          const loader = this.createLoadingIndicator('Markmap');
          element.parentNode.insertBefore(loader, element);

          try {
            autoLoader.render(element);
            element.dataset.markmapRendered = 'true';
            loader.remove();

            // Set SVG height after rendering
            setTimeout(() => {
              const svg = element.querySelector('svg');
              if (svg) {
                const containerHeight = parseInt(element.style.height) || 450;
                const svgHeight = Math.max(containerHeight - 16, 400);
                svg.style.height = svgHeight + 'px';
                svg.style.width = '100%';
                svg.style.overflow = 'visible';

                if (element.markmap && typeof element.markmap.fit === 'function') {
                  element.markmap.fit();
                }
                this.markWhenSettled(element, svg);

                element.classList.add('markmap');
                element.style.visibility = 'visible';
              } else {
                element.dataset.markmapFailed = 'true';
              }
            }, 150);
          } catch (error) {
            element.dataset.markmapFailed = 'true';
            console.error('Failed to render markmap block', error);
            this.showError(loader, 'Failed to render Markmap');
          }
        });
      });
    });
  },

  // Exports wait for data-markmap-shown, so it goes on only once d3 has no
  // transition left on the map: fit() resolves early when a later fit
  // interrupts it, and an export then caught links and labels still growing.
  markWhenSettled(element, svg, waited = 0) {
    const moving = svg.__transition || Array.from(svg.querySelectorAll('*')).some((node) => node.__transition);
    if (!moving || waited >= 3000) {
      element.dataset.markmapShown = 'true';
      return;
    }
    setTimeout(() => this.markWhenSettled(element, svg, waited + 50), 50);
  },

  updateContainerStyles() {
    document.querySelectorAll('pre').forEach(pre => {
      if (pre.querySelector('.plantuml-image')) pre.classList.add('plantuml-image-container');
      if (pre.querySelector('.language-mermaid')) pre.classList.add('mermaid-image-container');
      if (pre.querySelector('.language-markmap')) pre.classList.add('markmap-image-container');
    });
  },

  // Slides: reveal's markdown names a fenced block by its bare language
  // (code.mermaid), where the preview's renderer writes language-mermaid,
  // so the slide blocks take the preview's class and are drawn the same way.
  initializeForPPT() {
    document.querySelectorAll('.reveal pre code.mermaid, .reveal pre code.plantuml').forEach((code) => {
      code.classList.add(code.classList.contains('mermaid') ? 'language-mermaid' : 'language-plantuml');
    });
    this.initializeMarkmapForPPT();
    this.initializeMermaid();
    this.initializePlantUML();
    // Every diagram now carries the marker it is waited on by. reveal says
    // isReady() a timer before its ready event, which runs this, so the
    // deck's PDF waits for this flag too.
    this.slidesInitialized = true;
  },

  initializeMarkmapForPPT() {
    // markmap's own loader draws a slide's ```markmap block (code.markmap);
    // with the preview's class the export's diagram wait counts it.
    document.querySelectorAll('.reveal pre code.markmap').forEach((code) => {
      code.classList.add('language-markmap');
    });
    let markMapList = document.querySelectorAll('.language-markmap');

    // Fallback: inspect generic code blocks for ```markmap fences
    if (markMapList.length === 0) {
      const codeBlocks = document.querySelectorAll('pre code');
      codeBlocks.forEach(block => {
        const text = block.textContent || '';
        if (text.trim().startsWith('markmap') || text.includes('```markmap')) {
          block.classList.add('language-markmap');
        }
      });
      markMapList = document.querySelectorAll('.language-markmap');
    }

    markMapList.forEach((item, i) => {
      this.processMarkmapForPPT(item, i);
    });
  },

  processMarkmapForPPT(item, index) {
    const markMapName = 'markmap-' + index;
    const markMapChildClass = '.' + markMapName + ' .markmap';

    let heightAttr = item.textContent.match(/\<\!\-\-markmap-height\=(\S*)\-\-\>/);

    const content = item.textContent || '';
    const lines = content.split('\n').filter(line => line.trim());
    const maxDepth = Math.max(0, ...lines.map(line => {
      const match = line.match(/^(\s*)([-*+]|\d+\.)/);
      return match ? Math.floor(match[1].length / 2) : 0;
    }));

    let autoHeight = Math.min(400, Math.max(250, 250 + maxDepth * 30 + lines.length * 15));
    let height = autoHeight + 'px';

    if (heightAttr && heightAttr.length > 0 && !isNaN(heightAttr[1])) {
      height = heightAttr[1] + 'px';
    }

    item.classList.add('markmap');
    item.classList.add(markMapName);
    this.markSlideMapWhenDrawn(item);

    setTimeout(() => {
      const markMapItem = document.querySelector('.' + markMapName);
      if (markMapItem) {
        markMapItem.style.maxHeight = height;
        markMapItem.style.height = height;

        setTimeout(() => {
          const markMapItemChild = document.querySelector(markMapChildClass);
          if (markMapItemChild) {
            markMapItemChild.style.height = height;

            if (window.markmap && markMapItemChild.markmap) {
              markMapItemChild.markmap.fit();
            }
          }
        }, 50);
      }
    }, 10);
  },

  // The deck's PDF waits for every map's data-markmap-shown, which the
  // preview sets in renderMarkmap. A slide's map is drawn by markmap's loader,
  // so it is marked here once its nodes are in and d3 has settled, and one
  // that never draws (a block the fallback above took for a map) is marked
  // failed, or the export would wait out its whole timeout.
  markSlideMapWhenDrawn(item, since = Date.now()) {
    const svg = item.querySelector('svg');
    if (svg && svg.querySelector('.markmap-node')) {
      this.markWhenSettled(item, svg);
      return;
    }
    if (Date.now() - since >= 5000) {
      item.dataset.markmapFailed = 'true';
      return;
    }
    setTimeout(() => this.markSlideMapWhenDrawn(item, since), 50);
  },

  isDarkMode() {
    // Delegate to ThemeConfig for consistent dark mode detection
    return !!window.ThemeConfig?.isDarkMode?.();
  }
};

window.DiagramHandler = DiagramHandler;
