// node scripts/test-payroom.mjs
// Fixture rows copy the shape of real App Store Connect reports. The one that
// matters: a refund row has negative Units and Customer Price but a POSITIVE
// Developer Proceeds, so a naive sum of proceeds would add refunds.
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import zlib from 'node:zlib';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const lib = require('../api/_payroom-lib.js');
const page = require('../api/_payroom-page.js');

const HEAD = 'Provider\tProvider Country\tSKU\tDeveloper\tTitle\tVersion\tProduct Type Identifier\tUnits\tDeveloper Proceeds\tBegin Date\tEnd Date\tCustomer Currency\tCountry Code\tCurrency of Proceeds\tApple Identifier\tCustomer Price\tPromo Code\tParent Identifier\tSubscription\tPeriod\tCategory\tCMB\tDevice\tSupported Platforms\tProceeds Reason\tPreserved Pricing\tClient\tOrder Type';
const row = ({ type, units, proceeds, date, cur, country, price, device = 'iPhone', promo = ' ', version = '4.6.1' }) =>
  `APPLE\tUS\tcom.tw93.miaoyan\tx\tMiaoYan\t${version}\t${type}\t${units}\t${proceeds}\t${date}\t${date}\t${cur}\t${country}\t${cur}\t6759252269\t${price}\t${promo}\t \t \t \tProductivity\t \t${device}\tiOS and macOS\t \t \t \t `;

const report = [
  HEAD,
  row({ type: '1F', units: 3, proceeds: '76.89', date: '11/05/2026', cur: 'CNY', country: 'CN', price: '88.00' }),
  row({ type: '1F', units: -1, proceeds: '76.89', date: '11/06/2026', cur: 'CNY', country: 'CN', price: '-88.00' }),
  row({ type: 'F1', units: 1, proceeds: '11.04', date: '10/28/2026', cur: 'USD', country: 'US', price: '12.99', device: 'Desktop' }),
  row({ type: 'F1', units: 1, proceeds: '0', date: '10/28/2026', cur: 'USD', country: 'US', price: '0.00', device: 'Desktop', promo: 'CR-RW' }),
  row({ type: 'F7', units: 40, proceeds: '0', date: '10/28/2026', cur: 'USD', country: 'US', price: '0', device: 'Desktop' }),
  row({ type: '3F', units: 2, proceeds: '0', date: '10/28/2026', cur: 'USD', country: 'US', price: '0' }),
].join('\n');

const state = lib.emptyState();
state.sales.rows = lib.salesRowsFromReport(report).sort((a, b) => (a[0] < b[0] ? -1 : 1));
state.fx = { rates: { USD: 1, CNY: 7 } };

let checks = 0;
const eq = (a, b, what) => { assert.deepEqual(a, b, what); checks += 1; };
const near = (a, b, what) => { assert.ok(Math.abs(a - b) < 1e-6, `${what}: ${a} vs ${b}`); checks += 1; };

const today = '2026-11-08';
const all = lib.buildView(state, { range: 'all', currency: 'CNY', today }).totals;
eq(all.sold, 4, 'three units in one row count as three, plus the Mac sale');
eq(all.refunded, 1, 'the refund row counts once');
eq(all.netUnits, 3, 'net units');
near(all.gross, 3 * 88 + 12.99 * 7, 'gross is units times price');
near(all.refundAmount, 88, 'refund amount');
near(all.net, 3 * 88 + 12.99 * 7 - 88, 'net subtracts the refund');
near(all.proceeds, 2 * 76.89 + 11.04 * 7, 'a refund takes its proceeds back even though the column is positive');
near(all.refundRate, 1 / 4, 'refund rate');
eq(all.free, 1, 'a promo code is not a sale');
eq(all.update, 40, 'updates stay out of sales');
eq(all.redownload, 2, 'redownloads stay out of sales');

const usd = lib.buildView(state, { range: 'all', currency: 'USD', today }).totals;
near(usd.gross, (3 * 88) / 7 + 12.99, 'USD view converts CNY and keeps USD');

const view = lib.buildView(state, { range: '7d', currency: 'CNY', today });
eq([view.from, view.to], ['2026-11-01', '2026-11-07'], '7d is seven complete days ending yesterday');
eq(view.totals.sold, 3, 'the window drops the October sale');
eq(view.countries[0].refunded, 1, 'the refund reaches the country split');
eq(view.devices[0].refunded, 1, 'the refund reaches the device split');
near(view.devices[0].proceeds, 2 * 76.89, 'device proceeds net of the refund');
eq(view.refunds.length, 1, 'the refund is listed');

const noFx = lib.emptyState();
noFx.sales.rows = state.sales.rows;
noFx.fx = { rates: { USD: 1 } };
eq(lib.buildView(noFx, { range: 'all', currency: 'USD', today }).totals.unconverted, 4, 'a currency without a rate is flagged, not silently zero');

eq(lib.financeRowsFromReport('Start Date\tEnd Date\tQuantity\tExtended Partner Share\tPartner Share Currency\tCountry Of Sale\tProduct Type Identifier\n05/31/2026\t06/27/2026\t2\t121.02\tCNY\tCN\tF1\nTotal_Rows\t5\n\nCountry Of Sale\tCN').length, 1, 'finance summary lines are not rows');
eq(lib.fiscalPeriods('2026-11-08').slice(-3), ['2026-12', '2027-01', '2027-02'], 'November 2026 is FY27 period 2');

const spec = lib.ANALYTICS_REPORTS.downloads;
const parsed = lib.parseTsv('Date\tDownload Type\tSource Type\tSource Info\tDevice\tTerritory\tCounts\n2026-11-01\tFirst-time download\tWeb Referrer\tmiaoyan.app\tiPhone\tCN\t5\n2026-11-01\tRedownload\tApp Store Search\t\tiPhone\tCN\t9');
state.analytics.reports.downloads = lib.compactAnalyticsRows(spec, parsed);
state.analytics.reports.purchases = lib.compactAnalyticsRows(lib.ANALYTICS_REPORTS.purchases, lib.parseTsv('Date\tSource Type\tSource Info\tDevice\tTerritory\tPurchases\tProceeds in USD\tSales in USD\n2026-11-01\tWeb Referrer\tmiaoyan.app\tiPhone\tCN\t2\t20\t26'));
const a = lib.buildView(state, { range: '7d', currency: 'CNY', today }).analytics;
eq(a.funnel.firstDownloads, 5, 'redownloads are not first downloads');
eq(a.sources[0].type, 'Web Referrer', 'the source that sold ranks first');
eq(a.sources[0].purchases, 2, 'purchases by source');
near(a.sources[0].proceeds, 140, 'source proceeds convert from USD');
{
  // The real reports write source types in sentence case, the docs in title case.
  const named = lib.emptyState();
  named.analytics.reports.purchases = { '2026-11-01': [['App Store search', '', 'iPhone', 'CN', 1, 10, 13]] };
  const channelHtml = page.renderDashboard(lib.buildView(named, { range: '7d', today }));
  assert.ok(channelHtml.includes('App Store 搜索') && !channelHtml.includes('App Store search'), 'a sentence-case source type still gets its Chinese name');
  checks += 1;
}

state.sales.dates = { '2026-11-05': 'ok', '2026-11-06': 'ok', '2026-11-07': 'none' };
state.traffic = {
  days: { '2026-11-05': [10, 8, 20], '2026-11-06': [5, 4, 6], '2023-01-01': [99, 99, 99] },
  sources: [['2026-11-05', 'github.com', 7], ['2026-11-05', '(direct)', 3], ['2026-11-06', 'github.com', 5]],
};
const week = lib.buildView(state, { range: '7d', currency: 'CNY', today });
eq([week.traffic.sessions, week.traffic.views], [15, 26], 'traffic sums inside the window only');
eq(week.traffic.sources[0], { source: 'github.com', count: 12, clicks: 0 }, 'sources sum across days');
// The comparison and the daily average count only days Apple has reported:
// 11-07 is not in yet, so this week is 11-01 to 11-06 against 10-25 to 10-30.
eq(week.pulse.daily.days, 6, 'the daily average divides by reported days');
near(week.pulse.daily.proceeds, (2 * 76.89) / 6, 'daily proceeds net of the refund');
eq(week.pulse.prev, null, 'no comparison when history does not reach the previous window');
eq(week.monthProgress.prev, null, 'no month comparison before the first sale');
eq([week.monthProgress.month, week.monthProgress.sold], ['2026-11', 3], 'this month runs to the newest report');
{
  const p = lib.emptyState();
  p.sales.rows = lib.salesRowsFromReport([
    HEAD,
    row({ type: '1F', units: 2, proceeds: '76.89', date: '10/01/2026', cur: 'CNY', country: 'CN', price: '88.00' }),
    row({ type: '1F', units: 1, proceeds: '76.89', date: '10/26/2026', cur: 'CNY', country: 'CN', price: '88.00' }),
    row({ type: '1F', units: 1, proceeds: '76.89', date: '10/31/2026', cur: 'CNY', country: 'CN', price: '88.00' }),
    row({ type: '1F', units: 4, proceeds: '76.89', date: '11/03/2026', cur: 'CNY', country: 'CN', price: '88.00' }),
  ].join('\n')).sort((a, b) => (a[0] < b[0] ? -1 : 1));
  p.sales.dates = { '2026-11-06': 'ok' };
  p.fx = { rates: { USD: 1, CNY: 7 } };
  p.traffic = { days: { '2026-10-20': [1, 0, 1], '2026-10-25': [4, 0, 4], '2026-10-28': [50, 0, 50], '2026-11-02': [9, 0, 9] }, sources: [] };
  const v = lib.buildView(p, { range: '7d', currency: 'CNY', today });
  eq(v.pulse.prev.sold, 1, 'the previous window stops as many days early as this one: 10-31 is left out');
  eq(v.pulse.trafficPrev.sessions, 4, 'traffic compares the same days a week earlier, cut where GA stops (11-02)');
  const mv = lib.buildView(p, { range: 'month', currency: 'CNY', today });
  eq([mv.pulse.prev.sold, mv.pulse.prevLabel], [2, '上月同期'], '当月 compares with last month to the same day');
  eq(v.pulse.prevLabel, '上期', 'a rolling window compares with the one before it');
  const html = page.renderDashboard(v);
  assert.ok(html.includes('上期 1 份') && html.includes('上月同期'), 'the cards show the previous figures');
  assert.ok(html.includes('href="/assets/icon-64.png"') && html.includes('rel="apple-touch-icon" href="/assets/icon-180.png"'), 'the tab and home-screen icons are the site\'s own');
  checks += 1;
}
const recent = Object.fromEntries(week.recent.map((d) => [d.date, d]));
assert.ok(week.recent.length > 0, 'the daily table has rows');
assert.ok(week.recent.every((d) => !d.known || d.sold || d.refunded), 'a known day with no income or refund is left out');
checks += 2;
eq(recent['2026-11-05'].sold, 3, 'a day with sales');
near(recent['2026-11-06'].proceeds, -76.89, 'a day with only a refund goes negative');
eq(recent['2026-11-06'].refunded, 1, 'the refund reaches the daily table');
eq(recent['2026-11-07'].known, false, 'a day past the newest report is unknown, not zero');
eq(recent['2026-11-05'].sessions, 10, 'site visits sit beside the income');
eq(recent['2026-11-07'].sessions, null, 'a day past the newest GA day is unknown, not zero');
eq(lib.buildView(state, { today }).trafficStale, null, 'GA one or two days behind is normal');
eq(lib.buildView(state, { today: '2026-11-20' }).trafficStale, '2026-11-06', 'a long silence is called out');
eq(week.latest.date, '2026-11-05', 'the newest income ignores a later refund-only day');
near(week.latest.proceeds, 3 * 76.89, 'the newest income counts every unit that day');
eq(lib.buildView(state, { today }).range, 'all', 'the default view is everything');
eq(lib.buildView(state, { today }).traffic.sessions, 114, 'all counts traffic from before the first sale');

// ---- the daily sales table -------------------------------------------------
{
  const daily = lib.emptyState();
  daily.fx = { rates: { USD: 1, CNY: 7 } };
  daily.sales.rows = [
    ['2026-10-20', '1F', 1, 76.89, 'CNY', 88, 'CNY', 'CN', 'iPhone', '', ''],
    ['2026-11-05', '1F', 2, 76.89, 'CNY', 88, 'CNY', 'CN', 'iPhone', '', ''],
    ['2026-11-05', 'F1', 1, 11.04, 'USD', 12.99, 'USD', 'US', 'Desktop', '', ''],
  ];
  daily.sales.dates = { '2026-10-20': 'ok', '2026-11-05': 'ok', '2026-11-06': 'ok' };
  // 11-05 is known, so the channel report's count for it is never shown; 11-07
  // is past the newest sales report, so its channel count stands in.
  daily.analytics.reports.purchases = {
    '2026-11-05': [['App Store search', '', 'iPhone', 'CN', 9, 90, 99]],
    '2026-11-07': [['App Store search', '', 'iPhone', 'CN', 2, 22, 26], ['Web referrer', '', 'Desktop', 'US', -1, -11, -13]],
  };
  const wk = lib.buildView(daily, { range: '7d', currency: 'CNY', today });
  const byDate = Object.fromEntries(wk.recent.map((d) => [d.date, d]));
  eq(byDate['2026-10-20'], undefined, 'the daily table follows the chosen range');
  eq(byDate['2026-11-05'].sold, 3, 'a known day keeps the sales report count');
  eq(byDate['2026-11-05'].estimate, null, 'a known day never takes the channel count');
  eq(byDate['2026-11-05'].mix, [{ country: 'CN', device: 'iPhone', units: 2 }, { country: 'US', device: 'Mac', units: 1 }], 'a day lists where its units went');
  eq(byDate['2026-11-07'].known, false, 'a day past the newest report stays unknown');
  eq(byDate['2026-11-07'].estimate.purchases, 1, 'the estimate nets a refund in the channel report');
  near(byDate['2026-11-07'].estimate.proceeds, 11 * 7, 'the estimate converts from USD');
  eq(byDate['2026-11-04'].estimate, null, 'an unknown day the channel report lacks has no estimate');
  eq(byDate['2026-11-06'], undefined, 'a reported day with no sales stays out');
  eq(lib.buildView(daily, { range: 'all', today }).recent.some((d) => d.date === '2026-10-20'), true, 'all keeps the whole history');
  eq(lib.buildView(daily, { range: 'm:2026-10', today }).recent.every((d) => d.date.startsWith('2026-10')), true, 'a month lists only its own days');
  const dailyHtml = page.renderDashboard(wk);
  assert.ok(dailyHtml.includes('中国 iPhone 2、美国 Mac 1'), 'the mix is rendered');
  assert.ok(dailyHtml.includes('按渠道报告估算') && dailyHtml.includes('约 1'), 'the estimate is marked as one');
  checks += 2;
}

state.reviews = [{ rating: 5, title: '<img src=x onerror=alert(1)>', body: '<script>alert(1)</script>', nickname: 'a"b', territory: 'CHN', created: '2026-11-01T00:00:00Z' }];
const html = page.renderDashboard(lib.buildView(state, { range: 'all', currency: 'CNY', today }));
assert.ok(!html.includes('<script>alert(1)'), 'a review body is escaped');
assert.ok(!html.includes('<img src=x'), 'a review title is escaped');
assert.ok(html.includes('&lt;script&gt;alert(1)'), 'the escaped text still shows');
checks += 3;
const fresh = lib.emptyState();
assert.ok(page.renderDashboard(lib.buildView(fresh, { today })).includes('<h1>Payroom</h1>'), 'an empty store still renders');
checks += 1;

// ---- runSync against a stubbed network ----------------------------------
const { privateKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
Object.assign(process.env, {
  ASC_PRIVATE_KEY: privateKey.export({ type: 'pkcs8', format: 'pem' }),
  ASC_KEY_ID: 'k', ASC_ISSUER_ID: 'i', ASC_VENDOR_NUMBER: '1',
  BLOB_READ_WRITE_TOKEN: 'vercel_blob_rw_store_x',
  MIAOYAN_GA_PROPERTY_ID: '1', MIAOYAN_GA_SERVICE_ACCOUNT_JSON: '{bad',
});
const SYNC_NOW = new Date('2026-11-08T12:00:00Z');
const answer = (status, body = '') => new Response(body, { status });
function stub({ blob, sales, json = () => answer(500) }) {
  const writes = [];
  globalThis.fetch = async (url, init = {}) => {
    const u = String(url);
    if (u.includes('.blob.vercel-storage.com')) return blob();
    if (u.includes('/api/blob/')) { writes.push(JSON.parse(zlib.gunzipSync(init.body).toString())); return answer(200, '{}'); }
    if (u.includes('/v1/salesReports')) return sales(u);
    return json(u, init);
  };
  return writes;
}
const absent = () => answer(404);
const stored = (value) => () => answer(200, zlib.gzipSync(JSON.stringify(value)));
const salesFor = (date, body) => (u) => (u.includes(`reportDate]=${date}`) ? answer(200, body) : answer(404));

let writes = stub({ blob: () => answer(503), sales: () => answer(404) });
await assert.rejects(lib.runSync({ now: SYNC_NOW }), /blob read 503/, 'an unreadable store stops the sync');
eq(writes.length, 0, 'an unreadable store is never overwritten');

writes = stub({ blob: absent, sales: () => answer(404) });
await assert.rejects(lib.runSync({ now: SYNC_NOW }), /第一次同步/, 'a first run with nothing does not create the store');
eq(writes.length, 0, 'a first run with nothing writes nothing');

const renamed = 'Date\tCount\n2026-11-05\t1';
const seeded = lib.emptyState();
seeded.sales.rows = [['2026-01-01', 'F1', 1, 60, 'CNY', 88, 'CNY', 'CN', 'Desktop', '', '4.0.0']];
writes = stub({ blob: stored(seeded), sales: salesFor('2026-11-05', renamed) });
await lib.runSync({ now: SYNC_NOW, budgetMs: 1000 });
const afterRename = writes[writes.length - 1];
eq(afterRename.sales.dates['2026-11-05'], undefined, 'a report with renamed columns is not marked done');
assert.ok(afterRename.errors.some((e) => e.includes('缺字段')), 'a renamed column is reported on the page');
eq(afterRename.sales.rows.length, 1, 'a failed part keeps the rows it had');
checks += 1;
assert.ok(writes.length >= 2, 'sales are saved before the channel reports run');
checks += 1;

writes = stub({ blob: stored(seeded), sales: (u) => { if (u.includes('reportDate]=2026-11-05')) throw new TypeError('fetch failed'); return salesFor('2026-11-06', report)(u); } });
await lib.runSync({ now: SYNC_NOW, budgetMs: 1000 });
const afterDrop = writes[writes.length - 1];
eq(afterDrop.sales.dates['2026-11-05'], undefined, 'a dropped connection leaves that day to retry');
eq(afterDrop.sales.dates['2026-11-06'], 'ok', 'the other days still land');
assert.ok(afterDrop.sales.rows.length > 1, 'and keep their rows');
checks += 1;
const dropView = lib.buildView(afterDrop, { today });
eq(Object.fromEntries(dropView.recent.map((d) => [d.date, d.known]))['2026-11-05'], false, 'a day that failed reads as unknown, not zero');

// ---- traffic counts only the product's own pages -------------------------
{
  const gaBodies = [];
  const { privateKey: gaKey } = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
  process.env.MIAOYAN_GA_SERVICE_ACCOUNT_JSON = JSON.stringify({ client_email: 'a@b.c', private_key: gaKey.export({ type: 'pkcs8', format: 'pem' }) });
  stub({
    blob: stored(seeded),
    sales: () => answer(404),
    json: (u, init) => {
      if (u.includes('oauth2')) return answer(200, JSON.stringify({ access_token: 't' }));
      if (u.includes('analyticsdata')) { gaBodies.push(JSON.parse(init.body)); return answer(200, '{"rows":[]}'); }
      return answer(500);
    },
  });
  await lib.runSync({ now: SYNC_NOW, budgetMs: 1000 });
  // Daily, then each breakdown for the last year and folded before it;
  // App Store clicks (by source and by page) start 2026-11-09, so they have no older half.
  eq(gaBodies.length, 11, 'every traffic query ran');
  assert.ok(gaBodies.some((b) => JSON.stringify(b).includes('"store_click"')), 'App Store clicks are asked for');
  assert.ok(gaBodies.some((b) => JSON.stringify(b.dimensions).includes('countryId')) && gaBodies.some((b) => JSON.stringify(b.dimensions).includes('sessionDefaultChannelGroup')), 'countries and channels are asked for');
  assert.ok(gaBodies.some((b) => JSON.stringify(b.dimensions).includes('pagePath')), 'pages are asked for');
  assert.ok(gaBodies[0].metrics.some((m) => m.name === 'newUsers'), 'new users ride on the daily query');
  checks += 4;
  for (const body of gaBodies) {
    const filter = JSON.stringify(body.dimensionFilter);
    assert.ok(filter.includes('"miaoyan.app"') && filter.includes('/cats'), 'each query is limited to the site');
    checks += 1;
  }
  process.env.MIAOYAN_GA_SERVICE_ACCOUNT_JSON = '{bad';
}

// ---- a part fails quietly while its last success is recent ---------------
{
  const gaBodies = [];
  const { privateKey: gaKey } = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
  process.env.MIAOYAN_GA_SERVICE_ACCOUNT_JSON = JSON.stringify({ client_email: 'a@b.c', private_key: gaKey.export({ type: 'pkcs8', format: 'pem' }) });
  const warm = JSON.parse(JSON.stringify(seeded));
  warm.traffic = {
    v: 3,
    fullAt: new Date(SYNC_NOW.getTime() - 3600e3).toISOString(),
    days: { '2026-10-01': [50, 40, 60], '2026-11-07': [1, 1, 1] },
    sources: [['2022-06-01', 'old.com', 9], ['2026-10-01', 'github.com', 50], ['2026-11-07', 'stale.com', 1]],
  };
  warm.health = { traffic: { ok: new Date(SYNC_NOW.getTime() - 3600e3).toISOString() }, fx: { ok: new Date(SYNC_NOW.getTime() - 3600e3).toISOString() } };
  let gaDown = false;
  let fxCalls = 0;
  const ga = (u, init) => {
    if (u.includes('oauth2')) return answer(200, JSON.stringify({ access_token: 't' }));
    if (u.includes('er-api')) { fxCalls += 1; return answer(500); }
    if (u.includes('analyticsdata')) {
      if (gaDown) throw new DOMException('The operation was aborted due to timeout', 'TimeoutError');
      const body = JSON.parse(init.body);
      gaBodies.push(body);
      const two = body.dimensions.length === 2;
      return answer(200, JSON.stringify({ rows: [{ dimensionValues: two ? [{ value: '20261108' }, { value: 'github.com' }] : [{ value: '20261108' }], metricValues: two ? [{ value: '4' }] : [{ value: '4' }, { value: '3' }, { value: '5' }] }] }));
    }
    return answer(500);
  };
  writes = stub({ blob: stored(warm), sales: () => answer(404), json: ga });
  await lib.runSync({ now: SYNC_NOW, budgetMs: 1000 });
  const merged = writes[writes.length - 1];
  eq(gaBodies.length, 7, 'a run after a fresh full pull asks GA only for the recent days');
  eq(gaBodies[0].dateRanges[0], { startDate: '2026-11-05', endDate: 'today' }, 'the recent window ends at GA\'s own today');
  eq(merged.traffic.days['2026-10-01'], [50, 40, 60], 'older days survive the patch');
  eq(merged.traffic.days['2026-11-07'], undefined, 'a recent day GA no longer lists reads as no visits');
  eq(merged.traffic.days['2026-11-08'], [4, 3, 5], 'the newest day lands');
  eq(merged.traffic.sources.map((r) => r[1]), ['old.com', 'github.com', 'github.com'], 'older sources survive and recent ones are replaced');
  eq(fxCalls, 0, 'a part not due yet is skipped');

  // A snapshot from before the breakdowns is pulled whole on the next run.
  gaBodies.length = 0;
  const unversioned = JSON.parse(JSON.stringify(warm));
  delete unversioned.traffic.v;
  writes = stub({ blob: stored(unversioned), sales: () => answer(404), json: ga });
  await lib.runSync({ now: SYNC_NOW, budgetMs: 1000 });
  eq([gaBodies.length, writes[writes.length - 1].traffic.v], [11, 3], 'an old snapshot is pulled whole and marked');

  // A breakdown that fails in the hourly patch keeps its rows; visits still land.
  const shaky = (u, init) => (u.includes('analyticsdata') && JSON.stringify(JSON.parse(init.body).dimensions).includes('countryId') ? answer(500) : ga(u, init));
  const kept = JSON.parse(JSON.stringify(merged));
  kept.traffic.countries = [['2026-10-01', 'CN', 7]];
  writes = stub({ blob: stored(kept), sales: () => answer(404), json: shaky });
  await lib.runSync({ now: SYNC_NOW, budgetMs: 1000 });
  const patched = writes[writes.length - 1];
  eq([patched.traffic.countries, patched.traffic.days['2026-11-08']], [[['2026-10-01', 'CN', 7]], [4, 3, 5]], 'a failed breakdown keeps its rows while visits land');

  gaDown = true;
  writes = stub({ blob: stored(merged), sales: () => answer(404), json: ga });
  await lib.runSync({ now: new Date(SYNC_NOW.getTime() + 3600e3), budgetMs: 1000 });
  const quiet = writes[writes.length - 1];
  assert.ok(!quiet.errors.some((e) => e.includes('官网流量')), 'one timeout right after a success stays off the page');
  assert.ok(quiet.health.traffic.error.includes('timeout'), 'but is kept for later');
  eq(quiet.traffic.days['2026-11-08'], [4, 3, 5], 'and the data it had stays');
  checks += 2;

  writes = stub({ blob: stored(quiet), sales: () => answer(404), json: ga });
  await lib.runSync({ now: new Date(SYNC_NOW.getTime() + 8 * 3600e3), budgetMs: 1000 });
  assert.ok(writes[writes.length - 1].errors.some((e) => e.includes('官网流量没同步成功')), 'a failure past its stale window reaches the page');
  checks += 1;
  process.env.MIAOYAN_GA_SERVICE_ACCOUNT_JSON = '{bad';
}

// ---- the quick run asks for yesterday only and writes only when it landed --
{
  const quickNow = new Date('2026-11-08T14:10:00Z');
  const base = JSON.parse(JSON.stringify(seeded));
  let asked = [];
  writes = stub({ blob: stored(base), sales: (u) => { asked.push(/reportDate\]=([\d-]+)/.exec(u)[1]); return answer(404); } });
  eq((await lib.quickSales({ now: quickNow })).quick, '2026-11-07 not out yet', 'a report not out yet is said so');
  eq([asked, writes.length], [['2026-11-07'], 0], 'only yesterday is asked for, and nothing is written');
  asked = [];
  writes = stub({ blob: stored(base), sales: (u) => { asked.push(1); return salesFor('2026-11-07', report)(u); } });
  eq((await lib.quickSales({ now: quickNow })).quick, '2026-11-07 landed', 'a report that came out lands');
  eq([writes.length, writes[0].sales.dates['2026-11-07']], [1, 'ok'], 'and is written once');
  const landed = writes[0];
  asked = [];
  writes = stub({ blob: stored(landed), sales: () => { asked.push(1); return answer(404); } });
  await lib.quickSales({ now: quickNow });
  eq([asked.length, writes.length], [0, 0], 'once in, the quick run asks Apple nothing');
}

// ---- the page ------------------------------------------------------------
const bad = lib.emptyState();
bad.sales.rows = [['2026-11-01', '1F', -1, 5, 'USD', 5, '', 'US', 'iPhone', '', '4.0.0']];
assert.ok(page.renderDashboard(lib.buildView(bad, { today })).includes('退款明细'), 'a blank currency does not take the page down');
checks += 1;
const lateRefund = lib.emptyState();
lateRefund.fx = { rates: { USD: 1, CNY: 7 } };
lateRefund.sales.rows = [['2026-11-05', '1F', 3, 10, 'CNY', 20, 'CNY', 'CN', 'iPhone', '', ''], ['2026-11-05', '1F', -1, 10, 'CNY', 20, 'CNY', 'CN', 'iPhone', '', '']];
near(lib.buildView(lateRefund, { today }).latest.proceeds, 20, 'the newest income nets a same-day refund');

// Days Apple has not reported yet are pending, never zero: the chart's money
// line stops at the last reported day instead of dropping to the axis.
const pendingTail = lib.emptyState();
pendingTail.fx = { rates: { USD: 1, CNY: 7 } };
pendingTail.sales.rows = [['2026-11-05', '1F', 2, 10, 'CNY', 20, 'CNY', 'CN', 'Mac', '', ''], ['2026-11-06', '1F', 1, 10, 'CNY', 20, 'CNY', 'CN', 'Mac', '', '']];
pendingTail.sales.dates = { '2026-11-05': 'ok', '2026-11-06': 'ok' };
const pendingView = lib.buildView(pendingTail, { today });
assert.ok(pendingView.series.some((p) => p.key > '2026-11-06'), 'the window reaches past the last report');
assert.deepEqual(pendingView.series.map((p) => p.pending), pendingView.series.map((p) => p.key > '2026-11-06'), 'every day after the last report is pending, none before');
const pendingPath = (page.renderDashboard(pendingView).match(/class="chart-line"[^>]*><path d="([^"]+)"/) || [])[1] || '';
const lastX = Number((pendingPath.match(/[ML]([\d.]+) [\d.]+$/) || [])[1]);
const index = pendingView.series.findIndex((p) => p.key === '2026-11-06');
near(lastX, ((index + 0.5) / pendingView.series.length) * 100, 'the line ends on the last reported day', 0.01);
assert.ok(page.renderDashboard(lib.buildView(lateRefund, { today })).includes('<div class="metrics"><article class="metric"><span>最新到手</span>'), 'the newest day leads the metrics');
checks += 1;

// ---- the login form, as a browser posts it ------------------------------
process.env.MIAOYAN_PAYROOM_PASSWORD = 'yes@!';
process.env.MIAOYAN_PAYROOM_SESSION_SECRET = 'session';
const handler = (await import('../api/payroom.js')).default;
function call(method, headers = {}, body = undefined) {
  return new Promise((resolve) => {
    const seen = {};
    const res = { statusCode: 200, setHeader(k, v) { seen[k.toLowerCase()] = v; }, end(html) { resolve({ status: this.statusCode, headers: seen, html: String(html || '') }); } };
    handler({ method, headers, url: '/payroom', body }, res);
  });
}
// A browser under no-referrer posts `Origin: null`, and curl sends none: the login
// has to work for both, because an Origin check locked the maintainer out while
// every curl test passed.
eq((await call('POST', { host: 'miaoyan.app', origin: 'null' }, { password: 'yes@!' })).status, 303, 'the right password logs in with Origin: null');
eq((await call('POST', { host: 'miaoyan.app', origin: 'https://miaoyan.app' }, { password: 'yes@!' })).status, 303, 'the right password logs in with the real Origin');
eq((await call('POST', { host: 'miaoyan.app', origin: 'null' }, { password: 'no' })).status, 401, 'a wrong password is refused');

// ---- the view comes back as it was left, USD otherwise -------------------
const q = (url, cookie) => handler.query({ url, headers: cookie ? { cookie } : {} });
eq(JSON.stringify(q('/payroom').view), JSON.stringify({ range: 'all', currency: 'USD' }), 'nothing picked: everything, in USD');
eq(q('/payroom').cookie, '', 'a bare visit writes nothing');
const picked = q('/payroom?r=m:2026-10&c=CNY').cookie.split(';')[0];
eq(picked, 'miaoyan_payroom_view=m%3A2026-10%7CCNY', 'a pick is remembered');
eq(JSON.stringify(q('/payroom', picked).view), JSON.stringify({ range: 'm:2026-10', currency: 'CNY' }), 'a bare visit opens the saved view');
eq(JSON.stringify(q('/payroom?c=USD', picked).view), JSON.stringify({ range: 'm:2026-10', currency: 'USD' }), 'a currency pick keeps the saved range');
eq(JSON.stringify(q('/payroom', 'miaoyan_payroom_view=bogus%7CEUR').view), JSON.stringify({ range: 'all', currency: 'USD' }), 'a bad saved value falls back');

// ---- Mole's reading: 当月, month progress, records, countries, payouts, alerts
{
  const mk = (date, units, country = 'CN', price = 88, proceeds = 76.89) => [date, '1F', units, proceeds, 'CNY', price, 'CNY', country, 'iPhone', '', ''];
  const st = lib.emptyState();
  st.fx = { rates: { USD: 1, CNY: 7 } };
  st.sales.rows = [mk('2026-10-01', 2, 'US'), mk('2026-10-20', 1), mk('2026-11-02', 3), mk('2026-11-05', 1, 'JP'), mk('2026-11-06', -1)];
  // A day Apple reported with no sale still has a report (updates, redownloads).
  for (let d = '2026-10-01'; d <= '2026-11-10'; d = lib.addDays(d, 1)) st.sales.dates[d] = 'ok';
  const T = '2026-11-12';

  const mv = lib.buildView(st, { range: 'month', today: T });
  eq([mv.from, mv.to], ['2026-11-01', '2026-11-11'], '当月 runs from the 1st to yesterday');
  eq(lib.buildView(st, { range: 'month', today: '2026-12-01' }).from, '2026-11-01', 'on the 1st 当月 is the month just ended');
  eq(mv.months.includes('2026-11'), false, '按月 lists closed months only');
  eq(lib.buildView(st, { range: 'm:2026-11', today: T }).range, 'month', 'a remembered running month reads as 当月');

  const mp = mv.monthProgress;
  eq([mp.month, mp.reported, mp.total], ['2026-11', 10, 30], 'progress counts the reported days of the month');
  near(mp.proceeds, 3 * 76.89, 'the month nets its refund');
  near(mp.forecast, (3 * 76.89 / 10) * 30, 'the forecast is the daily mean times the month');
  eq(mp.curve.length, 10, 'the current line stops at the last reported day');
  eq(mp.prev.month, '2026-10', 'the dashed line is the previous month');
  near(mp.prev.proceeds, 3 * 76.89, 'and its whole-month total');
  eq(lib.buildView(st, { range: 'm:2026-10', today: T }).monthProgress.prev, null, 'a previous month sales did not fully cover draws nothing');
  eq(lib.buildView(st, { range: 'm:2026-10', today: T }).monthProgress.forecast, null, 'a closed month has no forecast');

  eq(mv.records.units, { date: '2026-11-02', value: 3 }, 'the unit record is lifetime');
  eq(lib.buildView(st, { range: '7d', today: T }).records.units.date, '2026-11-02', 'whatever the window');

  const all = lib.buildView(st, { range: 'all', today: T });
  const jp = all.countries.find((c) => c.key === 'JP');
  eq(jp.first, '2026-11-05', 'a country carries its first sale date');
  near(jp.share, 1 / 7, 'and its share of units in the window');
  eq(lib.buildView(st, { range: 'month', today: T }).countries.find((c) => c.key === 'CN').first, '2026-10-20', 'the first sale ignores the window');

  st.finance.months = { '2027-01': [{ start: '2026-10-01', end: '2026-10-31', quantity: 3, amount: 180, currency: 'CNY' }] };
  const fin = lib.buildView(st, { range: 'all', today: T }).finance[0];
  near(fin.paid, 3 * 88, 'the payout reads against what buyers paid for the same days');
  near(fin.apple, 3 * 88 - 180, 'Apple\'s share is what buyers paid less refunds and the payout');
  near(fin.rate, 180 / (3 * 88), 'as a rate');
  assert.ok(page.renderDashboard(lib.buildView(st, { range: 'all', today: T })).includes('全期结算'), 'the lifetime payout line renders');
  checks += 1;

  // Each alert is proven to fire on a sample that should light it, and stay
  // dark on one that should not.
  const quiet = lib.emptyState();
  quiet.fx = st.fx;
  quiet.sales.rows = [];
  for (let d = '2026-10-01'; d <= '2026-11-10'; d = lib.addDays(d, 1)) {
    quiet.sales.dates[d] = 'ok';
    if (d <= '2026-11-06') quiet.sales.rows.push(mk(d, 1));
  }
  const rules = (s0, today = '2026-11-11') => lib.buildView(s0, { today }).alerts.map((x) => x.rule);
  eq(rules(quiet), ['连续零销量'], 'four silent days at one a day light the silence rule');
  quiet.sales.rows.push(mk('2026-11-08', 1));
  eq(rules(quiet), [], 'two silent days at one a day stay quiet');
  quiet.sales.rows.push(mk('2026-11-07', -1), mk('2026-11-08', -1));
  eq(rules(quiet), ['退款率'], 'two refunds over 20% of the week light the refund rule');
  eq(rules(quiet, '2026-11-14'), ['退款率', '销售报表'], 'a sales report three days behind is called out');
  quiet.store.versions = [{ platform: 'MAC_OS', version: '4.12.0', state: 'REJECTED' }];
  assert.ok(rules(quiet).includes('审核'), 'a rejected build is called out');
  const brief = page.renderDashboard(lib.buildView(quiet, { today: '2026-11-11' }));
  assert.ok(brief.includes('经营简报') && brief.includes('class="alert danger"'), 'crossed rules render as one sentence');
  assert.ok(!page.renderDashboard(lib.buildView(st, { today: T })).includes('经营简报'), 'nothing crossed, no panel');
  checks += 3;
}

// ---- the second pass on Mole's reading: visitors, countries, chart line ----
{
  const mk = (date, units, country = 'CN') => [date, '1F', units, 76.89, 'CNY', 88, 'CNY', country, 'iPhone', '', ''];
  const st = lib.emptyState();
  st.fx = { rates: { USD: 1, CNY: 7 } };
  st.sales.rows = [mk('2026-10-01', 1), mk('2026-10-30', 2, 'US'), mk('2026-11-04', 3), mk('2026-11-05', -1), mk('2026-11-06', 1, 'US')];
  for (let d = '2026-10-01'; d <= '2026-11-10'; d = lib.addDays(d, 1)) st.sales.dates[d] = 'ok';
  st.analytics = { reports: {
    purchases: { '2026-11-04': [['App Store search', '', 'iPhone', 'CN', 3, 33, 39]] },
    discovery: { '2026-11-04': [['Page view', 'App Store search', 'iPhone', 'CN', 60], ['Impression', 'App Store search', 'iPhone', 'CN', 500]] },
  } };
  st.traffic = {
    v: 2,
    days: { '2026-11-01': [100, 0, 120, 70], '2026-11-08': [40, 0, 50, 30], '2026-11-09': [60, 0, 70, 40], '2026-11-10': [50, 0, 60, 20] },
    sources: [['2026-11-09', 'google', 60], ['2026-11-10', 'google', 50]],
    clicks: [['2026-11-09', 'google', 6], ['2026-11-10', 'google', 4]],
    countries: [['2026-11-09', 'CN', 70], ['2026-11-10', 'US', 40]],
    channels: [['2026-11-09', 'Organic Search', 80], ['2026-11-10', 'Direct', 30]],
  };
  const T = '2026-11-11';
  const v = lib.buildView(st, { range: '7d', today: T });
  eq([v.traffic.sessions, v.traffic.newUsers, v.traffic.clicks], [150, 90, 10], 'visits, new users and clicks sum inside the window');
  near(v.traffic.clickRate, 10 / 110, 'the click rate divides by the sessions of days clicks were counted');
  eq(lib.buildView(st, { range: 'm:2026-10', today: T }).traffic.clickRate, null, 'a window before clicks existed has no click rate');
  const legacy = JSON.parse(JSON.stringify(st));
  legacy.traffic = { days: { '2026-11-09': [60, 0, 70] }, sources: [] };
  const lt = lib.buildView(legacy, { range: '7d', today: T }).traffic;
  eq([lt.newUsers, lt.clickRate], [null, null], 'a snapshot from before the pull reads as unknown, not zero');
  eq(v.traffic.sources[0], { source: 'google', count: 110, clicks: 10 }, 'a source carries its clicks');
  eq(v.traffic.channels.map((c) => c.key), ['Organic Search', 'Direct'], 'channels rank by visits');

  const cn = v.countries.find((c) => c.key === 'CN');
  eq([cn.pageViews, cn.refundRate], [60, 1 / 3], 'a country carries its product-page views and refund rate');
  near(cn.storeRate, 3 / 60, 'and purchases per view from the same channel report');
  const us = v.countries.find((c) => c.key === 'US');
  eq(us.prevSold, 2, 'the previous window counts each country on its own');
  eq(v.countriesEver, 2, 'the countries ever bought from');

  const html = page.renderDashboard(v);
  assert.ok(html.includes('访客来源') && html.includes('App Store 点击率') && html.includes('自然搜索') && html.includes('class="mix"'), 'the visitors panel renders its cards and rings');
  assert.ok(/class="chart-line"/.test(html), 'the money line rides over the bars');
  assert.ok(html.includes('购买/浏览') && html.includes('累计 2 个国家和地区买过'), 'the country table carries the store columns');
  checks += 3;

  st.sales.rows.push(mk('2026-11-06', -1), mk('2026-10-30', 4), mk('2026-11-01', -1, 'US'));
  st.sales.rows.sort((a, b) => (a[0] < b[0] ? -1 : 1));
  const alert = lib.buildView(st, { today: T }).alerts.find((a) => a.rule === '退款率');
  assert.ok(alert && alert.text.includes('前 7 天'), 'the refund alert names the week before');
  checks += 1;
}

// ---- the daily sales Mole's Payroom reads --------------------------------
{
  const mk = (date, units, type = '1F', price = 88) => [date, type, units, 76.89, 'CNY', price, 'CNY', 'CN', 'iPhone', '', ''];
  const st = lib.emptyState();
  st.fx = { rates: { USD: 1, CNY: 7 } };
  st.syncedAt = '2026-11-12T10:17:00.000Z';
  st.sales.rows = [mk('2026-11-09', 2), mk('2026-11-09', -1), mk('2026-11-10', 1), mk('2026-11-10', 5, '1F', 0), mk('2026-11-10', 3, '3F')];
  st.sales.dates = { '2026-11-09': 'ok', '2026-11-10': 'ok', '2026-11-11': 'none' };
  const feed = lib.salesFeed(st);
  eq(feed.days, { '2026-11-09': [2, 2514], '2026-11-10': [1, 1257] }, 'paid units and buyer-paid USD cents per Apple day, refunds, free and redownloads left out');
  const pageView = lib.buildView(st, { range: 'all', today: '2026-11-12', currency: 'USD' });
  eq(feed.netDays, { '2026-11-09': 1098, '2026-11-10': 1098 }, 'what Apple pays out per day, a refund taken off the day it was reported');
  eq(Math.round(pageView.totals.proceeds * 100), 2197, 'the page\'s own proceeds, within a cent of the two days');
  eq([Object.values(feed.days).reduce((a, d) => a + d[0], 0), Math.round(pageView.totals.gross * 100)], [pageView.totals.sold, Object.values(feed.days).reduce((a, d) => a + d[1], 0)], 'the same units and gross as the page');
  eq([feed.through, feed.timeZone, feed.generatedAt], ['2026-11-10', 'America/Los_Angeles', '2026-11-12T10:17:00.000Z'], 'through is the last day Apple reported, not a 404 day');
  const gap = structuredClone(st);
  delete gap.sales.dates['2026-11-09'];
  gap.sales.dates['2026-11-08'] = 'ok';
  gap.sales.rows.unshift(mk('2026-11-07', 1, '1F', 10), mk('2026-11-08', 1, '1F', 10));
  gap.sales.rows[0][6] = 'XXX';
  gap.sales.dates['2026-11-07'] = 'ok';
  const gapFeed = lib.salesFeed(gap);
  eq(gapFeed.days['2026-11-09'][2], 1, 'a day before through whose report never came is marked incomplete, not counted as whole');
  eq(gapFeed.days['2026-11-07'][2], 1, 'a currency with no rate marks its day incomplete');
  const noNet = structuredClone(st);
  noNet.sales.rows[0][4] = 'XXX';
  eq(lib.salesFeed(noNet).days['2026-11-09'][2], 1, 'proceeds in a currency with no rate mark the day too');
  eq([gapFeed.days['2026-11-08'].length, gapFeed.days['2026-11-10'].length], [2, 2], 'whole days carry no mark');

  const ask = (headers) => new Promise((resolve) => {
    const seen = {};
    const res = { statusCode: 200, setHeader(k, v) { seen[k.toLowerCase()] = v; }, end(body) { resolve({ status: this.statusCode, headers: seen, body: String(body || '') }); } };
    handler({ method: 'GET', headers, url: '/payroom?feed=sales' }, res);
  });
  delete process.env.MIAOYAN_PAYROOM_FEED_TOKEN;
  eq((await ask({ authorization: 'Bearer ' })).status, 401, 'no token configured, no feed');
  process.env.MIAOYAN_PAYROOM_FEED_TOKEN = 'feed-token';
  for (const headers of [{}, { authorization: 'Bearer wrong' }, { authorization: 'Bearer yes@!' }, { authorization: 'Bearer session' }]) {
    const r = await ask(headers);
    eq([r.status, r.body, r.headers['cache-control']], [401, '{"ok":false}', 'private, no-store, max-age=0'], 'the feed opens only with its own token');
  }
  delete process.env.MIAOYAN_PAYROOM_FEED_TOKEN;
}

// ---- search performance: Search Console, soft on every failure ------------
{
  const { privateKey: gaKey } = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
  process.env.MIAOYAN_GA_SERVICE_ACCOUNT_JSON = JSON.stringify({ client_email: 'a@b.c', private_key: gaKey.export({ type: 'pkcs8', format: 'pem' }) });
  const scBodies = [];
  const scopes = [];
  let scMode = 'ok';
  const sc = (u, init) => {
    if (u.includes('oauth2')) {
      scopes.push(new URLSearchParams(String(init.body)).get('assertion'));
      return answer(200, JSON.stringify({ access_token: 't' }));
    }
    if (u.includes('searchconsole.googleapis.com')) {
      assert.ok(u.includes(encodeURIComponent('sc-domain:miaoyan.app')), 'the domain property is the one asked');
      if (scMode === 'down') return answer(403, '{}');
      const body = JSON.parse(init.body);
      scBodies.push(body);
      const dim = body.dimensions[0];
      if (scMode === 'empty') return answer(200, '{}');
      if (!dim) return answer(200, JSON.stringify({ rows: [{ clicks: 12, impressions: 600, ctr: 0.02, position: 8.4 }] }));
      if (dim === 'date') {
        const rows = [];
        for (let d = body.startDate; d <= body.endDate; d = lib.addDays(d, 1)) {
          rows.push({ keys: [d], clicks: 2, impressions: 90, ctr: 0.022, position: 8.1 });
        }
        return answer(200, JSON.stringify({ rows }));
      }
      if (dim === 'page') return answer(200, JSON.stringify({ rows: [{ keys: ['https://miaoyan.app/zh/blog/a'], clicks: 9, impressions: 300, ctr: 0.03, position: 6 }, { keys: ['https://miaoyan.app/tools/markdown-to-pdf/'], clicks: 5, impressions: 400, ctr: 0.0125, position: 9 }, { keys: ['https://miaoyan.app/'], clicks: 3, impressions: 900, ctr: 0.0033, position: 12 }] }));
      return answer(200, JSON.stringify({ rows: [{ keys: ['妙言'], clicks: 5, impressions: 100, ctr: 0.05, position: 1.2 }, { keys: ['markdown 编辑器'], clicks: 7, impressions: 200, ctr: 0.035, position: 5 }, { keys: ['ghost'], clicks: 0, impressions: 0, ctr: 0, position: 0 }] }));
    }
    return answer(500);
  };
  const jwtScope = () => JSON.parse(Buffer.from(scopes[0].split('.')[1], 'base64url').toString()).scope;
  const warmSearch = lib.emptyState();
  warmSearch.sales.rows = seeded.sales.rows;
  warmSearch.traffic = { v: 3, fullAt: SYNC_NOW.toISOString(), days: { '2026-11-05': [50, 40, 80, 30] }, sources: [], pages: [['2026-11-05', '/zh/blog/a', 30], ['2026-11-05', '/tools/markdown-to-pdf', 20]], pageClicks: [['2026-11-05', '/zh/blog/a', 3]] };
  warmSearch.health = { traffic: { ok: SYNC_NOW.toISOString() }, fx: { ok: SYNC_NOW.toISOString() } };

  writes = stub({ blob: stored(warmSearch), sales: () => answer(404), json: sc });
  await lib.runSync({ now: SYNC_NOW, budgetMs: 1000 });
  const got = writes[writes.length - 1];
  eq(jwtScope().split(' ').sort(), ['https://www.googleapis.com/auth/analytics.readonly', 'https://www.googleapis.com/auth/webmasters.readonly'], 'the token asks for GA and Search Console read');
  eq(scBodies.length, 9, 'two windows of four reads (queries, cur total, prev total, daily), plus the page read');
  eq([got.search.windows.d7.from, got.search.windows.d7.to, got.search.windows.d7.previousTo], ['2026-10-30', '2026-11-05', '2026-10-29'], 'a window ends three days back and the previous one sits right before it');
  eq(got.search.windows.d7.queries.map((q) => q.query), ['markdown 编辑器'], 'zero-impression and brand queries stay out of the non-brand table');
  eq(got.search.windows.d7.brandSplit.brandClicks, 5, 'brand clicks are counted separately');
  eq(got.search.windows.d7.brandSplit.otherClicks, 7, 'non-brand clicks are counted separately');
  eq(got.search.pages.rows[0].page, '/zh/blog/a', 'pages keep the path only');
  const sv = lib.buildView(got, { today });
  const html = page.renderDashboard(sv);
  assert.ok(!html.includes('[class*=" s"]'), 'never use substring wildcard that collapses .panel.search to 1/12 width');
  assert.ok(html.includes('max-width:1600px') && html.includes('--bg:#f9f8f4') && html.includes('--accent:#144A74'), 'aligned to Mole dimensions and palette');
  assert.ok(html.includes('class="panel span-12 seo-panel"'), 'search panel explicitly spans all 12 columns');
  assert.ok(html.includes('<h2>搜索表现</h2>') && html.includes('markdown 编辑器') && html.includes('/zh/blog/a') && html.includes('近 30 天'), 'the panel draws windows, queries and pages');
  assert.ok(html.includes('非品牌点击') && html.includes('按页面语言') && html.includes('class="mini-spark"') && html.includes('class="seo-lead-bar"'), 'Mole SEO growth blocks render');
  assert.ok(html.includes('Markdown to pdf') && html.includes('工具') && html.includes('热门页面'), 'tool/blog pages get humanized labels');
  checks += 6;
  eq(html.split('/zh/blog/a').length - 1, 2, 'each page path appears once in GA 热门页面 and once in GSC 热门搜索页面');
  eq(html.split('markdown 编辑器').length - 1, 12, 'each window pre-renders three sort views (title + text x 3 sorts x 2 windows)');
  checks += 2;

  // Verification anomaly detection & CTR relief (two-pass baseline).
  const spamQueries = [
    { query: 'spam zero click', clicks: 0, impressions: 20000, ctr: 0, position: 8.5 },
    ...Array.from({ length: 24 }, (_, idx) => ({
      query: `markdown tool ${idx}`,
      clicks: 10 + idx,
      impressions: 200 + idx * 10,
      ctr: (10 + idx) / (200 + idx * 10),
      position: idx < 10 ? 4 + idx * 0.5 : 15 + idx * 0.5,
    })),
  ];
  const th = lib.seoThresholds(spamQueries);
  eq(lib.seoQueryLabel(spamQueries[0], th), 'verify', 'zero-click extreme-impression query is flagged verify');
  const labeledSpam = spamQueries.map((q) => ({ ...q, label: lib.seoQueryLabel(q, th) }));
  const totalImp = spamQueries.reduce((s, q) => s + q.impressions, 0);
  const totalClk = spamQueries.reduce((s, q) => s + q.clicks, 0);
  const relief = lib.seoVerificationRelief({ clicks: totalClk, impressions: totalImp }, labeledSpam);
  assert.ok(relief && relief.rows === 1 && relief.ctr > totalClk / totalImp, 'CTR relief excludes flagged verify rows');
  checks += 1;

  // Legacy v1 search snapshot remains readable before next cron upgrades it.
  const legacyV1 = structuredClone(got);
  legacyV1.search.v = 1;
  delete legacyV1.search.windows.d7.thresholds;
  delete legacyV1.search.windows.d7.brandSplit;
  delete legacyV1.search.windows.d7.daily;
  delete legacyV1.search.pages.locales;
  const legacyHtml = page.renderDashboard(lib.buildView(legacyV1, { today }));
  assert.ok(legacyHtml.includes('<h2>搜索表现</h2>') && legacyHtml.includes('按页面语言'), 'v1 search snapshots render seamlessly');
  checks += 1;

  // Authenticated ?format=json export.
  const loginRes = await call('POST', { host: 'miaoyan.app', origin: 'https://miaoyan.app' }, { password: 'yes@!' });
  const cookieHeader = String(loginRes.headers['set-cookie'] || '').split(';')[0];
  writes = stub({ blob: stored(got), sales: () => answer(404) });
  const jsonReq = (headers) => new Promise((resolve) => {
    const seen = {};
    const res = { statusCode: 200, setHeader(k, v) { seen[k.toLowerCase()] = v; }, end(body) { resolve({ status: this.statusCode, headers: seen, body: String(body || '') }); } };
    handler({ method: 'GET', headers, url: '/payroom?format=json&r=7d&c=USD' }, res);
  });
  const unauthJson = await jsonReq({});
  assert.ok(unauthJson.headers['content-type'].includes('text/html') && !unauthJson.body.startsWith('{"ok":true'), 'unauthenticated format=json gets login page, never JSON');
  const authJson = await jsonReq({ cookie: cookieHeader });
  const parsedJson = JSON.parse(authJson.body);
  eq([authJson.status, parsedJson.ok, parsedJson.range, parsedJson.currency], [200, true, '7d', 'USD'], 'authenticated format=json exports the full view');
  checks += 1;

  // A run already past its budget leaves Search Console for the next one.
  scBodies.length = 0;
  writes = stub({ blob: stored(warmSearch), sales: () => answer(404), json: sc });
  await lib.runSync({ now: SYNC_NOW, budgetMs: -1 });
  eq(scBodies.length, 0, 'no Search Console read past the budget');
  checks += 1;

  // Unreachable, empty, and unconfigured reads draw nothing and keep the rest.
  for (const mode of ['down', 'empty']) {
    scMode = mode;
    writes = stub({ blob: stored(warmSearch), sales: () => answer(404), json: sc });
    await lib.runSync({ now: SYNC_NOW, budgetMs: 1000 });
    const bad = writes[writes.length - 1];
    assert.ok(!bad.errors.some((e) => e.includes('搜索')), `${mode}: no warning on the page`);
    const out = page.renderDashboard(lib.buildView(bad, { today }));
    assert.ok(!out.includes('搜索表现') && out.includes('<h1>Payroom</h1>'), `${mode}: no panel, page intact`);
    checks += 2;
  }
  // A failure after a success keeps the last panel and marks it stale.
  scMode = 'ok';
  writes = stub({ blob: stored(warmSearch), sales: () => answer(404), json: sc });
  await lib.runSync({ now: SYNC_NOW, budgetMs: 1000 });
  const good = writes[writes.length - 1];
  scMode = 'down';
  const later = JSON.parse(JSON.stringify(good));
  later.health.search = {};
  writes = stub({ blob: stored(later), sales: () => answer(404), json: sc });
  await lib.runSync({ now: new Date(SYNC_NOW.getTime() + 7 * 3600e3), budgetMs: 1000 });
  const kept = writes[writes.length - 1];
  assert.ok(page.renderDashboard(lib.buildView(kept, { today })).includes('上次成功同步的结果'), 'an outage keeps the last panel marked');
  assert.ok(!kept.health.search.ok, 'a soft failure is retried on the next run');
  checks += 2;
  process.env.MIAOYAN_GA_SERVICE_ACCOUNT_JSON = '{bad';
  scMode = 'ok';
  writes = stub({ blob: stored(warmSearch), sales: () => answer(404), json: sc });
  await lib.runSync({ now: SYNC_NOW, budgetMs: 1000 });
  assert.ok(!page.renderDashboard(lib.buildView(writes[writes.length - 1], { today })).includes('搜索表现'), 'bad credentials draw no panel');
  checks += 1;
}

// ---- device-split App Store funnel, ASO tracking, and release markers ----
{
  // 1. Device-split App Store funnel
  const devState = lib.emptyState();
  devState.fx = { rates: { USD: 1, CNY: 7.2 } };
  devState.sales.rows = [['2026-12-07', '1F', 2, 11, 'USD', 12.99, 'USD', 'US', 'iPhone', '', '4.14.0']];
  devState.sales.dates = { '2026-12-07': 'ok' };
  devState.analytics.reports = {
    discovery: {
      '2026-12-07': [
        ['Impressions', 'App Store Search', 'iPhone', 'US', 500],
        ['Product Page Views', 'App Store Search', 'iPhone', 'US', 50],
        ['Impressions', 'App Store Search', 'Desktop', 'US', 200],
        ['Product Page Views', 'App Store Search', 'Desktop', 'US', 40],
      ],
    },
    purchases: {
      '2026-12-07': [
        ['App Store Search', '', 'iPhone', 'US', 2, 22, 25.98],
        ['App Store Search', '', 'Desktop', 'US', 4, 44, 51.96],
      ],
    },
    downloads: {
      '2026-12-07': [
        ['First-time download', 'App Store Search', '', 'iPhone', 'US', 2],
        ['First-time download', 'App Store Search', '', 'Desktop', 'US', 4],
      ],
    },
    installs: {
      '2026-12-07': [
        ['Install', 'iPhone', 'US', 3],
        ['Deletion', 'iPhone', 'US', 1],
      ],
    },
    sessions: {
      '2026-12-07': [['iPhone', 'US', 19]],
    },
  };
  const devView = lib.buildView(devState, { range: '7d', currency: 'USD', today: '2026-12-09' });
  const iphoneFunnel = devView.analytics.devices.find((d) => d.device === 'iPhone');
  const macFunnel = devView.analytics.devices.find((d) => d.device === 'Mac');
  eq([iphoneFunnel.impressions, iphoneFunnel.pageViews, iphoneFunnel.purchases, iphoneFunnel.installs, iphoneFunnel.deletions, iphoneFunnel.sessions], [500, 50, 2, 3, 1, 19], 'iPhone App Store funnel aggregates all 5 reports');
  near(iphoneFunnel.viewRate, 0.1, 'iPhone view rate');
  near(iphoneFunnel.purchaseRate, 0.04, 'iPhone purchase rate');
  eq([macFunnel.impressions, macFunnel.pageViews, macFunnel.purchases], [200, 40, 4], 'Desktop normalizes to Mac in device funnel');
  const devHtml = page.renderDashboard(devView);
  assert.ok(devHtml.includes('App Store 渠道与漏斗') && devHtml.includes('按设备漏斗') && devHtml.includes('<td>iPhone</td>') && devHtml.includes('<td>Mac</td>'), 'device funnel table renders cleanly');
  checks += 1;

  // 2. Release markers from appcast.xml
  const parsedRels = lib.parseAppcastReleases('<rss><channel><item><title>4.14.0</title><pubDate>Mon, 07 Dec 2026 14:43:35 +0000</pubDate></item></channel></rss>');
  eq(parsedRels, [{ date: '2026-12-07', version: '4.14.0' }], 'parseAppcastReleases extracts version and Pacific date');
  const dec7Point = devView.series.find((p) => p.key === '2026-12-07');
  assert.ok(dec7Point && dec7Point.releases.includes('4.14.0'), 'series attaches bundled appcast release to matching day');
  assert.ok(devHtml.includes('chart-rel-dot') && devHtml.includes('发版 V4.14.0'), 'revenue chart draws release marker and tooltip');
  checks += 2;

  // 3. ASO sync + 7-day rank delta + rendering
  const origFetch = global.fetch;
  global.fetch = async (u) => {
    const s = String(u);
    if (s.includes('/lookup?') && s.includes('country=us')) {
      return answer(200, JSON.stringify({ results: [{ averageUserRating: 4.8, userRatingCount: 12, version: '4.14.0', formattedPrice: '$12.99' }] }));
    }
    if (s.includes('/lookup?') && s.includes('country=cn')) {
      return answer(200, JSON.stringify({ results: [{ averageUserRating: 5, userRatingCount: 5, version: '4.14.0', formattedPrice: '¥88.00' }] }));
    }
    if (s.includes('/search?') && s.includes('country=us') && s.includes('markdown%20note')) {
      return answer(200, JSON.stringify({ results: [{ trackId: 1 }, { trackId: 6759252269 }] }));
    }
    if (s.includes('/search?') && s.includes('country=cn') && s.includes(encodeURIComponent('纯文本笔记'))) {
      return answer(200, JSON.stringify({ results: [{ trackId: 6759252269 }] }));
    }
    return answer(200, JSON.stringify({ results: [{ trackId: 999 }] }));
  };
  try {
    devState.aso = {
      v: 1,
      syncedAt: '2026-12-02T00:00:00Z',
      ratings: {},
      days: {
        '2026-12-02': {
          us: { 'markdown note': 21 },
          cn: { '纯文本笔记': 5 },
        },
      },
    };
    await lib.syncAso(devState, '2026-12-09', new Date('2026-12-09T07:00:00Z'));
  } finally {
    global.fetch = origFetch;
  }
  const asoView = lib.buildView(devState, { range: '7d', currency: 'USD', today: '2026-12-09' });
  const usNote = asoView.aso.storefronts.us.rows.find((r) => r.term === 'markdown note');
  const cnPlain = asoView.aso.storefronts.cn.rows.find((r) => r.term === '纯文本笔记');
  eq([usNote.rank, usNote.prevRank, usNote.delta], [2, 21, 19], 'US rank improvement calculates positive delta');
  eq([cnPlain.rank, cnPlain.prevRank, cnPlain.delta], [1, 5, 4], 'CN rank improvement calculates positive delta');
  const asoHtml = page.renderDashboard(asoView);
  assert.ok(asoHtml.includes('App Store 排名（ASO）') && asoHtml.includes('4.8 ★') && asoHtml.includes('↑19') && asoHtml.includes('↑4'), 'ASO panel renders ratings and rank deltas');
  checks += 1;
}

// ---- IAP unlock (IA1 / IA1-M / FI1) & free-trial two-stage funnel --------
{
  const iapState = lib.emptyState();
  iapState.fx = { rates: { USD: 1, CNY: 7 } };
  iapState.syncedAt = '2026-12-21T02:00:00.000Z';
  const iapReport = [
    HEAD,
    // Upfront paid download before the flip
    row({ type: '1F', units: 1, proceeds: '76.89', date: '12/18/2026', cur: 'CNY', country: 'CN', price: '88.00', device: 'iPhone' }),
    // Free-download + IAP era starts 12/19
    row({ type: '1F', units: 60, proceeds: '0', date: '12/19/2026', cur: 'CNY', country: 'CN', price: '0.00', device: 'iPhone' }),
    row({ type: 'F1', units: 20, proceeds: '0', date: '12/19/2026', cur: 'USD', country: 'US', price: '0.00', device: 'Desktop' }),
    row({ type: 'F1', units: 2, proceeds: '0', date: '12/19/2026', cur: 'USD', country: 'US', price: '0.00', device: 'Desktop', promo: 'CR-RW' }),
    // 12/19 has 0 IAP unlocks yet (still appears in daily table because of free downloads)
    // 12/20 has iOS IA1 + Mac IA1-M + legacy Mac FI1 unlocks, plus an IA1 refund
    row({ type: '1F', units: 45, proceeds: '0', date: '12/20/2026', cur: 'CNY', country: 'CN', price: '0.00', device: 'iPhone' }),
    row({ type: 'IA1', units: 2, proceeds: '76.89', date: '12/20/2026', cur: 'CNY', country: 'CN', price: '88.00', device: 'iPhone' }),
    row({ type: 'IA1-M', units: 1, proceeds: '11.04', date: '12/20/2026', cur: 'USD', country: 'US', price: '12.99', device: 'Desktop' }),
    row({ type: 'FI1', units: 1, proceeds: '11.04', date: '12/20/2026', cur: 'USD', country: 'US', price: '12.99', device: 'Desktop' }),
    row({ type: 'IA1', units: -1, proceeds: '76.89', date: '12/20/2026', cur: 'CNY', country: 'CN', price: '-88.00', device: 'iPhone' }),
  ].join('\n');
  iapState.sales.rows = lib.salesRowsFromReport(iapReport).sort((a, b) => (a[0] < b[0] ? -1 : 1));
  iapState.sales.dates = { '2026-12-18': 'ok', '2026-12-19': 'ok', '2026-12-20': 'ok' };
  iapState.analytics.reports = {
    discovery: {
      '2026-12-20': [
        ['Impressions', 'App Store Search', 'iPhone', 'CN', 1000],
        ['Product Page Views', 'App Store Search', 'iPhone', 'CN', 200],
        ['Impressions', 'App Store Search', 'Desktop', 'US', 400],
        ['Product Page Views', 'App Store Search', 'Desktop', 'US', 80],
      ],
    },
    downloads: {
      '2026-12-20': [
        ['First-time download', 'App Store Search', '', 'iPhone', 'CN', 50],
        ['First-time download', 'App Store Search', '', 'Desktop', 'US', 20],
      ],
    },
    purchases: {
      '2026-12-20': [
        ['App Store Search', '', 'iPhone', 'CN', 2, 22, 25.14],
        ['App Store Search', '', 'Desktop', 'US', 2, 22.08, 25.98],
      ],
    },
  };

  const iapView = lib.buildView(iapState, { range: '7d', currency: 'CNY', today: '2026-12-21' });
  eq([iapView.totals.sold, iapView.totals.appSold, iapView.totals.iapSold, iapView.totals.refunded], [5, 1, 4, 1], 'IA1, IA1-M and FI1 count as IAP sales and refunds net cleanly');
  eq([iapView.totals.free, iapView.totals.freeDownloads, iapView.totals.promo], [127, 125, 2], 'organic free downloads stay separate from promo codes');
  near(iapView.totals.proceeds, 2 * 76.89 + 2 * 11.04 * 7, 'IAP refund subtracts proceeds just like app refunds');
  eq([iapView.latest.date, iapView.latest.units, iapView.latest.free], ['2026-12-20', 4, 45], 'latest income carries IAP units and same-day free downloads');

  // Daily table keeps a free-download-only day (12/19) visible alongside IAP unlock day (12/20)
  const iapRecent = Object.fromEntries(iapView.recent.map((d) => [d.date, d]));
  eq([iapRecent['2026-12-19'].free, iapRecent['2026-12-19'].sold], [80, 0], 'free-only day stays in daily table without counting promo codes');
  eq([iapRecent['2026-12-20'].free, iapRecent['2026-12-20'].sold, iapRecent['2026-12-20'].refunded], [45, 4, 1], 'IAP day carries both free downloads and IAP unlocks');

  // Two-stage funnel metrics
  near(iapView.analytics.funnel.downloadRate, 70 / 280, 'funnel download rate is firstDownloads / pageViews');
  near(iapView.analytics.funnel.unlockRate, 4 / 70, 'funnel unlock rate is purchases / firstDownloads');
  const macDev = iapView.analytics.devices.find((d) => d.device === 'Mac');
  near(macDev.downloadRate, 20 / 80, 'device download rate');
  near(macDev.unlockRate, 2 / 20, 'device unlock rate');

  // salesFeed for Mole includes IA1/IA1-M/FI1 revenue and exports organic freeDays separately
  const iapFeed = lib.salesFeed(iapState);
  eq(iapFeed.days['2026-12-18'], [1, 1257], 'pre-flip upfront app sale');
  eq(iapFeed.days['2026-12-19'], undefined, 'free-only day does not add paid units to Mole');
  eq(iapFeed.days['2026-12-20'], [4, Math.round((88 / 7) * 2 * 100) + Math.round(12.99 * 100) + Math.round(12.99 * 100)], 'IA1, IA1-M and FI1 flow into Mole sales feed');
  eq(iapFeed.freeDays, { '2026-12-19': 80, '2026-12-20': 45 }, 'organic freeDays exclude promo codes');

  // Rendered HTML includes all upgraded surfaces
  const iapHtml = page.renderDashboard(iapView);
  assert.ok(iapHtml.includes('试用到付费') && iapHtml.includes('免费 45') && iapHtml.includes('内购解锁 4 份 · 买断下载 1 份'), 'top KPI cards show trial-to-paid, latest free count, and IAP split title');
  assert.ok(iapHtml.includes('<th scope="col">免费</th>') && iapHtml.includes('<td>80</td>'), 'daily sales table renders free downloads column and free-only day');
  assert.ok(iapHtml.includes('<th scope="col">首次下载</th>') && iapHtml.includes('<th scope="col">解锁率</th>'), 'device funnel renders first downloads and unlock rate');
  assert.ok(iapHtml.includes('<td>免费下载</td><td>125</td>') && iapHtml.includes('<td>兑换码</td><td>2</td>'), 'other downloads splits free downloads and promo codes');
  checks += 4;
}

// App-level isolation: account-wide Sales & Finance reports must ignore sibling
// apps under the same vendorNumber (Yado, Clam, etc.) while keeping MiaoYan app
// rows and MiaoYan IAP rows (whose Apple Identifier differs and Parent Identifier
// carries com.tw93.miaoyan).
{
  const mixedSales = [
    HEAD,
    // MiaoYan free download
    `APPLE\tUS\tcom.tw93.miaoyan\tx\tMiaoYan\t4.15.2\t1F\t1000\t0\t12/19/2026\t12/19/2026\tCNY\tCN\tCNY\t6759252269\t0.00\t \t \t \t \tProductivity\t \tiPhone\tiOS and macOS\t \t \t \t `,
    // MiaoYan IAP unlock (own Apple Identifier, Parent Identifier = com.tw93.miaoyan)
    `APPLE\tUS\tcom.tw93.miaoyan.unlock\tx\tMiaoYan Pro\t\tIA1-M\t1\t11.04\t12/19/2026\t12/19/2026\tUSD\tUS\tUSD\t6999999999\t12.99\t \tcom.tw93.miaoyan\t \t \tProductivity\t \tDesktop\tiOS and macOS\t \t \t \t `,
    // Sibling app Yado free downloads & hypothetical paid IAP
    `APPLE\tUS\tcom.tw93.yado\tx\tYado\t1.7.0\t1F\t85\t0\t12/19/2026\t12/19/2026\tCNY\tCN\tCNY\t6835864021\t0.00\t \t \t \t \tUtilities\t \tiPhone\tiOS\t \t \t \t `,
    `APPLE\tUS\tcom.tw93.yado.pro\tx\tYado Pro\t\tIA1\t2\t8.50\t12/19/2026\t12/19/2026\tUSD\tUS\tUSD\t6888888888\t9.99\t \tcom.tw93.yado\t \t \tUtilities\t \tiPhone\tiOS\t \t \t \t `,
    // Sibling app Clam free downloads
    `APPLE\tUS\tcom.tw93.clam\tx\tClam\t0.11.0\t1F\t12\t0\t12/19/2026\t12/19/2026\tUSD\tUS\tUSD\t6841946043\t0.00\t \t \t \t \tDeveloper Tools\t \tiPhone\tiOS\t \t \t \t `,
  ].join('\n');
  const filteredSales = lib.salesRowsFromReport(mixedSales);
  eq(filteredSales.length, 2, 'sales report keeps MiaoYan app + MiaoYan IAP and drops Yado/Clam rows');
  eq(filteredSales[0][2], 1000, 'MiaoYan free download count excludes Yado and Clam');
  eq(filteredSales[1][1], 'IA1-M', 'MiaoYan IAP row matched via Parent Identifier survives filter');

  const mixedFinance = [
    'Start Date\tEnd Date\tVendor Identifier\tQuantity\tExtended Partner Share\tPartner Share Currency\tApple Identifier\tCountry Of Sale\tProduct Type Identifier',
    '11/01/2026\t11/28/2026\tcom.tw93.miaoyan\t3\t230.67\tCNY\t6759252269\tCN\t1F',
    '11/01/2026\t11/28/2026\tcom.tw93.miaoyan.unlock\t1\t11.04\tUSD\t6999999999\tUS\tIA1-M',
    '11/01/2026\t11/28/2026\tcom.tw93.yado.pro\t4\t34.00\tUSD\t6888888888\tUS\tIA1',
    '11/01/2026\t11/28/2026\tcom.tw93.clam\t2\t10.00\tUSD\t6841946043\tUS\t1F',
    'Total_Rows\t4',
  ].join('\n');
  const filteredFinance = lib.financeRowsFromReport(mixedFinance);
  eq(filteredFinance.length, 2, 'finance report keeps MiaoYan app + MiaoYan IAP and drops sibling apps');
  eq(filteredFinance.map((r) => r.quantity), [3, 1], 'finance quantities belong strictly to MiaoYan');
}

console.log(`payroom: ${checks} checks passed`);
