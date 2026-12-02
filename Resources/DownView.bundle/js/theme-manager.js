/**
 * Theme Manager
 */

const ThemeConfig = {
  // Use theme-config.js as single source of truth
  getThemeColors(isDark = false) {
    return window.ThemeColors.getThemeColors(isDark);
  },

  isDarkMode() {
    return document.documentElement.classList.contains('darkmode');
  },

  getMermaidConfig(isDark = false) {
    const config = window.ThemeColors.getMermaidConfig(isDark);

    // Apply CSS variables for backward compatibility
    const themeColors = this.getThemeColors(isDark);
    this.applyCSSVariables(isDark, {
      diagramBg: themeColors.diagramBg,
      textColor: themeColors.textColor,
      nodeBackground: themeColors.primaryColor,
      clusterBackground: themeColors.secondaryColor,
      borderColor: isDark ? '#E7E9EA' : '#262626',
      lineColor: themeColors.lineColor
    });

    return config;
  },

  applyCSSVariables(isDark = false, overrides = {}) {
    if (typeof document === 'undefined') {
      return;
    }

    const root = document.documentElement;
    if (!root) {
      return;
    }

    const themeColors = this.getThemeColors(isDark);
    const diagramBg = overrides.diagramBg ?? themeColors.diagramBg ?? themeColors.background;
    const textColor = overrides.textColor ?? themeColors.textColor;
    const nodeBackground = overrides.nodeBackground ?? themeColors.primaryColor;
    const clusterBackground = overrides.clusterBackground ?? themeColors.secondaryColor;
    const borderColor = overrides.borderColor ?? (isDark ? '#E7E9EA' : '#262626');
    const lineColor = overrides.lineColor ?? themeColors.lineColor;
    const edgeLabelBackground = overrides.edgeLabelBg ?? nodeBackground;

    const setVar = (name, value) => {
      if (value === undefined || value === null) {
        root.style.removeProperty(name);
      } else {
        root.style.setProperty(name, value);
      }
    };

    setVar('--mermaid-diagram-bg', diagramBg);
    setVar('--mermaid-text-color', textColor);
    setVar('--mermaid-node-bg', nodeBackground);
    setVar('--mermaid-cluster-bg', clusterBackground);
    setVar('--mermaid-border-color', borderColor);
    setVar('--mermaid-line-color', lineColor);
    setVar('--mermaid-edge-label-bg', edgeLabelBackground);
  },

  getPlantUMLSkinparams(isDark = false) {
    return window.ThemeColors.getPlantUMLSkinparams(isDark);
  },

  // Switches the page between light and dark in place, as the system
  // appearance changes: every element the template marks (html, body and
  // #write), the diagram variables, and diagrams drawn in the old palette,
  // so the reader keeps their place instead of the page loading again.
  applyTheme(isDark) {
    [document.documentElement, document.body, document.querySelector('.markdown-body')].forEach((el) => {
      if (el) el.classList.toggle('darkmode', isDark);
    });
    this.applyCSSVariables(isDark);
    window.DiagramHandler?.retheme?.();
  },

  // Dark HTML exported by 4.11 and earlier loads this file from
  // cdn.miaoyan.app and calls this before rendering; without it those saved
  // pages threw and lost code colours, math and diagrams.
  applyDarkModeStyles() {
    [document.documentElement, document.body, document.querySelector('.markdown-body')].forEach((el) => {
      if (el) el.classList.add('darkmode');
    });
    this.applyCSSVariables(true);
  }
};

window.ThemeConfig = ThemeConfig;
