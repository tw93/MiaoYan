'use strict';

// Payroom's HTML. Server-rendered with no client framework: range and currency
// are plain links, and every value from Apple or a reviewer goes through esc().

const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

const CSS = `
:root{color-scheme:light;--bg:#f9f8f4;--panel:#ffffff;--panel-2:#ebe9e1;--panel-3:#f7f6f2;--ink:#363433;--heading:#3d3d3a;--muted:#504e49;--subtle:#6b6a64;--stone:#8a877f;--line:#eeece4;--line-faint:#f3f1ea;--border-card:#eeece5;--accent:#144A74;--accent-soft:#ECF3FA;--chart-payment:#144A74;--chart-traffic:#3C6B52;--danger:#9f3f2f;--delta-up:#9f3f2f;--delta-down:#3C6B52;--warn-bg:#fbf5ee;--warn-line:#ece0d1;--serif:Charter,Georgia,"Times New Roman",serif;--sans:-apple-system,BlinkMacSystemFont,"Segoe UI","PingFang SC",sans-serif;font-family:var(--sans)}
*{box-sizing:border-box}
:where(body *){scrollbar-width:thin;scrollbar-color:rgba(120,113,108,.45) transparent}
html{-webkit-text-size-adjust:100%}
body{margin:0;background:var(--bg);color:var(--ink);min-height:100vh;-webkit-font-smoothing:antialiased;-moz-osx-font-smoothing:grayscale;font-variant-numeric:tabular-nums}
a{color:inherit}
h1,h2,h3,p{margin:0}
h1,h2{font-family:var(--serif);color:var(--heading)}
h1{font-size:34px;line-height:1.05;letter-spacing:0}
h2{font-size:20px;line-height:28px;letter-spacing:0}
h3{font-size:14px;font-weight:650;color:var(--muted)}
.topbar{display:flex;flex-wrap:nowrap;align-items:center;gap:20px;max-width:1600px;margin-inline:auto;padding:26px clamp(18px,4vw,54px) 8px}
.brand{display:flex;align-items:center;gap:10px;min-width:0}
.sync{display:none}
.window-note{color:var(--subtle);font-size:11px;font-style:normal}
.filters{display:flex;flex-wrap:wrap;justify-content:flex-end;align-items:center;gap:10px 12px;margin-left:auto;min-width:0}
.switch{display:inline-flex;align-items:center;min-height:30px;padding:2px;gap:2px;overflow:hidden;border:1px solid var(--border-card);border-radius:8px;background:var(--panel)}
.switch a,.switch button{display:inline-flex;align-items:center;justify-content:center;min-height:24px;padding:0 10px;border:0;border-radius:6px;background:transparent;color:var(--muted);font:inherit;font-size:11px;font-weight:650;letter-spacing:.02em;text-decoration:none;white-space:nowrap;cursor:pointer;touch-action:manipulation;transition:background-color .12s ease-out,color .12s ease-out}
.switch a:hover,.switch button:hover{color:var(--accent)}
.switch a[aria-current=true],.switch button[aria-pressed=true]{background:var(--accent-soft);color:var(--accent);font-weight:750}
.switch button:focus,.switch button:focus-visible{outline:none}
.month{margin:0}
.month select:focus,.month select:focus-visible,.compact-select:focus,.compact-select:focus-visible{outline:none}
.month select,.compact-select{appearance:none;-webkit-appearance:none;min-height:30px;border:1px solid var(--border-card);border-radius:8px;padding:0 26px 0 10px;background-color:var(--panel);background-image:url("data:image/svg+xml;charset=utf-8,%3Csvg xmlns='http://www.w3.org/2000/svg' width='10' height='6' viewBox='0 0 10 6'%3E%3Cpath d='M1 1l4 4 4-4' fill='none' stroke='%236b6a64' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'/%3E%3C/svg%3E");background-repeat:no-repeat;background-position:right 8px center;color:var(--muted);font:inherit;font-size:11px;font-weight:650;cursor:pointer}
.month select{width:62px}
.month select[data-active=true]{width:70px;background-color:var(--accent-soft);border-color:var(--accent-soft);color:var(--accent);font-weight:750}
main{max-width:1600px;margin-inline:auto;padding:12px clamp(18px,4vw,54px) 42px;display:grid;gap:12px}
.metrics{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:12px}
.metric,.panel,.note{background:var(--panel);border:1px solid var(--border-card);border-radius:10px}
.metric{min-height:126px;padding:16px;display:grid;align-content:space-between;gap:10px;min-width:0}
.metric>span,.metric>em,.head p{color:var(--muted);font-style:normal;font-size:13px;line-height:1.45}
.metric strong{color:var(--ink);font-family:var(--serif);font-size:28px;line-height:1.12;white-space:nowrap}
.metric>em,.mini em{white-space:nowrap;overflow-x:auto;min-width:0;max-width:100%;scrollbar-width:none}
.metric>em::-webkit-scrollbar,.mini em::-webkit-scrollbar{display:none}
.delta-up{color:var(--delta-up);font-weight:600}
.delta-down{color:var(--delta-down);font-weight:600}
.panel{padding:18px;display:grid;gap:16px;min-width:0;align-content:start}
.board{display:grid;grid-template-columns:repeat(12,minmax(0,1fr));gap:12px}
.board>.panel{grid-column:span 12}
@media (min-width:1081px){.board>.panel.span-4{grid-column:span 4}.board>.panel.span-5{grid-column:span 5}.board>.panel.span-6{grid-column:span 6}.board>.panel.span-7{grid-column:span 7}.board>.panel.span-8{grid-column:span 8}.board>.panel.span-12{grid-column:span 12}}
.foldable{display:grid;gap:10px;min-width:0;align-content:start}
.foldable:not(.open) .more{display:none}
.more-btn{justify-self:start;min-height:28px;padding:0;border:0;background:none;color:var(--accent);font:inherit;font-size:13px;font-weight:600;cursor:pointer}
.foldable.open .more-btn{display:none}
.scroll{max-width:100%;overflow-x:auto;overscroll-behavior-x:contain;-webkit-overflow-scrolling:touch}
table{width:100%;border-collapse:collapse;font-size:13px;line-height:18px}
th,td{min-width:60px;padding:7px 0 7px 16px;text-align:right;vertical-align:middle;white-space:nowrap}
th{color:var(--muted);font-size:11px;font-weight:700;border-bottom:1px solid var(--line)}
td{border-bottom:1px solid var(--line-faint)}
tbody tr:last-child td{border-bottom:0}
th:first-child,td:first-child{width:100%;min-width:0;text-align:left;padding-left:0;white-space:normal}
td.refund{color:var(--danger)}
td small{color:var(--subtle);font-size:12px}
.note{color:var(--muted);font-size:13px;line-height:1.5;padding:12px 16px;background:var(--warn-bg);border-color:var(--warn-line)}
.note div+div{margin-top:4px}
.line,.empty{color:var(--muted);font-size:13px;line-height:1.5}
.head{display:grid;grid-template-columns:minmax(0,1fr) auto;align-items:center;column-gap:16px;row-gap:4px}
.head>div:not([class]){display:contents}
.head>div:not([class])>h2{grid-column:1;grid-row:1;justify-self:start}
.head>div:not([class])>p{grid-column:1/-1;grid-row:2;justify-self:start}
.head>.switch,.head>.readout{grid-column:2;grid-row:1;justify-self:end;align-self:center}
.readout{color:var(--subtle);font-size:12px;white-space:nowrap}
.chart-frame{position:relative;display:flex;height:240px;padding:36px 8px 0;gap:0;background:var(--panel-3);border:0;border-radius:7px;overflow:hidden}
.chart-col{position:relative;flex:1 1 0;min-width:0;display:grid;grid-template-rows:var(--up) var(--down) 24px;justify-items:center}
.chart-up,.chart-down{position:relative;width:100%;display:flex;justify-content:center}
.chart-up{align-items:flex-end}
.chart-down{align-items:flex-start;border-top:1px solid color-mix(in srgb,var(--ink) 16%,transparent)}
.chart-bar{display:block;width:min(52%,26px);min-width:1px;border-radius:2px 2px 0 0;background:color-mix(in srgb,var(--chart-payment) 18%,transparent)}
.chart-bar.refund{border-radius:0 0 2px 2px;background:color-mix(in srgb,var(--danger) 50%,transparent)}
.chart-rel-dot{position:absolute;top:6px;left:50%;transform:translateX(-50%);width:6px;height:6px;border-radius:50%;background:var(--chart-traffic);pointer-events:none}
.aso-split{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:22px 28px;align-items:start}
.aso-split>*{min-width:0}
@media (min-width:1081px){.aso-split>:nth-child(2){padding-left:28px;border-left:1px solid var(--line)}}
@media (max-width:1080px){.aso-split{grid-template-columns:minmax(0,1fr)}}
.chart-value{position:absolute;left:50%;transform:translateX(-50%);padding-bottom:3px;color:var(--subtle);font-size:11px;line-height:1.2;text-align:center;white-space:nowrap}
.chart-tick{align-self:center;display:flex;justify-content:center;width:0;overflow:visible;color:var(--subtle);font-size:12px;white-space:nowrap}
.chart-col:first-child .chart-tick{justify-content:flex-start;width:100%}
.chart-col:last-child .chart-tick{justify-content:flex-end;width:100%}
.chart-line{position:absolute;top:36px;left:8px;right:8px;width:calc(100% - 16px);pointer-events:none;overflow:visible}
.chart-frame.visits .chart-bar{background:color-mix(in srgb,var(--chart-traffic) 20%,transparent)}
.review{padding:10px 0}
.review+.review{border-top:1px solid var(--line)}
.review .top{display:flex;flex-wrap:wrap;gap:2px 10px;font-size:13px}
.review .stars{color:var(--accent)}
.review .meta{color:var(--subtle);font-size:12px}
.review p{margin-top:4px;font-size:13px;line-height:1.5;color:var(--muted);white-space:pre-wrap;overflow-wrap:anywhere}
.range-select{display:none}
.pace-panel{align-content:space-between}
.pace{display:grid;grid-template-columns:96px minmax(0,1fr);gap:14px 18px;align-items:center}
.ring{position:relative;width:96px;height:96px}
.ring svg{display:block;transform:rotate(-90deg)}
.ring div{position:absolute;inset:0;display:grid;place-content:center;text-align:center}
.ring strong{font-family:var(--serif);font-size:20px;line-height:1.1;color:var(--ink)}
.ring small{color:var(--subtle);font-size:11px}
.mini{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:10px}
.pace-panel .mini{grid-template-columns:repeat(2,minmax(0,1fr))}
.mini article{position:relative;min-height:92px;padding:12px;border-radius:7px;background:var(--panel-3);display:grid;align-content:start;gap:6px;min-width:0}
.mini article>span{color:var(--muted);font-size:12px;font-weight:700;line-height:1.35}
.mini article>em{color:var(--subtle);font-size:12px;font-style:normal;line-height:1.35}
.mini strong{color:var(--ink);font-family:var(--serif);font-size:22px;line-height:1.2;white-space:nowrap}
.mini-spark{position:absolute;top:36px;right:12px;width:56px;height:20px;overflow:visible;pointer-events:none}
.mini-spark polyline{fill:none;stroke:var(--chart-payment);stroke-width:1.5;stroke-linejoin:round;stroke-linecap:round;vector-effect:non-scaling-stroke}
.mini-spark .spark-prev{stroke:var(--subtle);stroke-dasharray:2 2;opacity:.7}
.cumulative{border-top:1px solid var(--line);padding-top:12px;display:grid;gap:6px}
.cumulative svg{display:block;width:100%;height:96px}
.legend{display:flex;flex-wrap:wrap;gap:4px 18px;color:var(--muted);font-size:12px}
.legend i{display:inline-block;width:18px;margin-right:6px;vertical-align:middle;border-top:2px solid var(--accent)}
.legend i.dash{border-top:2px dashed var(--subtle)}
.alert{font-size:14px;line-height:1.7;color:var(--muted)}
.alert.danger{color:var(--danger)}
.traffic-overview{display:grid;grid-template-columns:minmax(280px,1fr) minmax(280px,1fr);gap:18px 28px;align-items:stretch;border-top:1px solid var(--line);padding-top:16px}
.traffic-overview>*{min-width:0}
.traffic-mix-col{display:grid;gap:16px;align-content:start;min-width:0}
@media (min-width:1080px){.traffic-overview>.traffic-mix-col{padding-left:28px;border-left:1px solid var(--line)}.traffic-overview>.traffic-mix-col:only-child{padding-left:0;border-left:0}}
.mixes{display:grid;grid-template-columns:minmax(0,1fr);gap:18px}
.mix{display:grid;gap:10px;min-width:0;margin:0;align-content:start}
.mix-body{display:grid;grid-template-columns:132px minmax(0,1fr);gap:20px;align-items:center}
.mix svg{width:132px;height:132px;display:block}
.mix-value{font-family:var(--serif);font-size:20px;fill:var(--ink)}
.mix-note{font-size:11px;fill:var(--subtle)}
.mix ul{list-style:none;display:grid;gap:6px;min-width:0;width:100%;padding:0;margin:0}
.mix li{display:grid;grid-template-columns:10px minmax(52px,max-content) minmax(32px,1fr) max-content 40px;gap:8px;align-items:center;font-size:12px;color:var(--muted)}
.mix li i{width:10px;height:10px;border-radius:2px}
.mix li .mix-name{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:var(--ink)}
.mix li .mix-bar{display:block;height:6px;border-radius:3px;background:var(--panel-2);overflow:hidden}
.mix li .mix-bar b{display:block;height:100%;border-radius:3px}
.mix li .mix-num{text-align:right;font-variant-numeric:tabular-nums}
.sub-block{border-top:1px solid var(--line);padding-top:16px;display:grid;gap:10px;min-width:0}
.sub-head{display:flex;align-items:center;flex-wrap:wrap;gap:6px 12px;min-height:30px}
.sub-head h3{margin:0}
.sub-head h3 em{margin-left:6px;color:var(--subtle);font-size:11px;font-weight:500;font-style:normal;white-space:nowrap}
.sub-head .switch,.sub-head .compact-select{margin-left:auto}
.seo-panel[data-win="d7"] [data-w="d30"],.seo-panel[data-win="d30"] [data-w="d7"]{display:none}
.seo-panel[data-sort="clicks"] .seo-sort-table:not([data-sort-key="clicks"]),.seo-panel[data-sort="impressions"] .seo-sort-table:not([data-sort-key="impressions"]),.seo-panel[data-sort="ctr"] .seo-sort-table:not([data-sort-key="ctr"]){display:none}
.seo-split{display:grid;grid-template-columns:minmax(0,5fr) minmax(0,7fr);gap:22px 28px;align-items:stretch}
.seo-split>*{min-width:0}
.seo-keywords-col{min-width:0;padding-left:28px;border-left:1px solid var(--line)}
.seo-sort-select{display:none}
.seo-query-table{min-width:500px;table-layout:fixed}
.seo-query-table th:nth-child(1){width:38%}
.seo-query-table th:nth-child(2){width:12%}
.seo-query-table th:nth-child(3){width:12%}
.seo-query-table th:nth-child(4){width:12%}
.seo-query-table th:nth-child(5){width:12%}
.seo-query-table th:nth-child(6){width:14%}
.seo-query-cell{position:relative;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:var(--ink)}
.seo-lead-bar{position:absolute;left:0;top:50%;transform:translateY(-50%);height:18px;max-width:100%;background:color-mix(in srgb,var(--chart-traffic) 18%,transparent);border-radius:3px}
.seo-query-text{position:relative;z-index:1}
.seo-tag{color:var(--muted);font-size:12px;white-space:nowrap;display:inline-flex;align-items:center;gap:5px}
.seo-dot{width:8px;height:8px;border-radius:50%;flex:0 0 auto;background:var(--seo-dot)}
.seo-tag-high{--seo-dot:var(--delta-down)}
.seo-tag-potential{--seo-dot:#c08a2e}
.seo-tag-improve{--seo-dot:#b4632a}
.seo-tag-low{--seo-dot:var(--danger)}
.seo-tag-verify{--seo-dot:var(--stone)}
.page-cell{display:flex;align-items:baseline;gap:6px;min-width:0}
.page-name{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:var(--ink)}
.page-meta{flex:0 0 auto;color:var(--subtle);font-size:11px;white-space:nowrap}
.login-shell{min-height:100vh;display:grid;place-items:center;padding:24px}
.login-card{width:min(440px,100%);background:var(--panel);border:1px solid var(--border-card);border-radius:10px;padding:40px 36px;display:grid;gap:18px}
.login-card p{color:var(--muted);font-size:15px;line-height:1.5}
.login-card .login-error{color:var(--danger);background:#fff1ed;border:1px solid #f0c3b5;border-radius:7px;padding:10px}
.login-card input,.login-card button{width:100%;min-height:48px;font:inherit;font-size:16px;border:1px solid var(--border-card);border-radius:6px;padding:0 12px}
.login-card input{background:var(--panel);color:var(--ink)}
.login-card input::placeholder{color:var(--subtle)}
.login-card input:focus,.login-card input:focus-visible{outline:none}
.login-card button{background:var(--ink);border-color:var(--ink);color:#fffdf7;font-weight:650;cursor:pointer}
@media (max-width:1280px){.topbar{gap:14px}h1{font-size:30px}}
@media (max-width:1080px){.seo-split{grid-template-columns:minmax(0,1fr)}.seo-keywords-col{padding-left:0;border-left:0}.traffic-overview{grid-template-columns:minmax(0,1fr)}.pace-panel .mini{grid-template-columns:repeat(auto-fit,minmax(150px,1fr))}}
@media (max-width:900px){.metrics{grid-template-columns:repeat(2,minmax(0,1fr))}.pace{grid-template-columns:minmax(0,1fr)}}
@media (max-width:780px){.switch.range,.month{display:none}.range-select{display:block;font-size:12px;color:var(--accent)}}
@media (max-width:760px){.chart-value.dense{display:none}}
@media (max-width:640px){h1{font-size:22px}.topbar{padding:14px 12px 4px;gap:8px}main{padding:8px 12px 28px;gap:10px}.metrics{gap:8px}.metric{min-height:80px;padding:12px;gap:6px}.metric strong{font-size:22px}.metric>span,.metric>em{font-size:12px}.panel{padding:14px;gap:14px}table{font-size:12px}th,td{min-width:46px;padding:6px 0 6px 10px}.filters{flex-wrap:nowrap;gap:6px}.switch a,.switch button{padding:0 7px}.range-select{font-size:16px;padding:0 20px 0 8px}.chart-value,.chart-tick.alt,.wide-only,.seo-note-compare{display:none}.login-card{padding:28px 22px}.board{gap:10px}.mini{gap:8px;grid-template-columns:repeat(2,minmax(0,1fr))}.mini>:last-child:nth-child(odd){grid-column:1/-1}.mini article{min-height:80px;padding:10px}.mini strong{font-size:18px}.mini-spark{display:none}.ring{width:84px;height:84px}.ring svg{width:84px;height:84px}.chart-line{display:none}.mix-body{grid-template-columns:minmax(0,1fr);justify-items:start;gap:12px}.mix li{grid-template-columns:10px minmax(0,1fr) max-content 40px}.mix li .mix-bar{display:none}.seo-sort-switch{display:none}.seo-sort-select{display:block;font-size:16px}.day td:first-child{max-width:0}.day td small{display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}}
`;

function shell(title, body) {
  return `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="theme-color" content="#f9f8f4"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex,nofollow,noarchive"><title>${esc(title)}</title><link rel="icon" href="/favicon.ico" sizes="32x32"><link rel="icon" href="/assets/icon-64.png" type="image/png" sizes="64x64"><link rel="apple-touch-icon" href="/assets/icon-180.png"><style>${CSS}</style></head><body>${body}</body></html>`;
}

function renderLogin({ failed = false, unconfigured = false } = {}) {
  const note = unconfigured ? '<p class="login-error">还没有配置密码。</p>' : failed ? '<p class="login-error">密码不正确。</p>' : '';
  return shell('妙言 Payroom', `<main class="login-shell"><form class="login-card" method="post" action="/payroom"><h1>Payroom</h1><p>输入私有密码，查看妙言的售卖数据。</p>${note}<input name="password" type="password" placeholder="密码" aria-label="密码" autocomplete="current-password" autofocus required><button type="submit">打开面板</button></form></main>`);
}

function renderMessage(line) {
  return shell('妙言 Payroom', `<main class="login-shell"><section class="login-card"><h1>Payroom</h1><p>${esc(line)}</p></section></main>`);
}

const countryNames = new Intl.DisplayNames(['zh-CN'], { type: 'region' });
const SHORT_REGIONS = { HK: '香港', MO: '澳门', TW: '台湾' };
function country(code) {
  if (SHORT_REGIONS[code]) return SHORT_REGIONS[code];
  try { return countryNames.of(code) || code; } catch { return code; }
}

// Keyed in lower case: the real reports say `App Store search`, the docs
// `App Store Search`, and both must read the same.
const SOURCE_LABELS = {
  'app store search': 'App Store 搜索',
  'app store browse': 'App Store 浏览',
  'app referrer': '其他 App 跳转',
  'web referrer': '网页跳转',
  'app clip': 'App Clip',
  'institutional purchase': '机构购买',
  unavailable: '未知',
  other: '其他',
};
const sourceLabel = (t) => SOURCE_LABELS[String(t).toLowerCase()] || t;

const STATE_LABELS = {
  READY_FOR_DISTRIBUTION: '已上架',
  READY_FOR_SALE: '已上架',
  WAITING_FOR_REVIEW: '等待审核',
  IN_REVIEW: '审核中',
  PENDING_DEVELOPER_RELEASE: '等你发布',
  PENDING_APPLE_RELEASE: '等 Apple 发布',
  PROCESSING_FOR_DISTRIBUTION: '处理中',
  PREPARE_FOR_SUBMISSION: '准备提交',
  REJECTED: '被拒',
  METADATA_REJECTED: '元数据被拒',
  DEVELOPER_REJECTED: '已撤回',
  INVALID_BINARY: '构建无效',
};
const PLATFORM_LABELS = { MAC_OS: 'Mac', IOS: 'iPhone 和 iPad' };

function money(value, currency) {
  const digits = Math.abs(value) >= 1000 ? 0 : 2;
  if (!/^[A-Z]{3}$/.test(String(currency))) return value.toFixed(2);
  return new Intl.NumberFormat('zh-CN', { style: 'currency', currency, currencyDisplay: 'narrowSymbol', minimumFractionDigits: digits, maximumFractionDigits: digits }).format(value);
}
const compactMoney = (v, c) => money(v, c).replace(/\.\d+$/, '');
const percent = (v) => (v === null || v === undefined ? '' : `${(v * 100).toFixed(1).replace(/\.0$/, '')}%`);
const int = (v) => new Intl.NumberFormat('en-US').format(Math.round(v));
const shanghai = (iso) => new Intl.DateTimeFormat('zh-CN', { timeZone: 'Asia/Shanghai', month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false }).format(new Date(iso));
const updatedAt = (iso) => new Intl.DateTimeFormat('sv-SE', { timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit' }).format(new Date(iso));

// A long list shows its first rows and opens the rest in place, so no panel
// scrolls inside the page.
const FOLD = { day: 14, review: 3, refund: 5, finance: 6, traffic: 10, pages: 10, country: 12, search: 10 };
const fold = (kind, i) => (i >= FOLD[kind] ? ' class="more"' : '');
const moreButton = (kind, n, unit) => (n > FOLD[kind] ? `<button type="button" class="more-btn" onclick="this.closest('.foldable').classList.add('open')">展开全部 ${int(n)} ${unit}</button>` : '');

const cell = (n, cls = '') => (n ? `<td${cls ? ` class="${cls}"` : ''}>${int(n)}</td>` : '<td></td>');
const dayMix = (mix) => mix.map((m) => `${country(m.country)} ${m.device} ${int(m.units)}`).join('、');
const compactCount = (v) => (v >= 10000 ? `${(v / 1000).toFixed(0)}K` : v >= 1000 ? `${(v / 1000).toFixed(1).replace(/\.0$/, '')}K` : int(v));

function rangeNote(from, to) {
  if (!from || !to) return '';
  return from === to ? from.slice(5) : `${from.slice(5)}~${to.slice(5)}`;
}

// A-share delta convention matching Mole: positive is red (--delta-up), negative
// is green (--delta-down); zero stays neutral.
function deltaBadge(cur, prev, kind = 'count', { invert = false } = {}) {
  if (cur === null || cur === undefined || prev === null || prev === undefined) return '';
  const diff = cur - prev;
  if (kind === 'rate') {
    const pp = diff * 100;
    const text = `${pp >= 0 ? '+' : ''}${pp.toFixed(1)}pp`;
    const cls = Math.abs(pp) < 0.05 ? '' : (invert ? pp < 0 : pp > 0) ? 'delta-up' : 'delta-down';
    return cls ? `<span class="${cls}">${esc(text)}</span>` : esc(text);
  }
  if (kind === 'pos') {
    // Lower position number is better rank.
    const text = `${diff > 0 ? '+' : ''}${diff.toFixed(1)}`;
    const cls = Math.abs(diff) < 0.05 ? '' : diff < 0 ? 'delta-up' : 'delta-down';
    return cls ? `<span class="${cls}">${esc(text)}</span>` : esc(text);
  }
  if (prev <= 0) return '';
  const pct = (diff / prev) * 100;
  const text = `${pct >= 0 ? '+' : ''}${Math.abs(pct) >= 100 ? Math.round(pct) : pct.toFixed(1).replace(/\.0$/, '')}%`;
  const cls = Math.abs(pct) < 0.1 ? '' : (invert ? pct < 0 : pct > 0) ? 'delta-up' : 'delta-down';
  return cls ? `<span class="${cls}">${esc(text)}</span>` : esc(text);
}

// Inline mini sparkline for SEO KPI cards (solid current window over dashed
// previous window), matching Mole's seoSpark.
function miniSpark(daily, metric) {
  if (!daily || !Array.isArray(daily.current)) return '';
  const cur = daily.current.map((p) => (p ? p[metric] : null));
  const prev = Array.isArray(daily.previous) ? daily.previous.map((p) => (p ? p[metric] : null)) : [];
  const validCur = cur.filter((v) => v !== null);
  if (validCur.length < 3) return '';
  const allVals = [...validCur, ...prev.filter((v) => v !== null)];
  const max = Math.max(1, ...allVals);
  const n = Math.max(cur.length, prev.length, 2);
  const W = 56;
  const H = 20;
  const toSegments = (arr, cls) => {
    const segs = [];
    let pts = [];
    arr.forEach((v, i) => {
      if (v === null || v === undefined) {
        if (pts.length >= 2) segs.push(pts.join(' '));
        pts = [];
        return;
      }
      const x = ((i / (n - 1)) * W).toFixed(1);
      const y = (H - 2 - (Math.max(0, v) / max) * (H - 4)).toFixed(1);
      pts.push(`${x},${y}`);
    });
    if (pts.length >= 2) segs.push(pts.join(' '));
    return segs.map((s) => `<polyline${cls ? ` class="${cls}"` : ''} points="${s}"/>`).join('');
  };
  const body = toSegments(prev, 'spark-prev') + toSegments(cur, '');
  return body ? `<svg class="mini-spark" viewBox="0 0 ${W} ${H}" aria-hidden="true">${body}</svg>` : '';
}

// A line over the bars of a chart-frame, on its own scale, Mole's way of
// putting money over units (and clicks over visits). `up` is the share of the
// frame the bars above the axis take; null values break the line.
function lineOverlay(values, up, color) {
  const max = Math.max(0, ...values.filter((v) => v !== null));
  if (!max) return '';
  const n = values.length;
  let d = '';
  let pen = false;
  values.forEach((v, i) => {
    if (v === null) { pen = false; return; }
    const x = (((i + 0.5) / n) * 100).toFixed(2);
    const y = (100 - (Math.max(0, v) / max) * 96).toFixed(2);
    d += `${pen ? 'L' : 'M'}${x} ${y}`;
    pen = true;
  });
  return `<svg class="chart-line" viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden="true" style="height:calc((100% - 60px) * ${up.toFixed(4)})"><path d="${d}" fill="none" stroke="${color}" stroke-width="1.6" stroke-linejoin="round" vector-effect="non-scaling-stroke"/></svg>`;
}

// Mole's palette for a part-of-whole ring; the tail past five folds into 其他.
const MIX_COLORS = ['#144A74', '#3C6B52', '#4C6B86', '#7A6A4F', '#8C6D3F'];
function donut(title, items, unit, nameOf) {
  const total = items.reduce((n, x) => n + x.count, 0);
  if (!total) return '';
  const head = items.slice(0, 5);
  const rest = total - head.reduce((n, x) => n + x.count, 0);
  const parts = [...head.map((x, i) => ({ name: nameOf(x.key), count: x.count, color: MIX_COLORS[i] })), ...(rest > 0 ? [{ name: '其他', count: rest, color: '#b9b3a3' }] : [])];
  const maxPart = Math.max(1, ...parts.map((p) => p.count));
  const R = 72;
  const r = 50;
  const pt = (a, rad) => `${(80 + rad * Math.sin(a)).toFixed(2)} ${(80 - rad * Math.cos(a)).toFixed(2)}`;
  let a0 = 0;
  const arcs = parts.length === 1
    ? `<circle cx="80" cy="80" r="61" fill="none" stroke="${parts[0].color}" stroke-width="22"><title>${esc(`${parts[0].name} · ${int(parts[0].count)} ${unit} · 100%`)}</title></circle>`
    : parts.map((p) => {
      const a1 = a0 + (p.count / total) * 2 * Math.PI;
      const big = a1 - a0 > Math.PI ? 1 : 0;
      const path = `<path d="M ${pt(a0, R)} A ${R} ${R} 0 ${big} 1 ${pt(a1, R)} L ${pt(a1, r)} A ${r} ${r} 0 ${big} 0 ${pt(a0, r)} Z" fill="${p.color}" stroke="#ffffff" stroke-width="1"><title>${esc(`${p.name} · ${int(p.count)} ${unit} · ${percent(p.count / total)}`)}</title></path>`;
      a0 = a1;
      return path;
    }).join('');
  const legend = parts.map((p) => `<li><i style="background:${p.color}"></i><span class="mix-name" title="${esc(p.name)}">${esc(p.name)}</span><span class="mix-bar"><b style="width:${(p.count / maxPart * 100).toFixed(1)}%;background:${p.color}"></b></span><span class="mix-num">${int(p.count)}</span><span class="mix-num">${percent(p.count / total)}</span></li>`).join('');
  return `<figure class="mix"><h3>${esc(title)}</h3><div class="mix-body"><svg viewBox="0 0 160 160" role="img" aria-label="${esc(`${title}，共 ${int(total)} ${unit}`)}">${arcs}<text class="mix-value" x="80" y="82" text-anchor="middle">${esc(compactCount(total))}</text><text class="mix-note" x="80" y="100" text-anchor="middle">${esc(unit)}</text></svg><ul>${legend}</ul></div></figure>`;
}

function pageCellHTML(row) {
  const path = row.path || row.page || '/';
  const name = row.name || path;
  const meta = row.meta ? `<span class="page-meta">${esc(row.meta)}</span>` : '';
  return `<td title="${esc(path)}"><div class="page-cell"><span class="page-name">${esc(name)}</span>${meta}</div></td>`;
}

function recentSection(view) {
  if (!view.recent.length) return '';
  const hasFree = view.recent.some((d) => d.free > 0);
  const rows = view.recent.map((d, i) => {
    const date = view.from.slice(0, 4) !== view.to.slice(0, 4) ? d.date.slice(2) : d.date.slice(5);
    if (d.known) {
      const mix = d.mix.length ? ` <small>${esc(dayMix(d.mix))}</small>` : '';
      const proceedsCell = d.sold || d.refunded ? money(d.proceeds, view.currency) : '';
      return `<tr${fold('day', i)}><td>${esc(date)}${mix}</td>${hasFree ? cell(d.free) : ''}${cell(d.sold)}${cell(d.refunded, 'refund')}<td>${proceedsCell}</td></tr>`;
    }
    if (d.estimate) {
      return `<tr${fold('day', i)}><td>${esc(date)} <small>按渠道报告估算</small></td>${hasFree ? '<td></td>' : ''}<td>约 ${int(d.estimate.purchases)}</td><td></td><td>约 ${money(d.estimate.proceeds, view.currency)}</td></tr>`;
    }
    return `<tr${fold('day', i)}><td>${esc(date)} <small>等 Apple 报表</small></td>${hasFree ? '<td></td>' : ''}<td></td><td></td><td></td></tr>`;
  }).join('');
  return `<section class="panel day span-5"><h2>每天销量</h2><div class="foldable"><div class="scroll"><table><thead><tr><th scope="col">日期</th>${hasFree ? '<th scope="col">免费</th>' : ''}<th scope="col">售出</th><th scope="col">退款</th><th scope="col">到手</th></tr></thead><tbody>${rows}</tbody></table></div>${moreButton('day', view.recent.length, '天')}</div></section>`;
}

const sourceName = (s) => (s === '(direct)' ? '直接打开' : s === '(not set)' ? '未知' : s);

const CHANNEL_LABELS = {
  'Organic Search': '自然搜索', Direct: '直接访问', Referral: '外链', 'Organic Social': '社交', 'Organic Video': '视频',
  Email: '邮件', Unassigned: '未归因', 'Paid Search': '付费搜索', 'Paid Social': '付费社交', 'Organic Shopping': '购物',
  Display: '展示广告', Affiliates: '联盟', 'Cross-network': '跨网络', SMS: '短信', Audio: '音频', 'Mobile Push Notifications': '推送', 'AI Assistant': 'AI 助手',
};
const regionName = (code) => (!code || code === '(not set)' ? '未知' : country(code));

// Mole's 访客来源: visits as bars with App Store clicks as the line, three
// cards, sources beside channel/country rings with a hairline divider, and top
// landing/tool pages underneath when available.
function visitorsSection(view) {
  const t = view.traffic;
  if (!t.available) return '';
  const p = view.pulse;
  const prev = p.trafficPrev;
  const pts = t.series;
  const maxUp = Math.max(1, ...pts.map((x) => x.sessions));
  const every = Math.max(1, Math.ceil(pts.length / 12));
  const showValues = pts.length <= 31;
  const dense = pts.length > 12;
  const columns = pts.map((x, i) => {
    const clicks = x.clicksKnown && t.clicksKnown ? `<br>${int(x.clicks)} 次点击` : '';
    const value = showValues && x.sessions ? `<span class="chart-value${dense ? ' dense' : ''}" style="bottom:${(x.sessions / maxUp * 100).toFixed(1)}%">${esc(compactCount(x.sessions))}${dense ? '' : clicks}</span>` : '';
    const bar = x.sessions ? `<i class="chart-bar" style="height:${(x.sessions / maxUp * 100).toFixed(1)}%"></i>` : '';
    const tick = i % every === 0 ? esc(t.byMonth ? x.key.slice(2) : x.key.slice(5)) : '';
    const title = `${x.key} 会话 ${int(x.sessions)}${x.clicksKnown && t.clicksKnown ? `，App Store 点击 ${int(x.clicks)}` : ''}`;
    return `<div class="chart-col" title="${esc(title)}"><div class="chart-up">${bar}${value}</div><div class="chart-down"></div><span class="chart-tick${i % (every * 2) ? ' alt' : ''}">${tick}</span></div>`;
  }).join('');
  const line = t.clicksKnown ? lineOverlay(pts.map((x) => (x.clicksKnown ? x.clicks : null)), 1, '#3C6B52') : '';
  const frame = `<div class="chart-frame visits" role="img" aria-label="官网会话和 App Store 点击" style="--up:calc(100% - 24px);--down:0px">${columns}${line}</div>`;
  const ld = t.latestDay;
  const readout = ld ? `<span class="readout">${esc(ld.date.slice(5))} · ${int(ld.sessions)} 会话${ld.date >= '2026-11-09' && t.clicksKnown ? ` · ${int(ld.clicks)} 次点击` : ''}</span>` : '';

  const card = (label, value, note) => `<article><span>${esc(label)}</span><strong>${value}</strong><em>${note}</em></article>`;
  const sessionNote = prev
    ? `${p.prevLabel} ${int(prev.sessions)}${prev.sessions > 0 ? ` · ${deltaBadge(t.sessions, prev.sessions, 'count')}` : ''}`
    : `页面浏览 ${int(t.views)}`;
  const clickNote = t.clickRate === null
    ? (t.clicksKnown || view.to < '2026-11-09' ? '11-09 起才有' : '下次整段同步后可见')
    : [`${int(t.clicks)} 次点击`, prev && prev.clickRate !== null ? `${p.prevLabel} ${percent(prev.clickRate)} ${deltaBadge(t.clickRate, prev.clickRate, 'rate')}` : ''].filter(Boolean).join(' · ');
  const cards = [
    card('会话', int(t.sessions), sessionNote),
    card('App Store 点击率', t.clickRate === null ? '--' : percent(t.clickRate), clickNote),
    card('新用户', t.newUsers === null ? '--' : int(t.newUsers), t.newUsers === null ? '下次整段同步后可见' : t.sessions ? `占会话 ${percent(t.newUsers / t.sessions)}` : ''),
  ].join('');

  const withClicks = t.clicksKnown && t.clickRate !== null;
  const srcRows = t.sources.map((x, i) => `<tr${fold('traffic', i)}><td>${esc(sourceName(x.source))}</td><td>${int(x.count)}</td>${withClicks ? `<td>${x.clicks ? int(x.clicks) : ''}</td><td>${x.clicks && x.count ? percent(x.clicks / x.count) : ''}</td>` : ''}</tr>`).join('');
  const sources = t.sources.length ? `<div class="foldable"><div class="sub-head"><h3>来源</h3></div><div class="scroll"><table><thead><tr><th scope="col">来源</th><th scope="col">会话</th>${withClicks ? '<th scope="col">点击</th><th scope="col">点击率</th>' : ''}</tr></thead><tbody>${srcRows}</tbody></table></div>${moreButton('traffic', t.sources.length, '个')}</div>` : '';
  const mixes = [
    t.channels ? donut('渠道', t.channels, '会话', (k) => CHANNEL_LABELS[k] || k) : '',
    t.countries ? donut('访客国家', t.countries, '会话', regionName) : '',
  ].filter(Boolean).join('');
  const overview = sources || mixes ? `<div class="traffic-overview">${sources}${mixes ? `<div class="traffic-mix-col"><div class="mixes">${mixes}</div></div>` : ''}</div>` : '';

  const withPageClicks = t.pageClicksKnown && t.clickRate !== null;
  const pageRows = t.pages && t.pages.length
    ? t.pages.map((x, i) => `<tr${fold('pages', i)}>${pageCellHTML(x)}<td>${int(x.count)}</td>${withPageClicks ? `<td>${x.clicks ? int(x.clicks) : ''}</td><td>${x.clicks && x.count ? percent(x.clicks / x.count) : ''}</td>` : ''}</tr>`).join('')
    : '';
  const pagesBlock = pageRows
    ? `<div class="sub-block foldable"><div class="sub-head"><h3>热门页面<em>工具与内容页访问</em></h3></div><div class="scroll"><table><thead><tr><th scope="col">页面</th><th scope="col">会话</th>${withPageClicks ? '<th scope="col">商店点击</th><th scope="col">点击率</th>' : ''}</tr></thead><tbody>${pageRows}</tbody></table></div>${moreButton('pages', t.pages.length, '页')}</div>`
    : '';

  return `<section class="panel span-12"><div class="head"><div><h2>访客来源</h2></div>${readout}</div>${frame}<div class="mini">${cards}</div>${overview}${pagesBlock}</section>`;
}

const SEO_TAG_LABELS = {
  high: '高价值',
  potential: '潜力',
  improve: '待提升',
  verify: '需核验',
  low: '低效',
};
const SEO_SORTS = [
  { key: 'clicks', label: '点击' },
  { key: 'impressions', label: '曝光' },
  { key: 'ctr', label: '点击率' },
];
const seoTagHTML = (label) => `<span class="seo-tag seo-tag-${esc(label || 'low')}"><i class="seo-dot" aria-hidden="true"></i>${esc(SEO_TAG_LABELS[label] || SEO_TAG_LABELS.low)}</span>`;
const seoSortValue = (row, key) => (key === 'ctr' ? (row.ctr ?? (row.impressions > 0 ? row.clicks / row.impressions : 0)) : (Number(row[key]) || 0));

// Mole's 搜索表现: 6 KPI cards with daily sparklines, brand/non-brand split,
// and verification CTR relief; then 按页面语言 (GSC + GA4 28d) side by side
// with 非品牌关键词 (5-tier tags, proportional lead bars, 3-way sort); then
// the 28-day top pages table once underneath.
function searchSection(view) {
  const s = view.search;
  if (!s) return '';
  const pct = (v) => (v === null || v === undefined ? '--' : percent(v));
  const ctrOf = (t) => (t && t.impressions > 0 ? t.clicks / t.impressions : null);
  const card = (label, value, note, { spark = '', title = '' } = {}) => `<article${title ? ` title="${esc(title)}"` : ''}><span>${esc(label)}</span><strong>${value}</strong>${spark}<em>${note}</em></article>`;

  const first = s.windows[0].key;
  const switcher = s.windows.length > 1
    ? `<div class="switch" role="group" aria-label="搜索表现窗口">${s.windows.map((w) => `<button type="button" aria-pressed="${w.key === first}" onclick="var p=this.closest('.seo-panel');p.dataset.win='${w.key}';p.querySelectorAll('.head .switch button').forEach(function(b){b.setAttribute('aria-pressed',b===this?'true':'false')},this)">${esc(w.label)}</button>`).join('')}</div>`
    : '';

  const notes = s.windows.map((w) => {
    const cur = rangeNote(w.from, w.to);
    const prev = rangeNote(w.previousFrom, w.previousTo);
    const parts = [esc(w.label)];
    if (cur) parts.push(esc(cur));
    if (w.stale) parts.push('上次成功同步的结果');
    const compare = prev ? `<span class="seo-note-compare"> · 对比 ${esc(prev)}</span>` : '';
    return `<p class="line" data-w="${w.key}">${parts.join(' · ')}${compare}</p>`;
  }).join('');

  const kpiBlocks = s.windows.map((w) => {
    const t = w.totals;
    if (!t) return '';
    const p = w.previousTotals;
    const ctr = ctrOf(t);
    const prevCtr = p ? ctrOf(p) : null;
    const brand = w.brandSplit;
    const relief = w.relief;
    const impNote = p ? `上期 ${int(p.impressions)} ${deltaBadge(t.impressions, p.impressions, 'count')}` : '';
    const clkNote = p ? `上期 ${int(p.clicks)} ${deltaBadge(t.clicks, p.clicks, 'count')}` : '';
    const ctrNote = relief
      ? `剔除 ${int(relief.rows)} 个需核验词后 ${percent(relief.ctr)}`
      : (prevCtr !== null ? `上期 ${percent(prevCtr)} ${deltaBadge(ctr, prevCtr, 'rate')}` : '');
    const ctrTitle = relief && prevCtr !== null
      ? `上期 ${percent(prevCtr)}；需核验词是零点击或极低点击率的极端曝光行，这里先给剔除后的读数。`
      : '';
    const kwCount = `${int(w.keywordCount)}${w.keywordCapped ? '+' : ''}`;
    const kwNote = w.nonBrandCount !== undefined ? `非品牌 ${int(w.nonBrandCount)} 个` : '';
    const posNote = p && p.position !== null ? `上期 ${p.position.toFixed(1)} ${deltaBadge(t.position, p.position, 'pos')}` : '';
    const cards = [
      card('总曝光', int(t.impressions), impNote, { spark: miniSpark(w.daily, 'impressions') }),
      card('总点击', int(t.clicks), clkNote, { spark: miniSpark(w.daily, 'clicks') }),
      card('平均点击率', pct(ctr), ctrNote, { title: ctrTitle }),
      card('关键词总数', kwCount, kwNote),
      brand && brand.otherShare !== null
        ? card('非品牌点击', int(brand.otherClicks), `占比 ${percent(brand.otherShare)}${brand.queryCoverage !== null ? ` · 覆盖 ${percent(brand.queryCoverage)}` : ''}`, { title: '返回查询样本中不含 妙言 / miaoyan / tw93 的点击占比' })
        : '',
      card('平均排名', t.position === null ? '--' : t.position.toFixed(1), posNote),
    ].join('');
    return `<div data-w="${w.key}"><div class="mini">${cards}</div></div>`;
  }).join('');

  // Left half of .seo-split: 按页面语言 (28d GSC + 28d GA4).
  const loc = s.locales;
  const hasSiteLoc = Boolean(loc && loc.siteRange);
  const locNote = loc
    ? [loc.searchRange ? `搜索 ${rangeNote(loc.searchRange.from, loc.searchRange.to)}` : '', loc.siteRange ? `站点 ${rangeNote(loc.siteRange.from, loc.siteRange.to)}` : ''].filter(Boolean).join(' · ')
    : '';
  const locTable = loc && loc.rows.length
    ? `<div class="foldable"><div class="sub-head"><h3>按页面语言${locNote ? `<em>${esc(locNote)}</em>` : ''}</h3></div><div class="scroll"><table><thead><tr><th scope="col">语言</th><th scope="col">曝光</th><th scope="col">点击</th><th scope="col">点击率</th>${hasSiteLoc ? '<th scope="col">会话</th><th scope="col">商店点击</th>' : ''}</tr></thead><tbody>${loc.rows.map((r) => `<tr><td>${esc(r.label)}</td><td>${r.impressions === null ? '--' : int(r.impressions)}</td><td>${r.clicks === null ? '--' : int(r.clicks)}</td><td>${r.ctr === null ? '--' : percent(r.ctr)}</td>${hasSiteLoc ? `<td>${r.sessions === null ? '--' : int(r.sessions)}</td><td>${r.clicksSite === null ? '--' : int(r.clicksSite)}</td>` : ''}</tr>`).join('')}</tbody></table></div></div>`
    : '';

  // Right half of .seo-split: 非品牌关键词 with 3-way sort & lead bars.
  const sortSwitch = `<div class="switch seo-sort-switch" role="group" aria-label="关键词排序">${SEO_SORTS.map((opt) => `<button type="button" aria-pressed="${opt.key === 'clicks'}" onclick="var p=this.closest('.seo-panel');p.dataset.sort='${opt.key}';p.querySelectorAll('.seo-sort-switch button').forEach(function(b){b.setAttribute('aria-pressed',b.dataset.sortBtn==='${opt.key}'?'true':'false')});p.querySelectorAll('.seo-sort-select').forEach(function(el){el.value='${opt.key}'})" data-sort-btn="${opt.key}">${esc(opt.label)}</button>`).join('')}</div><select class="compact-select seo-sort-select" aria-label="关键词排序" onchange="var p=this.closest('.seo-panel');p.dataset.sort=this.value;p.querySelectorAll('.seo-sort-switch button').forEach(function(b){b.setAttribute('aria-pressed',b.dataset.sortBtn===this.value?'true':'false')},this);p.querySelectorAll('.seo-sort-select').forEach(function(el){el.value=this.value},this)">${SEO_SORTS.map((opt) => `<option value="${opt.key}">${esc(opt.label)}</option>`).join('')}</select>`;

  const keywordBlocks = s.windows.map((w) => {
    if (!w.queries || !w.queries.length) return '';
    const tables = SEO_SORTS.map((opt) => {
      const sorted = [...w.queries].sort((a, b) => seoSortValue(b, opt.key) - seoSortValue(a, opt.key) || b.impressions - a.impressions);
      const max = Math.max(0, ...sorted.map((r) => seoSortValue(r, opt.key)));
      const rows = sorted.map((q, i) => {
        const share = max > 0 ? Math.max(0.04, seoSortValue(q, opt.key) / max) : 0;
        return `<tr${fold('search', i)}><td class="seo-query-cell" title="${esc(q.query)}"><i class="seo-lead-bar" style="width:${(share * 100).toFixed(1)}%"></i><span class="seo-query-text">${esc(q.query)}</span></td><td>${int(q.clicks)}</td><td>${int(q.impressions)}</td><td>${pct(q.ctr)}</td><td>${q.position === null ? '--' : q.position.toFixed(1)}</td><td>${seoTagHTML(q.label)}</td></tr>`;
      }).join('');
      return `<div class="scroll seo-sort-table" data-sort-key="${opt.key}"><table class="seo-query-table"><thead><tr><th scope="col">关键词</th><th scope="col">点击</th><th scope="col">曝光</th><th scope="col">点击率</th><th scope="col">排名</th><th scope="col">标签</th></tr></thead><tbody>${rows}</tbody></table></div>`;
    }).join('');
    return `<div class="foldable" data-w="${w.key}"><div class="sub-head"><h3>非品牌关键词<em>共 ${int(w.nonBrandCount)} 个</em></h3>${sortSwitch}</div>${tables}${moreButton('search', w.queries.length, '个')}</div>`;
  }).join('');

  const midSplit = locTable && keywordBlocks
    ? `<div class="seo-split">${locTable}<div class="seo-keywords-col">${keywordBlocks}</div></div>`
    : `${locTable}${keywordBlocks}`;

  // Top 28-day search pages rendered once underneath with humanized labels.
  const pg = s.pages;
  const pageRows = pg ? pg.rows.map((r, i) => `<tr${fold('search', i)}>${pageCellHTML(r)}<td>${int(r.clicks)}</td><td>${int(r.impressions)}</td><td>${pct(r.ctr === null ? ctrOf(r) : r.ctr)}</td><td>${r.position === null ? '--' : r.position.toFixed(1)}</td></tr>`).join('') : '';
  const pagesBlock = pg
    ? `<div class="sub-block foldable"><div class="sub-head"><h3>热门搜索页面<em>${esc(rangeNote(pg.from, pg.to))}${pg.stale ? ' · 上次成功同步的结果' : ''}</em></h3></div><div class="scroll"><table><thead><tr><th scope="col">页面</th><th scope="col">点击</th><th scope="col">曝光</th><th scope="col">点击率</th><th scope="col">排名</th></tr></thead><tbody>${pageRows}</tbody></table></div>${moreButton('search', pg.rows.length, '页')}</div>`
    : '';

  return `<section class="panel span-12 seo-panel" data-win="${first}" data-sort="clicks"><div class="head"><div><h2>搜索表现</h2>${notes}</div>${switcher}</div>${kpiBlocks}${midSplit}${pagesBlock}</section>`;
}

function chart(view) {
  const pts = view.series;
  if (!pts.some((p) => p.sold || p.refunded)) return '';
  const maxUp = Math.max(1, ...pts.map((p) => p.sold));
  const maxDown = Math.max(0, ...pts.map((p) => p.refunded));
  const total = maxUp + maxDown;
  const every = Math.max(1, Math.ceil(pts.length / 12));
  const showValues = pts.length <= 31;
  const dense = pts.length > 12;
  const columns = pts.map((p, i) => {
    const value = showValues && p.sold ? `<span class="chart-value${dense ? ' dense' : ''}" style="bottom:${(p.sold / maxUp * 100).toFixed(1)}%">${dense ? '' : `${esc(compactMoney(p.proceeds, view.currency))}<br>`}${int(p.sold)} 份</span>` : '';
    const up = p.sold ? `<i class="chart-bar" style="height:${(p.sold / maxUp * 100).toFixed(1)}%"></i>` : '';
    const down = p.refunded ? `<i class="chart-bar refund" style="height:${(p.refunded / Math.max(1, maxDown) * 100).toFixed(1)}%"></i>` : '';
    const tick = i % every === 0 ? esc(view.byMonth ? p.key.slice(2) : p.key.slice(5)) : '';
    const rels = Array.isArray(p.releases) && p.releases.length ? p.releases : [];
    const relDot = rels.length ? '<i class="chart-rel-dot" aria-hidden="true"></i>' : '';
    const relNote = rels.length ? ` · 发版 ${rels.map((v) => `V${v}`).join(' / ')}` : '';
    const title = (p.pending ? `${p.key} 等 Apple 报表` : `${p.key} 售出 ${p.sold}${p.refunded ? `，退款 ${p.refunded}` : ''}${p.free ? `，免费下载 ${p.free}` : ''}，到手 ${money(p.proceeds, view.currency)}`) + relNote;
    return `<div class="chart-col" title="${esc(title)}">${relDot}<div class="chart-up">${up}${value}</div><div class="chart-down">${down}</div><span class="chart-tick${i % (every * 2) ? ' alt' : ''}">${tick}</span></div>`;
  }).join('');
  const rec = view.records;
  const recParts = [];
  if (rec.money) recParts.push(`${esc(money(rec.money.value, view.currency))}（${esc(rec.money.date.slice(2))}）`);
  if (rec.units) recParts.push(`${int(rec.units.value)} 份（${esc(rec.units.date.slice(2))}）`);
  const relParts = (view.recentReleases || []).slice(0, 3).map((r) => `${esc(r.date.slice(5))} V${esc(r.version)}`);
  const capBits = [];
  if (recParts.length) capBits.push(`单日纪录 ${recParts.join(' · ')}`);
  if (relParts.length) capBits.push(`区间发版 ${relParts.join(' · ')}`);
  const caption = capBits.length ? `<p>${capBits.join(' · ')}</p>` : '';
  const line = lineOverlay(pts.map((p) => (p.pending ? null : p.proceeds)), maxUp / total, 'var(--accent)');
  const last = [...pts].reverse().find((p) => p.sold || p.refunded);
  const readout = last ? `<span class="readout">${esc(view.byMonth ? last.key : last.key.slice(5))} · ${esc(money(last.proceeds, view.currency))} · ${int(last.sold)} 份</span>` : '';
  return `<section class="panel span-7"><div class="head"><div><h2>收入走势</h2>${caption}</div>${readout}</div><div class="chart-frame" role="img" aria-label="售出份数和到手金额" style="--up:calc((100% - 24px) * ${(maxUp / total).toFixed(4)});--down:calc((100% - 24px) * ${(maxDown / total).toFixed(4)})">${columns}${line}</div></section>`;
}

function countryTable(view) {
  const rows = view.countries;
  if (!rows.length) return '';
  const withPrev = rows.some((r) => r.prevSold !== null);
  const withStore = view.analytics.available && rows.some((r) => r.pageViews);
  const head = ['国家和地区', '售出', '销售额', '占比', ...(withPrev ? [[view.pulse.prevLabel, 'wide-only']] : []), ...(withStore ? [['产品页浏览', 'wide-only'], ['购买/浏览', 'wide-only']] : []), '退款率', ['首次', 'wide-only']]
    .map((h) => (Array.isArray(h) ? `<th scope="col" class="${h[1]}">${esc(h[0])}</th>` : `<th scope="col">${esc(h)}</th>`)).join('');
  const body = rows.map((r, i) => [
    `<td>${esc(country(r.key))}</td>`,
    cell(r.sold),
    `<td>${money(r.gross, view.currency)}</td>`,
    `<td>${r.share === null ? '' : percent(r.share)}</td>`,
    withPrev ? `<td class="wide-only">${r.prevSold ? int(r.prevSold) : ''}</td>` : '',
    withStore ? `<td class="wide-only">${r.pageViews ? int(r.pageViews) : ''}</td><td class="wide-only">${r.storeRate === null ? '' : percent(r.storeRate)}</td>` : '',
    `<td${r.refunded ? ' class="refund"' : ''}>${r.refunded && r.refundRate !== null ? percent(r.refundRate) : ''}</td>`,
    `<td class="wide-only">${r.first ? esc(r.first.slice(2)) : ''}</td>`,
  ].join('')).map((cells, i) => `<tr${fold('country', i)}>${cells}</tr>`).join('');
  const ever = view.countriesEver ? `<p>累计 ${int(view.countriesEver)} 个国家和地区买过</p>` : '';
  return `<section class="panel span-7"><div class="head"><div><h2>国家和地区</h2>${ever}</div></div><div class="foldable"><div class="scroll"><table><thead><tr>${head}</tr></thead><tbody>${body}</tbody></table></div>${moreButton('country', rows.length, '个')}</div></section>`;
}

function splitTable(view, title, rows, nameOf, head, span, kind) {
  if (!rows.length) return '';
  const body = rows.map((r, i) => `<tr${kind ? fold(kind, i) : ''}><td>${esc(nameOf(r.key))}</td>${cell(r.sold)}${cell(r.refunded, 'refund')}<td>${money(r.gross, view.currency)}</td><td>${money(r.proceeds, view.currency)}</td></tr>`).join('');
  return `<section class="panel ${span}"><h2>${esc(title)}</h2><div class="foldable"><div class="scroll"><table><thead><tr><th scope="col">${esc(head)}</th><th scope="col">售出</th><th scope="col">退款</th><th scope="col">销售额</th><th scope="col">到手</th></tr></thead><tbody>${body}</tbody></table></div>${kind ? moreButton(kind, rows.length, '个') : ''}</div></section>`;
}

function channels(view) {
  const a = view.analytics;
  if (!a.available) return '';
  const f = a.funnel;
  const u = a.usage;
  const hasPurchases = f.purchases > 0;
  const viewRate = f.viewRate !== undefined ? f.viewRate : (f.impressions ? f.pageViews / f.impressions : null);
  const downloadRate = f.downloadRate !== undefined ? f.downloadRate : (f.pageViews ? f.firstDownloads / f.pageViews : null);
  const unlockRate = f.unlockRate !== undefined ? f.unlockRate : (f.firstDownloads ? f.purchases / f.firstDownloads : null);
  const purchaseRate = f.purchaseRate !== undefined ? f.purchaseRate : (f.pageViews ? f.purchases / f.pageViews : null);
  const hasFreeEra = view.totals.freeDownloads > 0 || f.firstDownloads > f.purchases;
  const cards = (f.impressions || f.pageViews || u.installs) ? `<div class="mini">
    <article><span>App Store 曝光</span><strong>${int(f.impressions)}</strong><em>${viewRate !== null ? `进页率 ${percent(viewRate)}` : '暂无进页率'}</em></article>
    <article><span>产品页浏览</span><strong>${int(f.pageViews)}</strong><em>首次下载 ${int(f.firstDownloads)}${downloadRate !== null ? ` · 下载率 ${percent(downloadRate)}` : ''}</em></article>
    ${hasFreeEra
      ? `<article><span>试用到付费</span><strong>${unlockRate !== null ? percent(unlockRate) : '--'}</strong><em>解锁 ${int(f.purchases)} 份${purchaseRate !== null ? ` · 浏览转化 ${percent(purchaseRate)}` : ''}</em></article>`
      : `<article><span>产品页转化</span><strong>${purchaseRate !== null ? percent(purchaseRate) : '--'}</strong><em>购买 ${int(f.purchases)} 份</em></article>`}
    <article><span>安装与活跃</span><strong>${int(u.installs)}</strong><em>卸载 ${int(u.deletions)} · 打开 ${int(u.sessions)} 次</em></article>
  </div>` : '';
  const hasDevDownloads = (a.devices || []).some((d) => d.firstDownloads > 0);
  const devRows = (a.devices || []).filter((d) => d.impressions || d.pageViews || d.firstDownloads || d.purchases || d.installs || d.sessions).map((d) => {
    const devDownloadRate = d.downloadRate !== undefined ? d.downloadRate : (d.pageViews ? d.firstDownloads / d.pageViews : null);
    const devUnlockRate = d.unlockRate !== undefined ? d.unlockRate : (d.firstDownloads ? d.purchases / d.firstDownloads : null);
    const convCell = hasDevDownloads && hasFreeEra
      ? `<td${d.purchaseRate !== null ? ` title="${esc(`浏览转化 ${percent(d.purchaseRate)}`)}"` : ''}>${devUnlockRate === null ? '--' : percent(devUnlockRate)}</td>`
      : `<td>${d.purchaseRate === null ? '--' : percent(d.purchaseRate)}</td>`;
    return `<tr><td>${esc(d.device)}</td><td>${int(d.impressions)}</td><td>${int(d.pageViews)}</td><td class="wide-only">${d.viewRate === null ? '--' : percent(d.viewRate)}</td>${hasDevDownloads ? `<td>${int(d.firstDownloads)}</td><td class="wide-only">${devDownloadRate === null ? '--' : percent(devDownloadRate)}</td>` : ''}<td>${int(d.purchases)}</td>${convCell}<td class="wide-only">${int(d.installs)}</td><td class="wide-only">${int(d.deletions)}</td><td class="wide-only">${int(d.sessions)}</td></tr>`;
  }).join('');
  const deviceBlock = devRows
    ? `<div class="sub-block"><div class="sub-head"><h3>按设备漏斗<em>iPhone / iPad / Mac 转化对比</em></h3></div><div class="scroll"><table><thead><tr><th scope="col">设备</th><th scope="col">曝光</th><th scope="col">产品页浏览</th><th scope="col" class="wide-only">进页率</th>${hasDevDownloads ? '<th scope="col">首次下载</th><th scope="col" class="wide-only">下载率</th>' : ''}<th scope="col">${hasFreeEra ? '付费' : '购买'}</th><th scope="col">${hasDevDownloads && hasFreeEra ? '解锁率' : '转化率'}</th><th scope="col" class="wide-only">安装</th><th scope="col" class="wide-only">卸载</th><th scope="col" class="wide-only">打开</th></tr></thead><tbody>${devRows}</tbody></table></div></div>`
    : '';
  const srcRows = a.sources.filter((s) => s.purchases || s.downloads || s.pageViews).map((s) => {
    const dlRate = s.pageViews ? percent(s.downloads / s.pageViews) : '--';
    const rate = hasFreeEra
      ? (s.downloads ? percent(s.purchases / s.downloads) : '--')
      : (s.pageViews ? percent(s.purchases / s.pageViews) : '--');
    return `<tr><td>${esc(sourceLabel(s.type))}</td><td>${int(s.impressions)}</td><td>${int(s.pageViews)}</td><td>${int(s.downloads)}</td><td class="wide-only">${dlRate}</td><td>${int(s.purchases)}</td><td class="wide-only">${rate}</td>${hasPurchases ? `<td>${money(s.proceeds, view.currency)}</td>` : ''}</tr>`;
  }).join('');
  const sourceBlock = srcRows
    ? `<div class="sub-block"><div class="sub-head"><h3>按来源渠道</h3></div><div class="scroll"><table><thead><tr><th scope="col">渠道</th><th scope="col">曝光</th><th scope="col">产品页浏览</th><th scope="col">首次下载</th><th scope="col" class="wide-only">下载率</th><th scope="col">${hasFreeEra ? '付费' : '购买'}</th><th scope="col" class="wide-only">${hasFreeEra ? '解锁率' : '转化率'}</th>${hasPurchases ? '<th scope="col">到手</th>' : ''}</tr></thead><tbody>${srcRows}</tbody></table></div></div>`
    : '<p class="empty">这段时间 Apple 的渠道报告里没有记录</p>';
  const coverage = a.coverage ? `<p class="line">渠道报告覆盖 ${esc(a.coverage.from)} 到 ${esc(a.coverage.to)}${a.pending ? `，还有 ${int(a.pending)} 份待下次同步` : ''}</p>` : '';
  return `<section class="panel span-12"><div class="head"><div><h2>App Store 渠道与漏斗</h2></div></div>${cards}${deviceBlock}${sourceBlock}${coverage}</section>`;
}

function asoDeltaCell(delta) {
  if (delta === null || delta === undefined) return '<td>--</td>';
  if (delta === 0) return '<td>持平</td>';
  const cls = delta > 0 ? 'delta-up' : 'delta-down';
  const sign = delta > 0 ? '↑' : '↓';
  return `<td class="${cls}">${sign}${Math.abs(delta)}</td>`;
}

function asoSection(view) {
  const aso = view.aso;
  if (!aso) return '';
  const cn = aso.storefronts.cn || { rows: [], rankedCount: 0, top20Count: 0, rating: null };
  const us = aso.storefronts.us || { rows: [], rankedCount: 0, top20Count: 0, rating: null };
  const fmtRating = (r) => (r && r.count ? `${r.rating.toFixed(1)} ★` : '暂无');
  const fmtRatingNote = (r) => (r ? `${int(r.count)} 条评分${r.price ? ` · ${r.price}` : ''}` : '等待同步');
  const cards = `<div class="mini">
    <article><span>国区评分</span><strong>${esc(fmtRating(cn.rating))}</strong><em>${esc(fmtRatingNote(cn.rating))}</em></article>
    <article><span>美区评分</span><strong>${esc(fmtRating(us.rating))}</strong><em>${esc(fmtRatingNote(us.rating))}</em></article>
    <article><span>国区进榜词</span><strong>${cn.rankedCount} / ${cn.rows.length}</strong><em>前 20 名 ${cn.top20Count} 个</em></article>
    <article><span>美区进榜词</span><strong>${us.rankedCount} / ${us.rows.length}</strong><em>前 20 名 ${us.top20Count} 个</em></article>
  </div>`;
  const renderStore = (title, store) => {
    const body = store.rows.map((r) => `<tr><td>${esc(r.term)}</td><td>${r.rank === null ? '--' : `#${r.rank}`}</td>${asoDeltaCell(r.delta)}</tr>`).join('');
    return `<div><div class="sub-head"><h3>${esc(title)}</h3></div><div class="scroll"><table><thead><tr><th scope="col">关键词</th><th scope="col">排名</th><th scope="col">${aso.compareDate ? `较 ${esc(aso.compareDate.slice(5))}` : '变化'}</th></tr></thead><tbody>${body}</tbody></table></div></div>`;
  };
  const noteBits = [];
  if (aso.latestDate) noteBits.push(`数据 ${aso.latestDate.slice(5)}`);
  if (aso.compareDate) noteBits.push(`对比 ${aso.compareDate.slice(5)}`);
  if (aso.stale) noteBits.push('上次成功同步的结果');
  const note = noteBits.length ? `<p>${esc(noteBits.join(' · '))}</p>` : '';
  return `<section class="panel span-12"><div class="head"><div><h2>App Store 排名（ASO）</h2>${note}</div></div>${cards}<div class="sub-block aso-split">${renderStore('国区（CN）', cn)}${renderStore('美区（US）', us)}</div></section>`;
}

function cumulativeChart(mp, currency) {
  const W = 600;
  const H = 96;
  const days = Math.max(mp.total, mp.prev ? mp.prev.curve.length : 0);
  const top = Math.max(1, ...mp.curve, ...(mp.prev ? mp.prev.curve : []));
  const path = (curve) => curve.map((v, i) => `${i ? 'L' : 'M'}${((i / Math.max(1, days - 1)) * W).toFixed(1)} ${(H - 4 - (Math.max(0, v) / top) * (H - 8)).toFixed(1)}`).join(' ');
  const prev = mp.prev ? `<path d="${path(mp.prev.curve)}" fill="none" stroke="var(--subtle)" stroke-width="1.5" stroke-dasharray="5 4" vector-effect="non-scaling-stroke"/>` : '';
  const cur = mp.curve.length ? `<path d="${path(mp.curve)}" fill="none" stroke="var(--accent)" stroke-width="2" vector-effect="non-scaling-stroke"/>` : '';
  const name = (m) => `${Number(m.slice(5))} 月`;
  const legend = `<div class="legend"><span><i></i>${esc(name(mp.month))} ${esc(compactMoney(mp.proceeds, currency))}</span>${mp.prev ? `<span><i class="dash"></i>${esc(name(mp.prev.month))} ${esc(compactMoney(mp.prev.proceeds, currency))}</span>` : ''}</div>`;
  return `<div class="cumulative"><svg viewBox="0 0 ${W} ${H}" preserveAspectRatio="none" role="img" aria-label="本月和上月的累计到手">${prev}${cur}</svg>${legend}</div>`;
}

function settledMetric(view, metric) {
  const known = view.finance.filter((f) => f.rate !== null);
  if (!view.finance.length) return metric('实际到账', '没有', '');
  const paid = view.finance.reduce((n, f) => n + f.amount, 0);
  const base = known.reduce((n, f) => n + f.paid, 0);
  const rate = base > 0 ? ` · 入账 ${percent(known.reduce((n, f) => n + f.amount, 0) / base)}` : '';
  return metric('实际到账', money(paid, view.currency), `${view.finance.length} 个结算月${rate}`);
}

function monthSection(view) {
  const mp = view.monthProgress;
  if (!mp) return '';
  const C = 2 * Math.PI * 42;
  const share = mp.reported / mp.total;
  const ring = `<div class="ring"><svg width="96" height="96" viewBox="0 0 96 96" aria-hidden="true"><circle cx="48" cy="48" r="42" fill="none" stroke="var(--line)" stroke-width="8"/><circle cx="48" cy="48" r="42" fill="none" stroke="var(--accent)" stroke-width="8" stroke-dasharray="${(C * share).toFixed(1)} ${C.toFixed(1)}"/></svg><div><strong>${Math.round(share * 100)}%</strong><small>${mp.reported}/${mp.total} 天</small></div></div>`;
  const card = (label, value, note) => `<article><span>${esc(label)}</span><strong>${value}</strong><em>${note}</em></article>`;
  const prevSame = mp.prev ? mp.prev.curve[Math.min(mp.reported, mp.prev.curve.length) - 1] : null;
  const cards = [
    card(mp.closed ? '当月到手' : '本月到手', money(mp.proceeds, view.currency), prevSame === null ? `${int(mp.sold)} 份` : `${mp.closed ? '上月' : '上月同期'} ${money(prevSame, view.currency)}`),
    mp.forecast === null ? '' : card('预计月到手', money(mp.forecast, view.currency), `按日均 × ${mp.total} 天`),
    card('月内日均', money(mp.dailyAverage, view.currency), `按 ${mp.reported} 个整天`),
    card('退款压力', mp.refundRate === null ? '--' : percent(mp.refundRate), `${int(mp.refunded)} 份退款`),
  ].join('');
  return `<section class="panel pace-panel span-5"><h2>${esc(`${Number(mp.month.slice(5))} 月进度`)}</h2><div class="pace">${ring}<div class="mini">${cards}</div></div>${cumulativeChart(mp, view.currency)}</section>`;
}

function briefSection(view) {
  if (!view.alerts.length) return '';
  const danger = view.alerts.some((a) => a.level === 'danger');
  const text = view.alerts.map((a) => `<span data-rule="${esc(a.rule)}">${esc(a.text)}</span>`).join('，');
  return `<section class="panel span-12"><h2>经营简报</h2><p class="alert${danger ? ' danger' : ''}">${text}</p></section>`;
}

function refundsSection(view) {
  if (!view.refunds.length) return '';
  const body = view.refunds.map((r, i) => `<tr${fold('refund', i)}><td>${esc(r.date)}</td><td>${esc(country(r.country))}</td><td>${esc(r.device)}</td><td class="wide-only">${esc(r.version)}</td><td class="wide-only">${r.units}</td><td class="refund">${money(r.price * r.units, r.currency)}</td></tr>`).join('');
  return `<section class="panel span-6"><h2>退款明细</h2><div class="foldable"><div class="scroll"><table><thead><tr><th scope="col">日期</th><th scope="col">国家和地区</th><th scope="col">设备</th><th scope="col" class="wide-only">版本</th><th scope="col" class="wide-only">份数</th><th scope="col">金额</th></tr></thead><tbody>${body}</tbody></table></div>${moreButton('refund', view.refunds.length, '笔')}</div></section>`;
}

function financeSection(view) {
  if (!view.finance.length) return '';
  const share = (v, f) => (f.paid > 0 ? ` <small>${percent(v / f.paid)}</small>` : '');
  const body = view.finance.map((f, i) => `<tr${fold('finance', i)}><td>${esc(f.start.slice(2))} 到 ${esc(f.end.slice(2))}</td><td>${money(f.amount, view.currency)}${f.unconverted ? ' <small>部分货币未折算</small>' : ''}</td><td>${f.rate === null ? '--' : percent(f.rate)}</td><td class="wide-only">${f.apple === null ? '--' : money(f.apple, view.currency) + share(f.apple, f)}</td><td class="wide-only">${f.refunds ? money(f.refunds, view.currency) + share(f.refunds, f) : ''}</td></tr>`).join('');
  const known = view.finance.filter((f) => f.rate !== null);
  const paid = known.reduce((n, f) => n + f.paid, 0);
  const amount = known.reduce((n, f) => n + f.amount, 0);
  const all = paid > 0 ? `<p class="line">全期结算 ${money(view.finance.reduce((n, f) => n + f.amount, 0), view.currency)}，入账 ${percent(amount / paid)}</p>` : '';
  return `<section class="panel span-6"><h2>Apple 结算月</h2><div class="foldable"><div class="scroll"><table><thead><tr><th scope="col">结算周期</th><th scope="col">到手</th><th scope="col">入账率</th><th scope="col" class="wide-only">抽成和税</th><th scope="col" class="wide-only">退款</th></tr></thead><tbody>${body}</tbody></table></div>${moreButton('finance', view.finance.length, '个月')}</div>${all}</section>`;
}

function storeSection(view) {
  const body = view.store.map((s) => {
    const label = STATE_LABELS[s.state] || s.state;
    const since = s.submitted ? shanghai(s.submitted) : '';
    return `<tr><td>${esc(PLATFORM_LABELS[s.platform] || s.platform)}</td><td>${esc(s.version)}</td><td>${esc(label)}</td><td class="wide-only">${esc(since)}</td></tr>`;
  }).join('');
  const status = body ? `<div class="scroll"><table><thead><tr><th scope="col">平台</th><th scope="col">版本</th><th scope="col">状态</th><th scope="col" class="wide-only">提交时间</th></tr></thead><tbody>${body}</tbody></table></div>` : '';
  return status ? `<section class="panel span-6"><h2>App Store</h2>${status}</section>` : '';
}

function otherDownloadsSection(view) {
  const t = view.totals;
  const freeDownloads = t.freeDownloads !== undefined ? t.freeDownloads : t.free;
  const promo = t.promo || 0;
  const others = [['免费下载', freeDownloads], ['兑换码', promo], ['重新下载', t.redownload], ['更新', t.update]].filter(([, n]) => n);
  if (!others.length) return '';
  return `<section class="panel span-6"><h2>其他下载</h2><div class="scroll"><table><thead><tr><th scope="col">类型</th><th scope="col">次数</th></tr></thead><tbody>${others.map(([k, n]) => `<tr><td>${esc(k)}</td><td>${int(n)}</td></tr>`).join('')}</tbody></table></div></section>`;
}

function reviewsSection(view) {
  if (!view.reviews.length) return '';
  const items = view.reviews.map((r, i) => `<div class="review${i >= FOLD.review ? ' more' : ''}"><div class="top"><span class="stars" aria-label="${esc(r.rating)} 星">${'★'.repeat(Math.max(0, Math.min(5, Number(r.rating) || 0)))}</span><span>${esc(r.title)}</span><span class="meta">${esc(r.nickname)}，${esc(country(iso3to2(r.territory)))}，${esc(String(r.created || '').slice(0, 10))}</span></div><p>${esc(r.body)}</p></div>`).join('');
  return `<section class="panel span-12"><h2>评论</h2><div class="foldable"><div class="scroll">${items}</div>${moreButton('review', view.reviews.length, '条')}</div></section>`;
}

const ALPHA3 = { CHN: 'CN', USA: 'US', TWN: 'TW', HKG: 'HK', JPN: 'JP', KOR: 'KR', GBR: 'GB', DEU: 'DE', FRA: 'FR', CAN: 'CA', AUS: 'AU', SGP: 'SG', RUS: 'RU', ESP: 'ES', ITA: 'IT', NLD: 'NL', VNM: 'VN', COL: 'CO' };
function iso3to2(code) {
  return ALPHA3[code] || code;
}

function controls(view) {
  const link = (r, c, text, on, title = '') => `<a href="/payroom?r=${encodeURIComponent(r)}&amp;c=${c}"${on ? ' aria-current="true"' : ''}${title ? ` title="${esc(title)}"` : ''}>${esc(text)}</a>`;
  const presets = [['month', '当月'], ['7d', '近 7 天'], ['30d', '近 30 天'], ['90d', '近 90 天'], ['all', '全部']];
  const ranges = presets.map(([r, t]) => link(r, view.currency, t, view.range === r)).join('');
  const inMonth = view.range.startsWith('m:');
  const options = view.months.map((m) => `<option value="m:${esc(m)}"${view.range === `m:${m}` ? ' selected' : ''}>${esc(m.slice(2).replace('-', ''))}</option>`).join('');
  const month = options ? `<form class="month" method="get" action="/payroom"><input type="hidden" name="c" value="${esc(view.currency)}"><select name="r" aria-label="按月"${inMonth ? ' data-active="true"' : ''} onchange="this.form.submit()"><option value="">按月</option>${options}</select></form>` : '';
  const pick = presets.map(([r, t]) => `<option value="${r}"${view.range === r ? ' selected' : ''}>${esc(t)}</option>`).join('');
  const phone = `<form method="get" action="/payroom"><input type="hidden" name="c" value="${esc(view.currency)}"><select class="compact-select range-select" name="r" aria-label="日期" onchange="this.form.submit()">${pick}${options ? `<optgroup label="按月">${options}</optgroup>` : ''}</select></form>`;
  const fxTitle = view.usdCny ? `参考汇率 1 USD = ${view.usdCny.toFixed(2)} CNY` : '';
  const currencies = ['CNY', 'USD'].map((c) => link(view.range, c, c, view.currency === c, c === 'CNY' ? fxTitle : '')).join('');
  return `<nav class="filters">${phone}<div class="switch range" role="group" aria-label="日期">${ranges}</div>${month}<div class="switch" role="group" aria-label="金额显示币种">${currencies}</div></nav>`;
}

function renderDashboard(view) {
  const t = view.totals;
  const stamp = view.syncedAt ? `更新于 ${updatedAt(view.syncedAt)}` : '';
  const metaParts = [stamp, view.latestSalesDate ? `销售数据到 ${view.latestSalesDate.slice(5)}` : '', view.usdCny ? `汇率 ${view.usdCny.toFixed(2)}` : ''].filter(Boolean);
  const brandTitle = metaParts.join(' · ');
  const sync = metaParts.map((item) => `<em class="window-note">${esc(item)}</em>`).join(' ');
  const warnings = [...view.errors];
  if (view.syncStale) warnings.push('超过 3 小时没有同步成功，下面的数字可能不是最新的');
  if (t.unconverted) warnings.push(`有 ${t.unconverted} 份的货币没有汇率，金额里没算`);
  const warn = warnings.length ? `<div class="note">${warnings.map((w) => `<div>${esc(w)}</div>`).join('')}</div>` : '';
  const metric = (label, value, note = '', title = '') => `<article class="metric"${title ? ` title="${esc(title)}"` : ''}><span>${esc(label)}</span><strong>${value}</strong><em>${note}</em></article>`;
  const isAll = view.range === 'all';
  const latest = view.latest;
  const p = view.pulse;
  const delta = (prev, what = p.prevLabel) => `${what} ${prev}`;
  const lead = (text, rest) => (rest ? `<span class="wide-only">${text} · </span>${rest}` : text);
  const f = view.analytics.funnel;
  const soldTitle = t.iapSold > 0
    ? (t.appSold > 0 ? `内购解锁 ${int(t.iapSold)} 份 · 买断下载 ${int(t.appSold)} 份` : `内购解锁 ${int(t.iapSold)} 份`)
    : '';
  const hasFreeConv = t.freeDownloads > 0 && f.firstDownloads > 0;
  const convCard = hasFreeConv
    ? metric(
      '试用到付费',
      f.unlockRate !== null ? percent(f.unlockRate) : '没有',
      `下载 ${int(f.firstDownloads)}${f.downloadRate !== null ? ` (${percent(f.downloadRate)})` : ''} · 解锁 ${int(f.purchases)}`,
      f.pageViews ? `产品页浏览 ${int(f.pageViews)} · 端到端转化 ${f.purchaseRate !== null ? percent(f.purchaseRate) : '--'}` : '',
    )
    : metric('产品页转化', f.pageViews ? percent(f.purchases / f.pageViews) : '没有', f.pageViews ? `浏览 ${int(f.pageViews)} · 购买 ${int(f.purchases)}` : '');
  const metrics = [
    metric('最新到手', latest ? money(latest.proceeds, view.currency) : '没有', latest ? `${esc(latest.date.slice(5))} 售出 ${int(latest.units)} 份${latest.free ? ` · 免费 ${int(latest.free)}` : ''}` : ''),
    metric(isAll ? '累计到手' : '到手', money(t.proceeds, view.currency), p.prev ? lead(`销售额 ${money(t.net, view.currency)}`, delta(money(p.prev.proceeds, view.currency))) : `销售额 ${money(t.net, view.currency)}${isAll ? `<span class="wide-only"> · 自 ${esc(view.from.slice(2))}</span>` : ''}`),
    metric(isAll ? '累计售出' : '售出', `${int(t.sold)} 份`, p.prev ? lead(`退款 ${int(t.refunded)}`, delta(`${int(p.prev.sold)} 份`)) : (t.refunded ? `退款 ${int(t.refunded)} 份 · ${percent(t.refundRate)}` : '没有退款'), soldTitle),
    settledMetric(view, metric),
    metric('日均到手', p.daily ? money(p.daily.proceeds, view.currency) : '没有', p.daily ? `日均 ${p.daily.sold.toFixed(1).replace(/\.0$/, '')} 份` : ''),
    convCard,
    metric('App Store 曝光', f.impressions ? int(f.impressions) : '没有', f.impressions ? `点进产品页 ${percent(f.pageViews / f.impressions)}` : ''),
    metric(isAll ? '官网累计访问' : '官网访问', view.traffic.available ? int(view.traffic.sessions) : '没有', view.traffic.available ? (p.trafficPrev ? lead(`页面浏览 ${int(view.traffic.views)}`, delta(int(p.trafficPrev.sessions))) : `页面浏览 ${int(view.traffic.views)}`) : ''),
  ].join('');
  // Pairs share a 12-column row on desktop; a lone half expands to full width.
  const pair = (a, b) => (a && b ? a + b : (a || b).replace(/class="panel([^"]*)\bspan-\d+/, 'class="panel$1span-12'));
  const panels = [
    pair(chart(view), monthSection(view)),
    pair(recentSection(view), countryTable(view)),
    briefSection(view),
    visitorsSection(view),
    searchSection(view),
    channels(view),
    asoSection(view),
    pair(splitTable(view, '设备', view.devices, (k) => k, '设备', 'span-6'), storeSection(view)),
    pair(financeSection(view), refundsSection(view)),
    otherDownloadsSection(view).replace('span-6', 'span-12'),
    reviewsSection(view),
  ].join('');
  // Fit compact selects to their active option width so single-row headers stay crisp.
  const fit = `<script>(function(){function fitSelect(s){if(!s.options.length)return;var st=getComputedStyle(s);var m=document.createElement('span');m.textContent=s.options[s.selectedIndex].text;m.style.cssText='position:absolute;visibility:hidden;white-space:pre';['fontFamily','fontSize','fontWeight','fontVariantNumeric','letterSpacing'].forEach(function(k){m.style[k]=st[k];});document.body.appendChild(m);s.style.width=Math.ceil(m.getBoundingClientRect().width+parseFloat(st.paddingLeft)+parseFloat(st.paddingRight)+parseFloat(st.borderLeftWidth)+parseFloat(st.borderRightWidth)+2)+'px';m.remove();}document.querySelectorAll('.compact-select').forEach(function(s){fitSelect(s);s.addEventListener('change',function(){fitSelect(s);});});})();</script>`;
  const body = `<header class="topbar"><div class="brand"${brandTitle ? ` title="${esc(brandTitle)}"` : ''}><h1>Payroom</h1><div class="sync">${sync}</div></div>${controls(view)}</header><main>${warn}<div class="metrics">${metrics}</div><div class="board">${panels}</div></main>${fit}`;
  return shell('妙言 Payroom', body);
}

module.exports = { esc, renderDashboard, renderLogin, renderMessage };
