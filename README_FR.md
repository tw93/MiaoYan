<div align="center">
  <a href="https://miaoyan.app/" target="_blank"><img src="https://raw.githubusercontent.com/tw93/MiaoYan/main/Resources/app.icon/Assets/43.png" width="138" /></a>
  <h1>MiaoYan</h1>
  <p><b>Une app Mac native pour vos notes Markdown locales</b></p>
  <p>MiaoYan vient du chinois 妙言, des mots au-delà des mots.</p>
  <p><a href="README.md">English</a> · <a href="README_CN.md">中文</a> · <a href="README_TW.md">繁體</a> · <a href="README_JA.md">日本語</a> · <a href="README_KR.md">한국어</a> · <a href="README_DE.md">Deutsch</a> · Français</p>
  <a href="https://x.com/HiTw93" target="_blank"><img alt="Twitter Follow" src="https://img.shields.io/badge/follow-Tw93-red?style=flat-square&logo=x"></a>
  <a href="https://t.me/+9f9gf4ZrFSQ2OWVl" target="_blank"><img alt="Telegram" src="https://img.shields.io/badge/chat-Telegram-blueviolet?style=flat-square&logo=Telegram"></a>
  <a href="https://github.com/tw93/MiaoYan/releases" target="_blank"><img alt="GitHub Downloads" src="https://img.shields.io/github/downloads/tw93/MiaoYan/total.svg?style=flat-square"></a>
  <a href="https://github.com/tw93/MiaoYan/commits" target="_blank"><img alt="GitHub Commit Activity" src="https://img.shields.io/github/commit-activity/m/tw93/MiaoYan?style=flat-square"></a>
  <a href="https://github.com/tw93/MiaoYan/issues?q=is%3Aissue+is%3Aclosed" target="_blank"><img alt="GitHub Closed Issues" src="https://img.shields.io/github/issues-closed/tw93/MiaoYan.svg?style=flat-square"></a>
  <img alt="macOS 12.0+" src="https://img.shields.io/badge/macOS-12.0%2B-orange?style=flat-square">
</div>

<img src="https://miaoyan.app/assets/shots/readme-en.webp?v=20261106" width="900" alt="MiaoYan sur Mac, iPad et iPhone" />

## Fonctionnalités

- **Local d'abord** : les notes sont des fichiers Markdown dans le dossier de votre choix, sans collecte de données, et iCloud Drive ou Nutstore assure la synchronisation entre appareils
- **Épuré** : dossiers, notes et éditeur sur trois colonnes, avec mode sombre et sans système d'extensions à maintenir
- **Natif** : écrit en Swift 6, plus léger qu'un wrapper web, avec défilement synchronisé à 60 fps dans l'aperçu divisé et aperçu macOS Finder Quick Look intégré pour les fichiers `.md`
- **Bien équipé** : recherche plein texte SQLite FTS5 avec filtres `#tag` et `todo:`, ouverture rapide (`⇧⌘O`), table des matières ancrable (`⌘5`), wikilinks et liens retour, LaTeX, Mermaid/PlantUML/Markmap, historique des versions avec diff en ligne, mise en forme automatique, présentations PPT, envoi d'images natif vers S3 / Cloudflare R2, export Word (`.docx`) / PDF / HTML hors ligne / PNG et import depuis Notion, Roam, Logseq et Bear
- **Partout** : les apps iPhone et iPad sont sur l'[App Store](https://apps.apple.com/app/miaoyan/id6759252269), un seul déblocage couvre aussi le Mac, et elles ouvrent le même dossier iCloud Drive pour continuer à écrire sur téléphone et tablette, partager une note en image et en créer une depuis un widget, Siri ou Raccourcis

## Installation

Le mieux est de passer par l'App Store, cinq notes gratuites, puis un seul déblocage pour iPhone, iPad et Mac, avec mises à jour automatiques :

<a href="https://apps.apple.com/app/miaoyan/id6759252269"><img src="https://cdn.tw93.fun/uPic/C3Renh.png" width="160" alt="Télécharger sur le Mac App Store" /></a>

L'application Mac open source est aussi disponible via Homebrew (`brew install --cask miaoyan`) ou [GitHub Releases](https://github.com/tw93/MiaoYan/releases/latest) (macOS 12.0+).

## Synchronisation avec Nutstore ou d'autres services cloud

MiaoYan ne se connecte pas à WebDAV ni à des comptes cloud ; il lit et écrit uniquement dans le dossier Markdown choisi. Après l'installation, créez un dossier `MiaoYan` dans iCloud Drive, dans le répertoire synchronisé par le client de bureau Nutstore ou à l'emplacement de votre choix, puis ouvrez les Réglages (⌘,) et définissez-le comme emplacement de stockage. La synchronisation entre appareils est assurée par iCloud Drive, Nutstore, Dropbox ou un autre client.

- **iPhone** : sélectionnez le même dossier dans l'application Fichiers, et si un fournisseur n'y propose pas de dossier modifiable, utilisez iCloud Drive ou rendez le dossier disponible hors ligne au préalable
- **Vérification du dossier** : MiaoYan vérifie les accès en lecture et écriture avant de changer d'emplacement et conserve le chemin actuel si le dossier est inaccessible, sans signaler le problème comme une erreur de synchronisation de MiaoYan

## Interface en ligne de commande (CLI)

```bash
# Installation
curl -fsSL https://raw.githubusercontent.com/tw93/MiaoYan/main/scripts/install.sh | bash

# Utilisation
miao list [dossier] [--json]       # Lister les dossiers racine ou les fichiers Markdown d'un dossier
miao search <terme> [--json]       # Rechercher des notes (multi-mots, #tag, todo:)
miao tags [--json]                 # Lister les tags de la bibliothèque
miao todos [--json]                # Lister les tâches ouvertes (- [ ])
miao backlinks <titre> [--json]    # Trouver les notes pointant vers [[titre]]
miao open <titre|chemin>           # Ouvrir une note ou un dossier
miao cat <titre|chemin>            # Afficher le contenu d'une note
miao new <titre> [texte]           # Créer une nouvelle note
miao update                        # Mettre à jour le CLI
```

## Mode Éditeur et Aperçu divisé

Édition et aperçu s'affichent côte à côte. Appuyez sur `⌘\` pour basculer en mode divisé, ou ouvrez les Réglages, section Editor, et réglez Default Mode sur Split. Pourquoi pas de WYSIWYG comme Typora ? L'écriture en Markdown pur est au cœur du projet. Un WYSIWYG natif en Swift est lourd et fragile ; le mode divisé garantit une écriture concentrée tout en offrant un retour visuel instantané et fluide.

<img src="https://miaoyan.app/assets/shots/en-split-2400.webp" width="100%" alt="Mode Éditeur et Aperçu divisé" />

## Documentation

- [Présentation de MiaoYan](Resources/Initial/Introduction%20to%20MiaoYan.md) - Guide d'utilisation et raccourcis clavier
- [Guide de syntaxe Markdown](Resources/Initial/MiaoYan%20Markdown%20Syntax%20Guide.md) - Référence de syntaxe avec formules et diagrammes
- [Mode présentation PPT](Resources/Initial/MiaoYan%20PPT.md) - Guide de création de présentations avec séparateurs `---`
- [MiaoYan Agent Skill](skills/miaoyan) - Enseigne aux agents la syntaxe MiaoYan, la recherche, l'export, les pièces jointes, les présentations et le CLI
- [MiaoYan Markdown Viewer (extension Chrome)](https://chromewebstore.google.com/detail/miaoyan-markdown-viewer-r/jfbhohfabjdpiinkigocnlgkhaopnaee) ([Edge Add-ons](https://microsoftedge.microsoft.com/addons/detail/miaoyan-markdown-viewer-/bpglhpjabingekgeidcdngbadjlijnki)) - Aperçu hors ligne des fichiers `.md` locaux et des URL Markdown, avec des [outils Markdown gratuits en ligne](https://miaoyan.app/tools/)

Installez le skill officiel avec `npx skills add tw93/MiaoYan/skills/miaoyan -g`, ou dans Claude Code avec `/plugin install miaoyan --marketplace tw93/MiaoYan`.

## Soutien

- La façon la plus directe de me soutenir est d'acheter [Mole for Mac](https://mole.fit), mon application de nettoyage pour Mac
- Si MiaoYan vous est utile, laissez une étoile, [partagez-le](https://x.com/intent/tweet?url=https://github.com/tw93/MiaoYan&text=MiaoYan%20-%20Une%20app%20Mac%20native%20pour%20vos%20notes%20Markdown%20locales) ou ouvrez une issue ou une PR
- J'ai deux chats, TangYuan et Coke. Si MiaoYan vous apporte satisfaction, vous pouvez leur offrir de la <a href="https://cats.tw93.fun?name=MiaoYan" target="_blank">pâtée 🥩</a>

Ces personnes l'ont déjà fait 🐱

<a href="https://cats.tw93.fun?name=MiaoYan"><img src="https://raw.githubusercontent.com/tw93/sponsors/main/assets/sponsors.svg" width="1000" loading="lazy" /></a>

## Remerciements

- [glushchenko/fsnotes](https://github.com/glushchenko/fsnotes) - Référence initiale pour la structure du projet
- [stackotter/swift-cmark-gfm](https://github.com/stackotter/swift-cmark-gfm) - Analyseur Markdown en Swift
- [simonbs/Prettier](https://github.com/simonbs/Prettier) - Outils de formatage Markdown
- [raspu/Highlightr](https://github.com/raspu/Highlightr) - Coloration syntaxique
- [hakimel/reveal.js](https://github.com/hakimel/reveal.js) - Moteur de présentation PPT

## Licence

MIT License
