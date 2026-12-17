/* The Dark Blue Book: pages built on Cloudflare's side, readable without JavaScript (0.3.25).
   /news      every news story as plain HTML, for search engines, AI tools and anyone without JavaScript
   /news.xml  the same stories as an RSS feed
   0.5.7: /news shows the latest 4 weeks, grouped by week, with the editor's take where there is one;
   /news/YYYY-MM is one month's stories (the archive, linked from /news); /sitemap.xml lists them
   /jobs      open job ads as plain HTML (0.3.40): the public teaser only (title, location, workplace, type, date),
              never the organisation, salary or how to apply, which are for signed-in members in the app
   /jobs/<8 hex>  one job ad's teaser (0.3.41), with its own title and share preview, linking to app#job-<8 hex>
   /polls, /polls/<code>  public poll pages (crosstabs module, 13 Dec 2026; see the Crosstabs block below)
   Only these paths reach this worker (see _routes.json); everything else is served as static files.
   Live and preview read the live book; any other address reads the sandbox, as the app does. */
const LIVE_HOSTS = ['app.darkbluebook.com', 'preview.darkbluebook.com', 'preview.dbb-2k3.pages.dev', 'dbb-2k3.pages.dev'];
const DB = {
  live: ['https://mntfwjwjcfdanxfpipgm.supabase.co', 'sb_publishable_XfrmGdoOfFhWgK0ybagpdA_MxfVZauP'],
  sandbox: ['https://kttiojuuynaznqrcwbyy.supabase.co', 'sb_publishable_x3NTVTSCTWkt3aaYtsncwA__-Xd-tt2'],
};
const APP = 'https://app.darkbluebook.com/';
const STYLE = `<style>
:root{--navy:#12264d;--ink:#0e1d3a;--muted:#5a6680;--line:#dde3ee;--bg:#f6f8fc;--surface:#fff;--link:#1d5fc4}
@media (prefers-color-scheme:dark){:root{--ink:#e8edf7;--muted:#9aa6bf;--line:#2a3550;--bg:#0b1428;--surface:#111d36;--link:#8db4ff}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.5 system-ui,-apple-system,"Segoe UI",sans-serif}
header{background:var(--navy);color:#f2f5fb;padding:16px}header a{color:inherit;text-decoration:none}header .b{font:600 22px Georgia,serif}header p{margin:2px 0 0;opacity:.75;font-size:13px}
main{max-width:760px;margin:0 auto;padding:20px 16px 48px}h1{font:600 28px Georgia,serif;margin:8px 0 4px}.n{color:var(--muted);margin:0 0 20px}
ol{list-style:none;margin:0;padding:0}li{background:var(--surface);border:1px solid var(--line);border-radius:8px;padding:14px 16px;margin:0 0 12px}
h2{font-size:17px;margin:0}h3{font:600 15px system-ui,sans-serif;margin:22px 0 8px;color:var(--muted)}
.tk{margin:8px 0 0;font-style:italic;border-left:3px solid var(--link);padding-left:10px}.tk span{font-style:normal;color:var(--muted);font-size:13px}
.arch{display:flex;flex-wrap:wrap;gap:6px 14px;padding:0;list-style:none}.arch li{background:none;border:0;padding:0;margin:0}a{color:var(--link)}h2 a{color:var(--ink)}.m{margin:4px 0 0;color:var(--muted);font-size:13px}.t{margin:6px 0 0;font-size:14px}.k{color:var(--muted);font-size:12px}
.app{display:inline-block;margin:0 8px 8px 0;padding:8px 14px;border-radius:6px;background:var(--navy);color:#fff;text-decoration:none;font-size:14px}
footer{color:var(--muted);font-size:13px;margin-top:24px}
</style>`;
const KINDS = { person: 'Person', team: 'Team', club: 'Yacht club', org: 'Organisation', event: 'Event', entry: 'Entry', class: 'Boat class', venue: 'Venue', record: 'Record' };
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const host = (u) => { try { return new URL(u).hostname.replace(/^www\./, ''); } catch { return ''; } };
const day = (d) => d ? new Date(d + 'T12:00:00Z').toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' }) : '';

async function stories(hostname) {
  const [url, key] = LIVE_HOSTS.includes(hostname) ? DB.live : DB.sandbox;
  const q = (cols) => fetch(`${url}/rest/v1/stories?select=${cols},story_entities(entities(id,name,type))&limit=2000`, { headers: { apikey: key } });
  let r = await q('id,url,title,published,created_at,take,take_by');
  if (!r.ok) r = await q('id,url,title,published,created_at'); // before the take columns exist
  if (!r.ok) throw new Error('stories ' + r.status);
  const rows = await r.json();
  return rows.map((s) => ({
    ...s,
    ents: (s.story_entities || []).map((t) => t.entities).filter(Boolean).sort((a, b) => a.name.localeCompare(b.name)),
  })).sort((a, b) => (b.published || '').localeCompare(a.published || '') || (b.created_at || '').localeCompare(a.created_at || ''));
}

const weekOf = (d) => { if (!d) return ''; const t = new Date(d + 'T12:00:00Z'); return new Date(t - ((t.getUTCDay() + 6) % 7) * 864e5).toISOString().slice(0, 10); };
const monthName = (m) => new Date(m + '-15T12:00:00Z').toLocaleDateString('en-GB', { month: 'long', year: 'numeric', timeZone: 'UTC' });
const months = (list) => [...new Set(list.map((s) => (s.published || '').slice(0, 7)).filter(Boolean))];

function item(s) {
  const h = host(s.url), d = day(s.published);
  const ents = s.ents.map((e) => `<a href="${APP}#${encodeURIComponent(e.id)}">${esc(e.name)}</a> <span class="k">${esc(KINDS[e.type] || '')}</span>`).join(', ');
  return `<li><article><h2><a href="${esc(s.url)}" rel="noopener">${esc(s.title || h || 'Read the story')}</a></h2>
<p class="m">${[d && `<time datetime="${esc(s.published)}">${esc(d)}</time>`, h && esc(h)].filter(Boolean).join(' · ')}</p>
${s.take ? `<p class="tk">${esc(s.take)}${s.take_by ? ` <span>— ${esc(s.take_by)}</span>` : ''}</p>` : ''}
${ents ? `<p class="t">In the book: ${ents}</p>` : ''}</article></li>`;
}

/* month: null for /news (latest 4 weeks, by week), or 'YYYY-MM' for one month's archive page */
function html(all, month) {
  const list = month ? all.filter((s) => (s.published || '').startsWith(month)) : all;
  const groups = new Map();
  list.forEach((s) => { const k = month ? 'm' : weekOf(s.published); if (!groups.has(k)) groups.set(k, []); groups.get(k).push(s); });
  const keys = [...groups.keys()].filter((k) => month || k).slice(0, month ? 1 : 4);
  const shown = keys.flatMap((k) => groups.get(k));
  const body = keys.map((k) => `${month ? '' : `<h3>Week of ${esc(day(k))}</h3>`}<ol>\n${groups.get(k).map(item).join('\n')}\n</ol>`).join('\n');
  const ms = months(all);
  const arch = ms.length ? `<h3>Archive</h3><ul class="arch">${ms.map((m) => m === month ? `<li><strong>${esc(monthName(m))}</strong></li>` : `<li><a href="${APP}news/${m}">${esc(monthName(m))}</a></li>`).join('')}</ul>` : '';
  const path = month ? `news/${month}` : 'news';
  const title = month ? `Yacht racing news, ${monthName(month)} · The Dark Blue Book` : 'Yacht racing news · The Dark Blue Book';
  const ld = {
    '@context': 'https://schema.org', '@type': 'ItemList', name: month ? `Yacht racing news, ${monthName(month)}` : 'Yacht racing news from The Dark Blue Book',
    itemListElement: shown.slice(0, 100).map((s, i) => ({
      '@type': 'ListItem', position: i + 1,
      item: { '@type': 'NewsArticle', headline: s.title || host(s.url), url: s.url, ...(s.published ? { datePublished: s.published } : {}),
        about: s.ents.map((e) => ({ '@type': e.type === 'person' ? 'Person' : 'Organization', name: e.name, url: `${APP}#${e.id}` })) },
    })),
  };
  const intro = month
    ? `Business news from ${esc(monthName(month))}, curated by the editors and linked to the people, teams, clubs, organisations and events in The Dark Blue Book. ${list.length} ${list.length === 1 ? 'story' : 'stories'}. <a href="${APP}news">Latest news</a>.`
    : `Business news curated by the editors: the deals, appointments, sponsorships and moves that matter to the business of yacht racing, each linked to the people, teams, clubs, organisations and events in The Dark Blue Book. The latest four weeks of stories, newest first; older ones are in the archive below.`;
  return `<!doctype html><html lang="en-GB"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)}</title>
<meta name="description" content="${month ? esc(`Yacht racing business news from ${monthName(month)}, curated by the editors of The Dark Blue Book, the who’s who of yacht racing.`) : 'The latest yacht racing news linked to the people, teams, clubs, organisations and events in The Dark Blue Book, the who’s who of yacht racing. Newest first.'}">
<link rel="canonical" href="${APP}${path}"><link rel="alternate" type="application/rss+xml" title="The Dark Blue Book: yacht racing news" href="${APP}news.xml">
<link rel="icon" href="/icons/icon-32.png" sizes="32x32"><meta name="theme-color" content="#12264d">
<meta property="og:title" content="${esc(title)}"><meta property="og:type" content="website"><meta property="og:url" content="${APP}${path}"><meta property="og:image" content="${APP}og.jpg"><meta property="og:image:width" content="1200"><meta property="og:image:height" content="630"><meta name="twitter:card" content="summary_large_image">
<script type="application/ld+json">${JSON.stringify(ld).replace(/</g, '\\u003c')}</script>
${STYLE}</head><body>
<header><a href="${APP}"><div class="b">The Dark Blue Book</div><p>The who’s who of yacht racing</p></a></header>
<main><h1>${month ? `Yacht racing news: ${esc(monthName(month))}` : 'Yacht racing news'}</h1>
<p class="n">${intro}</p>
<p><a class="app" href="${APP}#yacht-racing-news">Open in the app</a><a class="app" href="${APP}news.xml">RSS feed</a></p>
${body || '<ol><li>No stories yet.</li></ol>'}
${arch}
<footer>Updated ${esc(new Date().toUTCString())}. The book: <a href="${APP}">app.darkbluebook.com</a> · <a href="${APP}privacy">Privacy</a></footer>
</main></body></html>`;
}

function sitemap(all, polls) {
  const u = (p, f) => `<url><loc>${APP}${p}</loc><changefreq>${f}</changefreq></url>`;
  return `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
${[u('', 'daily'), u('news', 'daily'), ...months(all).map((m) => u(`news/${m}`, 'weekly')), u('jobs', 'daily'), u('polls', 'daily'), ...(polls || []).map((p) => u(`polls/${p.short}`, 'daily')), u('privacy', 'monthly')].join('\n')}
</urlset>`;
}

async function jobs(hostname) {
  const [url, key] = LIVE_HOSTS.includes(hostname) ? DB.live : DB.sandbox;
  const r = await fetch(`${url}/rest/v1/rpc/jobs_public`, { method: 'POST', headers: { apikey: key, 'Content-Type': 'application/json' }, body: '{}' });
  if (!r.ok) throw new Error('jobs ' + r.status);
  return r.json();
}
const JOB_TYPES = { full_time: 'Full-time', part_time: 'Part-time', contract: 'Contract', freelance: 'Freelance', crew: 'Crew', internship: 'Internship' };
const JOB_WP = { onsite: '', hybrid: 'hybrid', remote: 'remote' };

function jobsHtml(list) {
  const items = list.map((j) => {
    const d = j.posted_at ? new Date(j.posted_at).toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' }) : '';
    const where = esc(j.location) + (JOB_WP[j.workplace] ? ` (${JOB_WP[j.workplace]})` : '');
    return `<li><article><h2><a href="${APP}jobs/${esc(String(j.id).slice(0, 8))}">${esc(j.title)}</a></h2>
<p class="m">${[where, esc(JOB_TYPES[j.job_type] || ''), d && `Posted <time datetime="${esc(j.posted_at)}">${esc(d)}</time>`].filter(Boolean).join(' · ')}</p></article></li>`;
  }).join('\n');
  return `<!doctype html><html lang="en-GB"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Yacht racing jobs · The Dark Blue Book</title>
<meta name="description" content="Jobs in yacht racing: crew, shore team, commercial and event roles, from The Dark Blue Book, the who’s who of yacht racing. Members see who’s hiring and how to apply.">
<link rel="canonical" href="${APP}jobs">
<link rel="icon" href="/icons/icon-32.png" sizes="32x32"><meta name="theme-color" content="#12264d">
<meta property="og:title" content="Yacht racing jobs · The Dark Blue Book"><meta property="og:type" content="website"><meta property="og:url" content="${APP}jobs"><meta property="og:image" content="${APP}og.jpg"><meta property="og:image:width" content="1200"><meta property="og:image:height" content="630"><meta name="twitter:card" content="summary_large_image">
${STYLE}</head><body>
<header><a href="${APP}"><div class="b">The Dark Blue Book</div><p>The who’s who of yacht racing</p></a></header>
<main><h1>Yacht racing jobs</h1>
<p class="n">Jobs in yacht racing, newest first. ${list.length} open ${list.length === 1 ? 'job' : 'jobs'}. Members of The Dark Blue Book see who’s hiring, the full ad and how to apply.</p>
<p><a class="app" href="${APP}#yacht-racing-jobs">See the jobs in the app</a><a class="app" href="${APP}#apply">Apply to join</a></p>
<ol>
${items || '<li>No jobs posted yet. Organisations in the book can post them; members see the full ads.</li>'}
</ol>
<footer>Updated ${esc(new Date().toUTCString())}. The book: <a href="${APP}">app.darkbluebook.com</a> · <a href="${APP}news">News</a> · <a href="${APP}privacy">Privacy</a></footer>
</main></body></html>`;
}

function jobHtml(j, short) {
  const d = j.posted_at ? new Date(j.posted_at).toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' }) : '';
  const where = j.location + (JOB_WP[j.workplace] ? ` (${JOB_WP[j.workplace]})` : '');
  const type = JOB_TYPES[j.job_type] || '';
  const summary = [where, type].filter(Boolean).join(' · ');
  const title = `${j.title} · ${summary}`;
  return `<!doctype html><html lang="en-GB"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(j.title)} · Yacht racing jobs · The Dark Blue Book</title>
<meta name="description" content="${esc(`${j.title}, ${summary}. A yacht racing job on The Dark Blue Book: members see who’s hiring, the full ad and how to apply.`)}">
<link rel="canonical" href="${APP}jobs/${esc(short)}">
<link rel="icon" href="/icons/icon-32.png" sizes="32x32"><meta name="theme-color" content="#12264d">
<meta property="og:title" content="${esc(title)}"><meta property="og:description" content="Yacht racing job on The Dark Blue Book. Members see who’s hiring, the full ad and how to apply."><meta property="og:type" content="website"><meta property="og:url" content="${APP}jobs/${esc(short)}"><meta property="og:image" content="${APP}og.jpg"><meta property="og:image:width" content="1200"><meta property="og:image:height" content="630"><meta name="twitter:card" content="summary_large_image">
${STYLE}</head><body>
<header><a href="${APP}"><div class="b">The Dark Blue Book</div><p>The who’s who of yacht racing</p></a></header>
<main><p class="n"><a href="${APP}jobs">Yacht racing jobs</a></p>
<h1>${esc(j.title)}</h1>
<p class="m">${[esc(where), esc(type), d && `Posted <time datetime="${esc(j.posted_at)}">${esc(d)}</time>`].filter(Boolean).join(' · ')}</p>
<p class="n">Members of The Dark Blue Book see who’s hiring, the full ad and how to apply.</p>
<p><a class="app" href="${APP}#job-${esc(short)}">See the full ad</a><a class="app" href="${APP}#apply">Apply to join</a></p>
<footer>The book: <a href="${APP}">app.darkbluebook.com</a> · <a href="${APP}jobs">All jobs</a> · <a href="${APP}privacy">Privacy</a></footer>
</main></body></html>`;
}

function goneHtml() {
  return `<!doctype html><html lang="en-GB"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Job no longer open · The Dark Blue Book</title><meta name="robots" content="noindex">${STYLE}</head><body>
<header><a href="${APP}"><div class="b">The Dark Blue Book</div><p>The who’s who of yacht racing</p></a></header>
<main><h1>This job is no longer open</h1><p class="n">It may have been filled or taken down.</p><p><a class="app" href="${APP}jobs">See open jobs</a></p></main></body></html>`;
}

/* ---------- Crosstabs public pages (D, 13 Dec 2026) ----------
   /polls          featured polls (with the crosstab taster), open polls and recently closed ones, for visitors and search
   /polls/<code>   one poll: question, options, who asked it, the taster if featured, the answer once closed; links into the
                   app (#poll=<code>) to vote and see results. Voters and results are never on these pages.
   A poll page is indexable only once featured or with enough votes (ct_public.indexable); otherwise noindex.
   Part of the crosstabs module: to clone it, copy this block and change POLL_SITE. */
const POLL_SITE = { title: 'Polls, Predictions and Punditry', name: 'The Dark Blue Book', tagline: 'The who’s who of yacht racing', topic: 'yacht racing', join: '#join',
  groupLabel: (dim, val, label) => label };
const PAL = ['#1f4e8c', '#2a9d8f', '#e07a2e', '#b5406a', '#6a4c93', '#8ab17d', '#c9a227', '#4f6d7a', '#d1495b', '#00798c', '#7fb3e6', '#1b6b4f', '#f2b880', '#7a2848', '#a58fd1', '#4e6b2e', '#8c6d1f', '#9cb4bf', '#f08a95', '#003f4a'];
const pcol = (kind, i, n) => kind === 'scale' ? `hsl(${Math.round(i / Math.max(1, n - 1) * 125)},58%,45%)` : PAL[i % PAL.length];
const PKIND = { choice: 'Pick one', multi: 'Pick any', scale: 'Score', rank: 'Ranking', tier: 'Tiers' };
/* pick any and rankings (D, 16 Dec 2026) as rows, rankings best first: w = bar width, t = the figure (% of voters, or average position) */
function listRows(kind, labels, counts, avgs, total) {
  const N = labels.length, l = labels.map((label, i) => { const a = avgs && avgs[i] != null ? +avgs[i] : null;
    return { label, i, a, w: kind === 'rank' ? (a == null ? 0 : Math.max(3, Math.round((N - a) / Math.max(1, N - 1) * 100))) : total ? Math.round((counts[i] || 0) / total * 100) : 0 }; });
  l.forEach((x) => { x.t = kind === 'rank' ? (x.a == null ? '–' : x.a.toFixed(1)) : x.w + '%'; });
  return kind === 'rank' ? l.sort((x, y) => (x.a == null) - (y.a == null) || x.a - y.a) : l;
}
/* tiers (D, 17 Dec 2026): each option on its average tier, best first; colours as in crosstabs.js */
const TCOL = ['#7fc98f', '#b5d67a', '#e6d96a', '#f3bf66', '#f09a6a', '#e57f7f', '#c98a9b'];
const TIER_CSS = '.tb{width:100%;border-collapse:collapse;margin:10px 0}.tb td{border:1px solid var(--line);padding:6px 8px;font-size:14px}.tb td:first-child{width:24%;color:#14213d;font-weight:700;text-align:center;overflow-wrap:anywhere}.tb span{display:inline-block;border:1px solid var(--line);border-radius:7px;padding:2px 8px;margin:2px 4px 2px 0}';
function tierBoard(tiers, labels, avgs) {
  const l = labels.map((label, i) => ({ label, a: avgs && avgs[i] != null ? +avgs[i] : null })).sort((x, y) => (x.a == null) - (y.a == null) || x.a - y.a), out = l.filter((x) => x.a == null);
  return `<table class="tb">${tiers.map((t, k) => `<tr><td style="background:${TCOL[Math.round(k / Math.max(1, tiers.length - 1) * 6)]}">${esc(t)}</td><td>${l.filter((x) => x.a != null && Math.round(x.a) === k + 1).map((x) => `<span>${esc(x.label)}</span>`).join('')}</td></tr>`).join('')}</table>${out.length ? `<p class="m">Not placed yet: ${out.map((x) => esc(x.label)).join(', ')}</p>` : ''}`;
}
const listNote = (kind) => kind === 'tier' ? 'On their average tier' : kind === 'rank' ? 'In order of average position: 1 is best' : 'People could pick more than one';
const POLL_STYLE = `<style>.opts{list-style:none;padding:0;margin:12px 0}.opts li{padding:8px 12px;margin:0 0 6px}.ans{background:rgba(42,157,143,.12);border:1px solid #2a9d8f;border-radius:8px;padding:10px 12px;margin:12px 0}
.tz{margin:14px 0 4px}.tz table{width:100%;border-collapse:collapse}.tz td{padding:4px 0;font-size:14px;vertical-align:middle}.tz td.l{width:38%;padding-right:10px}.tz td.n{width:56px;text-align:right;color:var(--muted);font-size:13px;white-space:nowrap}
.bar{display:flex;height:16px;border-radius:4px;overflow:hidden;background:var(--line)}.bar i{display:block;height:100%}
.leg{display:flex;flex-wrap:wrap;gap:4px 12px;font-size:12.5px;color:var(--muted);margin:6px 0}.leg i{display:inline-block;width:10px;height:10px;border-radius:2px;margin-right:4px;vertical-align:-1px}
.scale{display:flex;gap:4px;flex-wrap:wrap;margin:10px 0}.scale span{min-width:34px;height:34px;display:inline-flex;align-items:center;justify-content:center;border-radius:6px;border:2px solid;font-weight:600}
.tag{font-size:12px;border:1px solid var(--line);border-radius:9px;padding:0 7px;color:var(--muted)}${TIER_CSS}</style>`;

/* Origin: the database shows poll kinds still being tried out only to the preview and sandbox sites (crosstabs_host.kind_shown) */
async function ctCall(hostname, fn, args) {
  const [url, key] = LIVE_HOSTS.includes(hostname) ? DB.live : DB.sandbox;
  const r = await fetch(`${url}/rest/v1/rpc/${fn}`, { method: 'POST', headers: { apikey: key, 'Content-Type': 'application/json', Origin: `https://${hostname}` }, body: JSON.stringify(args || {}) });
  if (!r.ok) throw new Error(fn + ' ' + r.status);
  return r.json();
}
const pday = (d) => d ? new Date(d).toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' }) : '';
function teaserHtml(t, kind, labels, tiers) {
  if (!t || !t.groups || !t.groups.length) return '';
  if (kind === 'tier') return `<div class="tz"><h3>Crosstab: ${esc(t.label)}</h3>${t.groups.map((g) => { const by = new Map(g.counts.map((c) => [c.idx, c]));
    return `<h4>${esc(POLL_SITE.groupLabel(t.dim, g.val, g.label))} (${g.n})</h4>${tierBoard(tiers, labels, labels.map((_, i) => by.get(i) && by.get(i).n ? by.get(i).pos / by.get(i).n : null))}`; }).join('')}<p class="m">Superfans can cut every poll by fan group, nationality, age, gender and home club.</p></div>`;
  if (kind === 'multi' || kind === 'rank') {   /* each group's top 3: these can't be one stacked bar */
    const top = (g) => { const by = new Map(g.counts.map((c) => [c.idx, c])), at = (i) => by.get(i) || { n: 0, pos: 0 };
      const l = listRows(kind, labels, labels.map((_, i) => at(i).n), labels.map((_, i) => at(i).n ? at(i).pos / at(i).n : null), g.n);
      return (kind === 'multi' ? l.sort((x, y) => y.w - x.w) : l).slice(0, 3).map((x, n) => `${kind === 'rank' ? `${n + 1}. ` : ''}${esc(x.label)} (${x.t})`).join(', '); };
    return `<div class="tz"><h3>Crosstab: ${esc(t.label)}</h3><table>${t.groups.map((g) => `<tr><td class="l">${esc(POLL_SITE.groupLabel(t.dim, g.val, g.label))}</td><td>${top(g)}</td><td class="n">${g.n}</td></tr>`).join('')}</table><p class="m">${listNote(kind)}. Superfans can cut every poll by fan group, nationality, age, gender and home club.</p></div>`;
  }
  const leg = kind === 'scale'
    ? `<div class="leg"><span>1</span><span class="bar" style="width:150px;height:10px">${labels.map((_, i) => `<i style="flex:1;background:${pcol(kind, i, labels.length)}"></i>`).join('')}</span><span>${labels.length}</span></div>`
    : `<div class="leg">${labels.map((l, i) => `<span><i style="background:${pcol(kind, i, labels.length)}"></i>${esc(l)}</span>`).join('')}</div>`;
  const rows = t.groups.map((g) => {
    const avg = kind === 'scale' && g.n ? (g.counts.reduce((a, c) => a + c.n * (c.idx + 1), 0) / g.n).toFixed(1) : '';
    return `<tr><td class="l">${esc(POLL_SITE.groupLabel(t.dim, g.val, g.label))}</td><td><div class="bar">${g.counts.filter((c) => c.n).map((c) => `<i style="width:${Math.round(c.n / g.n * 100)}%;background:${pcol(kind, c.idx, labels.length)}"></i>`).join('')}</div></td><td class="n">${avg ? `<strong>${avg}</strong> · ` : ''}${g.n}</td></tr>`;
  }).join('');
  return `<div class="tz"><h3>Crosstab: ${esc(t.label)}</h3>${leg}<table>${rows}</table><p class="m">Superfans can cut every poll by fan group, nationality, age, gender and home club.</p></div>`;
}
function pollHead(title, desc, canon, noindex) {
  return `<!doctype html><html lang="en-GB"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)}</title><meta name="description" content="${esc(desc)}"><link rel="canonical" href="${esc(canon)}">${noindex ? '<meta name="robots" content="noindex">' : ''}
<link rel="icon" href="/icons/icon-32.png" sizes="32x32"><meta name="theme-color" content="#12264d">
<meta property="og:title" content="${esc(title)}"><meta property="og:description" content="${esc(desc)}"><meta property="og:type" content="website"><meta property="og:url" content="${esc(canon)}"><meta property="og:image" content="${APP}og.jpg"><meta property="og:image:width" content="1200"><meta property="og:image:height" content="630"><meta name="twitter:card" content="summary_large_image">
${STYLE}${POLL_STYLE}</head><body>
<header><a href="${APP}"><div class="b">${esc(POLL_SITE.name)}</div><p>${esc(POLL_SITE.tagline)}</p></a></header><main>`;
}
async function pollPageHtml(hostname, base, code) {
  const p = await ctCall(hostname, 'ct_public', { p_short: code });
  if (!p) return null;
  const t = p.featured ? await ctCall(hostname, 'ct_teaser', { p_short: code }).catch(() => null) : null;
  /* the most liked takes (D, 13 Dec 2026): visitors see the top 3 */
  const takes = await ctCall(hostname, 'ct_takes', { p_short: code }).catch(() => null);
  const labels = p.options || [], closed = !!p.resolved_at, counts = p.counts, tot = !counts ? 0 : p.total != null ? p.total : counts.reduce((a, b) => a + b, 0), list = p.kind === 'multi' || p.kind === 'rank';
  const desc = `${p.question} A poll on ${POLL_SITE.name}${p.author ? `, asked by ${p.author}` : ''}. ${closed ? `Closed: the answer was ${p.answer}.` : 'Vote, change your mind, and see how members and fans answered.'}`;
  /* overall results are public (D, 13 Dec 2026); who voted and the cuts are on the book */
  const opts = p.kind === 'scale'
    ? `<p>Score from 1 to ${labels.length}${p.low_label ? `: 1 = ${esc(p.low_label)}` : ''}${p.high_label ? `, ${labels.length} = ${esc(p.high_label)}` : ''}.</p><div class="scale">${labels.map((l, i) => `<span style="border-color:${pcol('scale', i, labels.length)}">${esc(l)}</span>`).join('')}</div>
      ${counts && tot ? `<p><strong style="font-size:24px">${(counts.reduce((a, n, i) => a + n * (i + 1), 0) / tot).toFixed(1)}</strong> average out of ${labels.length} · ${tot} vote${tot === 1 ? '' : 's'}</p>` : ''}`
    : p.kind === 'tier' ? `<p>Put each one in a tier.</p>${tierBoard(p.tiers, labels, p.avgs)}${counts ? `<p class="m">${tot} vote${tot === 1 ? '' : 's'}${tot ? ` · ${listNote(p.kind)}` : ''}</p>` : ''}`
    : list ? `${p.kind === 'rank' ? `<p>Put these ${labels.length} in order.</p>` : `<p>Pick ${p.max_picks ? `up to ${p.max_picks}` : 'as many as apply'}.</p>`}<ol class="opts">${listRows(p.kind, labels, counts || [], p.avgs, tot).map((x, n) => `<li>${p.kind === 'rank' && tot ? `<strong>${n + 1}</strong> ` : ''}${esc(x.label)}${tot ? `<div class="bar" style="margin-top:6px"><i style="width:${x.w}%;background:${pcol(p.kind, x.i, labels.length)}"></i></div><span class="m">${x.t}</span>` : ''}</li>`).join('')}</ol>${counts ? `<p class="m">${tot} vote${tot === 1 ? '' : 's'}${tot ? ` · ${listNote(p.kind)}` : ''}</p>` : ''}`
    : `<ol class="opts">${labels.map((l, i) => { const pc = counts && tot ? Math.round(counts[i] / tot * 100) : null;
        return `<li>${esc(l)}${closed && l === p.answer ? ' <span class="tag">The answer</span>' : ''}${pc != null ? `<div class="bar" style="margin-top:6px"><i style="width:${pc}%;background:${pcol('choice', i, labels.length)}"></i></div><span class="m">${pc}%</span>` : ''}</li>`; }).join('')}</ol>${counts ? `<p class="m">${tot} vote${tot === 1 ? '' : 's'}</p>` : ''}`;
  return pollHead(`${p.question} · Polls · ${POLL_SITE.name}`, desc, `${base}polls/${p.short}`, !p.indexable) + `
<p class="n"><a href="${base}polls">Polls</a>${p.featured ? ' · <span class="tag">Featured</span>' : ''}</p>
<h1>${esc(p.question)}</h1>
<p class="m">${[p.author && `Asked by ${esc(p.author)}`, `<time datetime="${esc(p.created_at)}">${esc(pday(p.created_at))}</time>`, PKIND[p.kind]].filter(Boolean).join(' · ')}</p>
${closed ? `<div class="ans"><strong>Closed ${esc(pday(p.resolved_at))}.</strong> The answer: <strong>${esc(p.answer)}</strong>.</div>` : ''}
${p.note ? `<p>${esc(p.note)}</p>` : ''}
${opts}
${teaserHtml(t, p.kind, labels, p.tiers)}
${Array.isArray(takes) && takes.length ? `<h2 style="font-size:18px;margin:22px 0 8px">Takes</h2>${takes.map((k) => `<blockquote style="margin:0 0 10px;padding:8px 12px;border-left:3px solid #c9d3e6"><p style="margin:0 0 4px">${esc(k.text)}</p><p class="m" style="margin:0">${esc((k.person && k.person.name) || '')} · ${esc(k.answer || '')} · ♥ ${k.likes}</p></blockquote>`).join('')}` : ''}
<p><a class="app" href="${base}#poll=${esc(p.short)}">${closed ? 'See the results' : 'Vote'}</a><a class="app" href="${base}${POLL_SITE.join}">Join free</a></p>
<p class="m">Every vote is public to signed-in readers and members, and you can change your mind: your history shows.</p>
<footer>The book: <a href="${base}">app.darkbluebook.com</a> · <a href="${base}polls">All polls</a> · <a href="${base}privacy">Privacy</a></footer>
</main></body></html>`;
}
async function pollsHtml(hostname, base) {
  const [feat, latest, closed] = await Promise.all([ctCall(hostname, 'ct_list', { p_kind: 'featured', p_limit: 4 }), ctCall(hostname, 'ct_list', { p_kind: 'latest', p_limit: 30 }),
    ctCall(hostname, 'ct_list', { p_kind: 'answered', p_limit: 10 })]);
  const teasers = await Promise.all(feat.map((f) => ctCall(hostname, 'ct_teaser', { p_short: f.short }).catch(() => null)));
  const li = (p) => `<li><h2><a href="${base}polls/${esc(p.short)}">${esc(p.question)}</a></h2><p class="m">${[p.author && esc(p.author.name), esc(pday(p.created_at)), p.kind === 'choice' ? '' : PKIND[p.kind], p.resolved ? `Closed: ${esc(p.answer || '')}` : ''].filter(Boolean).join(' · ')}</p></li>`;
  return pollHead(`${POLL_SITE.topic[0].toUpperCase() + POLL_SITE.topic.slice(1)} polls · ${POLL_SITE.name}`, `Polls on ${POLL_SITE.topic} from ${POLL_SITE.name}: who will win, how good was it, and what the people in the sport and its fans think. Every vote is public.`, `${base}polls`, false) + `
<h1>${esc(POLL_SITE.title || 'Polls')}</h1>
<p class="n">Ask the ${esc(POLL_SITE.topic)} world anything. Every vote is public to signed-in readers and members, and you can change your mind: your history shows. Who voted what, and results by group, are in the app.</p>
<p><a class="app" href="${base}#polls">Open the polls in the app</a><a class="app" href="${base}${POLL_SITE.join}">Join free</a></p>
${feat.length ? `<h3>Featured</h3><ol>${feat.map((p, i) => `<li><h2><a href="${base}polls/${esc(p.short)}">${esc(p.question)}</a></h2><p class="m">${[p.author && esc(p.author.name), esc(pday(p.created_at)), PKIND[p.kind]].filter(Boolean).join(' · ')}</p>${teaserHtml(teasers[i], p.kind, p.labels || [], p.tiers)}</li>`).join('')}</ol>` : ''}
<h3>Open polls</h3><ol>${latest.filter((p) => !p.featured).map(li).join('') || '<li>No open polls yet.</li>'}</ol>
${closed.length ? `<h3>Recently closed</h3><ol>${closed.map(li).join('')}</ol>` : ''}
<footer>Updated ${esc(new Date().toUTCString())}. The book: <a href="${base}">app.darkbluebook.com</a> · <a href="${base}news">News</a> · <a href="${base}privacy">Privacy</a></footer>
</main></body></html>`;
}

/* /polls/<code>/embed: the poll for other websites (D, 13 Dec 2026). Only polls a paying member has switched on for
   embedding. Shows the question and the overall result (bars, or the average for scores); voting, who voted and the
   crosstabs happen on the book (options open the poll there in a new tab). Counts views and clicks by site. */
function embedHtml(p, base, sb) {
  const labels = p.options || [], counts = p.counts || labels.map(() => 0), t = p.total != null ? p.total : counts.reduce((a, b) => a + b, 0), closed = !!p.resolved_at;
  const url = `${base}#poll=${p.short}`;
  let body;
  if (p.kind === 'scale') {
    const mx = Math.max(1, ...counts), avg = t ? (counts.reduce((a, n, i) => a + n * (i + 1), 0) / t).toFixed(1) : '–';
    body = `<div class="avg"><strong>${avg}</strong> <span>average out of ${labels.length} · ${t} vote${t === 1 ? '' : 's'}</span></div>
<div class="hist">${counts.map((n, i) => `<a class="hc" href="${url}" target="_blank" rel="noopener" data-c="1" title="${esc(labels[i])}: ${n}"><span class="hn">${n || ''}</span><i style="height:${Math.round(n / mx * 100)}%;background:${pcol('scale', i, labels.length)}"></i><span class="hl">${esc(labels[i])}</span></a>`).join('')}</div>
${p.low_label || p.high_label ? `<div class="ends"><span>1 = ${esc(p.low_label || '')}</span><span>${labels.length} = ${esc(p.high_label || '')}</span></div>` : ''}`;
  } else if (p.kind === 'tier') {
    body = `<a href="${url}" target="_blank" rel="noopener" data-c="1" style="color:inherit;text-decoration:none">${tierBoard(p.tiers, labels, p.avgs)}</a><p class="tot">${t} vote${t === 1 ? '' : 's'}${t ? ` · ${listNote(p.kind)}` : ''}</p>`;
  } else if (p.kind === 'multi' || p.kind === 'rank') {
    body = `<ul class="opts">${listRows(p.kind, labels, counts, p.avgs, t).map((x, n) => `<li><a href="${url}" target="_blank" rel="noopener" data-c="1"><span class="l">${p.kind === 'rank' && t ? `<b>${n + 1}</b> ` : ''}${esc(x.label)}</span><span class="bar"><i style="width:${x.w}%;background:${pcol(p.kind, x.i, labels.length)}"></i></span><span class="pc">${t ? x.t : ''}</span></a></li>`).join('')}</ul>
<p class="tot">${t} vote${t === 1 ? '' : 's'}${t ? ` · ${listNote(p.kind)}` : ''}</p>`;
  } else {
    body = `<ul class="opts">${labels.map((l, i) => { const pc = t ? Math.round(counts[i] / t * 100) : 0;
      return `<li><a href="${url}" target="_blank" rel="noopener" data-c="1"><span class="l">${esc(l)}${closed && l === p.answer ? ' <b class="ok">✓ The answer</b>' : ''}</span><span class="bar"><i style="width:${pc}%;background:${pcol('choice', i, labels.length)}"></i></span><span class="pc">${pc}%</span></a></li>`; }).join('')}</ul>
<p class="tot">${t} vote${t === 1 ? '' : 's'}</p>`;
  }
  return `<!doctype html><html lang="en-GB"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex">
<title>${esc(p.question)}</title><style>
${TIER_CSS}
:root{--ink:#0e1d3a;--muted:#5a6680;--line:#dde3ee;--surface:#fff;--navy:#12264d}
@media (prefers-color-scheme:dark){:root{--ink:#e8edf7;--muted:#9aa6bf;--line:#2a3550;--surface:#111d36;--navy:#8db4ff}}
*{box-sizing:border-box}html,body{margin:0;background:transparent}body{font:15px/1.45 system-ui,-apple-system,"Segoe UI",sans-serif;color:var(--ink)}
.card{background:var(--surface);border:1px solid var(--line);border-radius:12px;padding:14px 16px}
h1{font:600 18px/1.3 system-ui,sans-serif;margin:0 0 4px}.m{color:var(--muted);font-size:12.5px;margin:0 0 10px}
.opts{list-style:none;margin:0;padding:0}.opts li{margin:0 0 6px}.opts a{display:grid;grid-template-columns:minmax(0,42%) minmax(0,1fr) 42px;gap:8px;align-items:center;padding:6px 8px;border:1px solid var(--line);border-radius:8px;color:inherit;text-decoration:none}
.opts a:hover{border-color:var(--navy)}.l{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.bar{height:10px;background:var(--line);border-radius:5px;overflow:hidden}.bar i{display:block;height:100%}.pc{text-align:right;font-variant-numeric:tabular-nums}
.ok{color:#1f7a6f;font-weight:600;font-size:12px}.tot{color:var(--muted);font-size:12.5px;margin:4px 0 0}
.avg strong{font-size:26px;color:var(--navy)}.avg span{color:var(--muted);font-size:13px}
.hist{display:flex;align-items:flex-end;gap:3px;height:100px;margin-top:6px}.hc{flex:1;display:flex;flex-direction:column;justify-content:flex-end;align-items:center;height:100%;text-decoration:none;color:inherit}.hc i{display:block;width:100%;border-radius:3px 3px 0 0;min-height:2px}.hn{font-size:11px;color:var(--muted)}.hl{font-size:12px;margin-top:2px}
.ends{display:flex;justify-content:space-between;color:var(--muted);font-size:12px;margin-top:4px}
.closed{background:rgba(42,157,143,.12);border:1px solid #2a9d8f;border-radius:8px;padding:6px 10px;font-size:13.5px;margin:0 0 10px}
.go{display:inline-block;margin-top:10px;padding:8px 14px;border-radius:8px;background:#12264d;color:#fff;text-decoration:none;font-size:14px}
.pw{margin-top:10px;font-size:12px;color:var(--muted)}.pw a{color:inherit}
</style></head><body><div class="card" id="c">
<h1>${esc(p.question)}</h1><p class="m">${p.author ? `${esc(p.author)} · ` : ''}${p.kind === 'choice' ? 'Poll' : PKIND[p.kind]}</p>
${closed ? `<p class="closed"><strong>Closed.</strong> The answer: <strong>${esc(p.answer || '')}</strong></p>` : ''}
${body}
<a class="go" href="${url}" target="_blank" rel="noopener" data-c="1">${closed ? 'See the full results' : 'Vote on The Dark Blue Book'}</a>
<p class="pw">Who voted what, and results by group: on <a href="${base}polls/${esc(p.short)}" target="_blank" rel="noopener">${esc(POLL_SITE.name)}</a></p>
</div><script>
(function(){var S=${JSON.stringify(sb)},code=${JSON.stringify(p.short)},site=document.referrer||'';
function hit(k){try{fetch(S[0]+'/rest/v1/rpc/ct_embed_hit',{method:'POST',keepalive:true,headers:{apikey:S[1],'Content-Type':'application/json'},body:JSON.stringify({p_short:code,p_site:site,p_kind:k})})}catch(e){}}
hit('view');document.addEventListener('click',function(e){var a=e.target.closest('[data-c]');if(a)hit('click')});
function size(){try{parent.postMessage({ctPollHeight:document.getElementById('c').getBoundingClientRect().height+4},'*')}catch(e){}}
size();window.addEventListener('resize',size);
})();</script></body></html>`;
}

function rss(list) {
  const items = list.slice(0, 100).map((s) => {
    const names = s.ents.map((e) => e.name).join(', ');
    const desc = (s.take ? `Editor’s take: ${s.take}${s.take_by ? ` (${s.take_by})` : ''} ` : '') + (names ? `In The Dark Blue Book: ${names}.` : '') + (host(s.url) ? ` Source: ${host(s.url)}.` : '');
    const date = s.published ? new Date(s.published + 'T12:00:00Z') : new Date(s.created_at || Date.now());
    return `<item><title>${esc(s.title || host(s.url))}</title><link>${esc(s.url)}</link><guid isPermaLink="false">dbb-story-${esc(s.id)}</guid><pubDate>${date.toUTCString()}</pubDate><description>${esc(desc.trim())}</description>${s.ents.map((e) => `<category>${esc(e.name)}</category>`).join('')}</item>`;
  }).join('\n');
  return `<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom"><channel>
<title>The Dark Blue Book: yacht racing news</title><link>${APP}news</link>
<atom:link href="${APP}news.xml" rel="self" type="application/rss+xml"/>
<description>Yacht racing news linked to the people, teams, clubs, organisations and events in The Dark Blue Book.</description>
<language>en-gb</language><lastBuildDate>${new Date().toUTCString()}</lastBuildDate>
${items}
</channel></rss>`;
}

export default {
  async fetch(request, env, ctx) {
    const u = new URL(request.url);
    const path = u.pathname.replace(/\/+$/, '') || '/';
    const one = path.match(/^\/jobs\/([0-9a-f]{8})$/);
    const mon = path.match(/^\/news\/(20\d\d-(?:0[1-9]|1[0-2]))$/);
    const poll = path.match(/^\/polls\/([a-z0-9]{8})$/);
    const emb = path.match(/^\/polls\/([a-z0-9]{8})\/embed$/);
    if (path !== '/news' && path !== '/news.xml' && path !== '/jobs' && path !== '/sitemap.xml' && path !== '/polls' && !poll && !emb && !one && !mon) return env.ASSETS.fetch(request);
    const cache = caches.default, key = new Request(u.origin + path);
    const hit = await cache.match(key);
    if (hit) return hit;
    let res;
    try {
      if (one) {
        const j = (await jobs(u.hostname)).find((x) => String(x.id).startsWith(one[1]));
        res = j ? new Response(jobHtml(j, one[1]), { headers: { 'Content-Type': 'text/html; charset=utf-8' } })
          : new Response(goneHtml(), { status: 404, headers: { 'Content-Type': 'text/html; charset=utf-8' } });
        res.headers.set('Cache-Control', 'public, max-age=300');
        if (u.hostname !== 'app.darkbluebook.com') res.headers.set('X-Robots-Tag', 'noindex');
        if (j) ctx.waitUntil(cache.put(key, res.clone()));
        return res;
      }
      if (emb) {
        const base = u.hostname === 'app.darkbluebook.com' ? APP : u.origin + '/';
        const p = await ctCall(u.hostname, 'ct_embed', { p_short: emb[1] });
        res = new Response(p ? embedHtml(p, base, LIVE_HOSTS.includes(u.hostname) ? DB.live : DB.sandbox)
          : `<!doctype html><meta charset="utf-8"><meta name="robots" content="noindex"><p style="font:14px system-ui;color:#5a6680">This poll isn’t available here. <a href="${base}polls" target="_blank" rel="noopener">See the polls on ${esc(POLL_SITE.name)}</a></p>`,
          { status: p ? 200 : 404, headers: { 'Content-Type': 'text/html; charset=utf-8' } });
        res.headers.set('Cache-Control', 'public, max-age=60');
        res.headers.set('X-Robots-Tag', 'noindex');
        res.headers.set('Content-Security-Policy', 'frame-ancestors *'); /* embeds may sit inside other websites */
        if (p) ctx.waitUntil(cache.put(key, res.clone()));
        return res;
      }
      if (path === '/polls' || poll) {
        /* links stay on the address the page was asked for (sandbox and preview link to themselves; live to the app) */
        const base = u.hostname === 'app.darkbluebook.com' ? APP : u.origin + '/';
        const page = poll ? await pollPageHtml(u.hostname, base, poll[1]) : await pollsHtml(u.hostname, base);
        res = page ? new Response(page, { headers: { 'Content-Type': 'text/html; charset=utf-8' } })
          : new Response(pollHead('Poll not found · ' + POLL_SITE.name, 'This poll doesn’t exist or has been taken down.', base + 'polls', true) + `<h1>Poll not found</h1><p class="n">It doesn’t exist or has been taken down.</p><p><a class="app" href="${base}polls">See the polls</a></p></main></body></html>`, { status: 404, headers: { 'Content-Type': 'text/html; charset=utf-8' } });
        res.headers.set('Cache-Control', 'public, max-age=120');
        if (u.hostname !== 'app.darkbluebook.com') res.headers.set('X-Robots-Tag', 'noindex');
        if (page) ctx.waitUntil(cache.put(key, res.clone()));
        return res;
      }
      if (path === '/jobs') {
        res = new Response(jobsHtml(await jobs(u.hostname)), { headers: { 'Content-Type': 'text/html; charset=utf-8' } });
        res.headers.set('Cache-Control', 'public, max-age=600');
        if (u.hostname !== 'app.darkbluebook.com') res.headers.set('X-Robots-Tag', 'noindex');
        ctx.waitUntil(cache.put(key, res.clone()));
        return res;
      }
      const list = await stories(u.hostname);
      res = path === '/news.xml'
        ? new Response(rss(list), { headers: { 'Content-Type': 'application/rss+xml; charset=utf-8' } })
        : path === '/sitemap.xml'
          ? new Response(sitemap(list, await ctCall(u.hostname, 'ct_indexable', {}).catch(() => [])), { headers: { 'Content-Type': 'application/xml; charset=utf-8' } })
          : mon && !months(list).includes(mon[1])
            ? new Response('No stories for that month.', { status: 404, headers: { 'Content-Type': 'text/plain; charset=utf-8' } })
            : new Response(html(list, mon ? mon[1] : null), { headers: { 'Content-Type': 'text/html; charset=utf-8' } });
      res.headers.set('Cache-Control', 'public, max-age=120'); // 0.5.8: 2 minutes, not 10, so a new story shows soon after it's added
      if (u.hostname !== 'app.darkbluebook.com') res.headers.set('X-Robots-Tag', 'noindex'); // only the live address is indexed
      ctx.waitUntil(cache.put(key, res.clone()));
    } catch (e) {
      res = new Response((path === '/jobs' ? 'The jobs' : path.startsWith('/polls') ? 'The polls' : 'The news') + ' could not be loaded just now. Please try again in a moment.', { status: 503, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Retry-After': '60' } });
    }
    return res;
  },
};
