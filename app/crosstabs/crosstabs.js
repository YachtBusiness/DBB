/* Crosstabs: polls with visible voters, vote history and results cut by group (D, 13 Dec 2026).
   A self-contained module so it can be cloned for other sites. It knows nothing about The Dark Blue Book: the host page
   passes in everything site-specific through Crosstabs.init(host), and the database side is the `crosstabs` schema with
   the public ct_* functions, plus the host's own `crosstabs_host` adapter schema.

   The host object:
     rpc(name, args)          -> Promise of the result (signed in if the visitor is), throws Error(message) on failure
     signedIn()               -> boolean
     esc(text)                -> HTML-escaped text
     fmtDate(iso)             -> "13 Dec 2026"
     avatar(photo, name)      -> HTML for a small round photo or initials
     personLink(person)       -> HTML: the person's name, linked to their page if person.link is set
     refLink(ref, label)      -> HTML: an option linked to the thing it is (an entry in the book), or plain text
     refOptions()             -> [{ref, label}] things an option can link to (for the create form's suggestions)
     groupLabel(dim, val, lbl)-> label for a group (e.g. a nationality code to its name)
     joinHtml(what)           -> HTML inviting a visitor to join / sign in (what = 'vote' | 'create' | 'results')
     upgradeHtml()            -> HTML for the paid crosstab offer (shown to people who can't cut results)
     pageOptions()            -> [{ref, label}] pages an editor can show a poll on (optional; organisations, teams…)
     maxOptions               -> most answers a pick-one poll may have (optional; default 10; match the host's max_options)
     qr(text)                 -> a QR code object (getModuleCount, isDark) for text, or null while it loads (optional)
     qrUrl(short)             -> address a QR code opens (optional; default shareUrl)
     homeTitle                -> heading of the polls home page (optional; default 'Polls')
     shareUrl(short)          -> full address of a poll
     embedUrl(short)          -> address of the poll's embed page (for other websites)
     embedScript()            -> address of the embed resize script
     embedUpgradeHtml()       -> HTML shown to managers who can't embed yet (paid feature)
     report(short)            -> open the host's report form about a poll
     go(hash)                 -> navigate within the host (e.g. 'polls', 'poll=abcd1234')
     render()                 -> ask the host to redraw (the host then calls Crosstabs.render(el) for poll pages)
   Pages: #polls (home), #poll=<code> (a poll), #polls-new (create). Profiles: Crosstabs.personBlock(personLink). */
(function () {
  'use strict';
  const PAL = ['#1f4e8c', '#2a9d8f', '#e07a2e', '#b5406a', '#6a4c93', '#8ab17d', '#c9a227', '#4f6d7a', '#d1495b', '#00798c', '#7fb3e6', '#1b6b4f', '#f2b880', '#7a2848', '#a58fd1', '#4e6b2e', '#8c6d1f', '#9cb4bf', '#f08a95', '#003f4a'];
  let H = null;
  /* colour of option idx: a fixed palette for pick-one polls, red to green for scores */
  const col = (p, idx) => p.kind === 'scale' ? `hsl(${Math.round(idx / Math.max(1, p.options.length - 1) * 125)},58%,45%)` : PAL[idx % PAL.length];
  const avgOf = (counts, n) => { let t = 0, s2 = 0; counts.forEach(c => { t += c.n; s2 += c.n * (c.idx + 1); }); return t ? s2 / t : null; };
  const fmtAvg = a => a == null ? '–' : (Math.round(a * 10) / 10).toFixed(1);
  /* kinds (D, 16 Dec 2026): choice = pick one, multi = pick any (percentages of voters), scale = score, rank = put in order
     (average position, 1 is best). multi and rank votes are lists (my_picks), sent with ct_ballot */
  const KIND = { choice: 'Pick one', multi: 'Pick any', scale: 'Score', rank: 'Ranking', tier: 'Tiers' };
  const isList = p => p.kind === 'multi' || p.kind === 'rank' || p.kind === 'tier';
  /* tiers (D, 17 Dec 2026): put each option in a tier, best first (p.tiers = the names). A vote is my_picks plus
     my_tiers (1 = best), sent with ct_tier_vote; options can be left out. The result is the average tier, rounded */
  const TIERS = ['A', 'B', 'C', 'D', 'E', 'F'], TCOL = ['#7fc98f', '#b5d67a', '#e6d96a', '#f3bf66', '#f09a6a', '#e57f7f', '#c98a9b'];
  const tcol = (p, k) => TCOL[Math.round((k - 1) / Math.max(1, p.tiers.length - 1) * 6)];
  const tierRow = (p, k, inner, label, attr) => `<div class="ct-tr"${attr || ''}><div class="ct-tl" style="--tc:${tcol(p, k)}">${label || `<span>${e(p.tiers[k - 1])}</span>`}</div><div class="ct-tc">${inner}</div></div>`;
  /* a finished board: put = option idx -> tier; order = options best first */
  function board(p, order, put, small) {
    const out = order.filter(o => !put.get(o.idx));
    return `<div class="ct-tboard${small ? ' ct-bsm' : ''}">${p.tiers.map((_, i) => tierRow(p, i + 1, order.filter(o => put.get(o.idx) === i + 1).map(o => `<span class="ct-tchip">${o.ref ? H.refLink(o.ref, o.label) : e(o.label)}</span>`).join(''))).join('')}</div>${out.length ? `<p class="ct-note">Not placed: ${out.map(o => e(o.label)).join(', ')}</p>` : ''}`;
  }
  const verdict = (p, l, small) => board(p, l.map(x => x.o), new Map(l.map(x => [x.o.idx, x.avg == null ? 0 : Math.round(x.avg)])), small);
  const votes = n => `${n} vote${n === 1 ? '' : 's'}`;
  /* pick any and rankings as rows: w = bar width, t = the figure beside it, best first unless asked for answer order.
     counts: [{idx, n, first, pos}], total: voters */
  function rows(p, counts, total, keep) {
    const av = p.kind === 'rank' || p.kind === 'tier', N = p.kind === 'tier' ? p.tiers.length : p.options.length, by = new Map(counts.map(c => [c.idx, c]));
    const l = p.options.map(o => { const c = by.get(o.idx) || { n: 0 }, avg = av && c.n ? c.pos / c.n : null;
      return { o, n: c.n, first: c.first || 0, avg, w: av ? (avg == null ? 0 : Math.max(3, Math.round((N - avg) / Math.max(1, N - 1) * 100))) : pct(c.n, total), dist: c.dist, t: av ? fmtAvg(avg) : pct(c.n, total) + '%' }; });
    if (!keep) l.sort((a, b) => av ? (a.avg == null) - (b.avg == null) || a.avg - b.avg || b.first - a.first : b.n - a.n);
    return l;
  }
  /* a poll in a list ({labels, counts, avgs, total}) in the shape rows() takes */
  const listRows = p => rows({ kind: p.kind, tiers: p.tiers, options: (p.labels || []).map((l, i) => ({ idx: i, label: l })) },
    p.counts.map((n, i) => ({ idx: i, n, pos: p.avgs && p.avgs[i] != null ? p.avgs[i] * n : 0 })), p.total || 0);
  const barRow = (p, x, i) => `<li><span class="ct-fl" title="${e(x.o.label)}">${p.kind === 'rank' ? `<b>${i + 1}</b> ` : ''}${e(x.o.label)}</span><span class="ct-bar"><i style="width:${x.w}%;background:${col(p, x.o.idx)}"></i></span><span class="ct-pc">${x.t}</span></li>`;
  /* groups side by side: pick any and rankings can't be one stacked bar, so each group gets its own short list */
  function groupCards(p, groups, dim, click) {
    return `<ul class="ct-gcards">${groups.map(x => { const l = rows(p, x.counts, x.n), top = l.slice(0, 5), rest = l.slice(5);
      const name = e(H.groupLabel(dim, x.val, x.label));
      return `<li><div class="ct-ghd">${click ? `<button type="button" class="linky" data-ct-rgroup="${e(x.val)}" data-ct-rlabel="${name}" title="See who">${name}</button>` : `<strong>${name}</strong>`}<span class="ct-n">${votes(x.n)}</span></div>
        ${p.kind === 'tier' ? verdict(p, l, true) : `<ul class="ct-fbars">${top.map((y, i) => barRow(p, y, i)).join('')}</ul>`}${p.kind !== 'tier' && rest.length ? `<details><summary>${rest.length} more</summary><ul class="ct-fbars">${rest.map((y, i) => barRow(p, y, i + 5)).join('')}</ul></details>` : ''}</li>`; }).join('')}</ul>
      ${p.kind === 'tier' ? '<p class="ct-note">Each group’s average tier for each one.</p>' : p.kind === 'rank' ? '<p class="ct-note">The figure is the average position: 1 is best.</p>' : '<p class="ct-note">Percentages are of the people in each group; they could pick more than one.</p>'}`;
  }
  const S = { view: 'home', short: '', poll: null, pollState: '', lists: {}, board: null, dims: null, dim: '', cut: null, cutState: '',
    resp: null, respFor: '', respOpt: null, respGroup: null, respAll: false, msg: '', busy: false, form: null, person: new Map() };

  function init(host) { H = host; }
  const maxOpt = () => (H && H.maxOptions) || 10;
  /* routing: returns true when the hash is ours */
  function route(hash) {
    if (hash === 'polls') { S.view = 'home'; S.msg = ''; loadHome(); return true; }
    if (hash === 'polls-archive') { S.view = 'archive'; S.msg = ''; if (!S.archBusy) { S.arch = []; S.archMore = true; loadArchive(); } return true; }
    if (hash === 'polls-new') { S.view = 'new'; S.msg = ''; S.sim = null; if (S.form && S.form.q) setTimeout(() => runSimilar(S.form.q), 0); if (!S.form) S.form = { kind: 'choice', q: '', note: '', ans: false, opts: ['', ''], max: 10, low: '', high: '', as: '', lim: '', tiers: [...TIERS] };
      if (!S.pages && H.signedIn()) { S.pages = 'loading'; H.rpc('ct_my_pages', {}).then(r => { S.pages = r || []; H.render(); }).catch(() => { S.pages = []; }); } return true; }
    if (/^poll=[a-z0-9]{8}$/.test(hash)) { const c = hash.slice(5); S.view = 'poll'; S.msg = ''; S.pending = null;
      if (S.short !== c) { S.short = c; S.poll = null; S.cut = null; S.dim = ''; S.resp = null; S.respOpt = null; S.respGroup = null; S.respAll = false; }
      S.editing = false; S.rmIdx = null; S.otherOpen = null; S.draft = null; S.sel = null; S.tview = 'all'; S.spread = false; S.draftOther = null; S.reRank = false; S.qrOpen = false; loadPoll(); return true; }
    return false;
  }
  const hash = () => S.view === 'poll' && S.short ? '#poll=' + S.short : S.view === 'new' ? '#polls-new' : S.view === 'archive' ? '#polls-archive' : '#polls';
  const e = t => H.esc(t == null ? '' : String(t));
  const pct = (n, t) => t ? Math.round(n / t * 100) : 0;
  const errText = m => { m = String(m || ''); return m.includes('ct_tier_count') ? 'People have voted, so the number of tiers can’t change. You can still rename them.' : m.includes('ct_tiers') ? 'Use 2 to 7 tiers, each with a different name of up to 24 characters.' : m.includes('ct_pick_limit') ? 'That’s more answers than this poll allows.' : m.includes('ct_need_all') ? 'Rank every answer. If the poll has just been edited, reload it and try again.'
    : m.includes('ct_rank_locked') ? 'People have already ranked these, so you can’t add an answer now: their rankings wouldn’t include it. Duplicate the poll instead.' : m.includes('ct_multi_used') ? 'Someone has already picked more answers than that would allow.' : m.includes('ct_other') ? 'Say what your Other answer is (2 to 40 characters).' : m.includes('ct_take_vote') ? 'Vote first, then add your take.' : m.includes('ct_take_len') ? 'A take is 2 to 140 characters.' : m.includes('ct_own_take') ? 'That’s your own take.' : m.includes('ct_too_many') ? 'That’s the limit of new polls for today. Try again tomorrow.'
    : m.includes('ct_text') ? 'No web addresses, email addresses or HTML in polls.' : m.includes('ct_duplicate') ? 'Two options are the same.'
    : m.includes('ct_question') ? 'The question needs 5 to 200 characters.' : m.includes('ct_options') ? `A poll needs 2 to ${maxOpt()} options.`
    : m.includes('ct_closed') ? 'This poll is closed: the answer has been marked.' : m.includes('ct_not_allowed') ? 'Sign in to do that.'
    : 'That didn’t work just now. Try again.'; };

  /* ---------- loading ---------- */
  async function loadHome() {
    const kinds = ['featured', 'latest', 'popular', 'answered'];
    await Promise.all(kinds.map(async k => { try { S.lists[k] = await H.rpc('ct_list', { p_kind: k, p_limit: k === 'latest' ? 30 : k === 'answered' ? 5 : k === 'featured' ? 4 : 10 }); } catch (x) { S.lists[k] = 'failed'; } }));
    S.teasers = S.teasers || {};
    if (Array.isArray(S.lists.featured)) await Promise.all(S.lists.featured.map(async f => { try { S.teasers[f.short] = await H.rpc('ct_teaser', { p_short: f.short }); } catch (x) { S.teasers[f.short] = null; } }));
    if (H.signedIn()) { try { S.board = await H.rpc('ct_leaderboard', { p_limit: 10 }); } catch (x) { S.board = null; } } else S.board = null;
    if (S.view === 'home') H.render();
  }
  async function loadArchive() {
    if (S.archBusy) return; S.archBusy = true; H.render();
    try { const r = await H.rpc('ct_list', { p_kind: 'answered', p_limit: 20, p_offset: (S.arch || []).length }); const have = new Set((S.arch || []).map(x => x.short)); S.arch = (S.arch || []).concat(r.filter(x => !have.has(x.short))); S.archMore = r.length === 20; }
    catch (x) { S.archMore = false; S.msg = 'The archive couldn’t be loaded just now.'; }
    S.archBusy = false; if (S.view === 'archive') H.render();
  }
  async function loadPoll() {
    S.pollState = 'loading';
    try { S.poll = await H.rpc('ct_poll', { p_short: S.short }); S.pollState = S.poll ? 'ok' : 'missing'; } catch (x) { S.pollState = 'failed'; }
    if (S.poll && S.poll.can.results) loadResp();
    S.embStats = null; if (S.poll && S.poll.can.embed_stats && S.poll.embed_on) H.rpc('ct_embed_stats', { p_short: S.short }).then(r => { S.embStats = r; H.render(); }).catch(() => { S.embStats = []; });
    S.others = null; if (S.poll && S.poll.can.edit && S.poll.options.some(o => o.other)) H.rpc('ct_others', { p_short: S.short }).then(r => { S.others = r; H.render(); }).catch(() => { S.others = []; });
    loadTakes(true);
    if (S.poll && S.poll.can.crosstab && !S.dims) { try { S.dims = await H.rpc('ct_dims', {}); } catch (x) { S.dims = []; } }
    if (S.view === 'poll') H.render();
  }
  /* takes (D, 13 Dec 2026): one short take per voter, likes, no replies; paid members write them */
  function loadTakes(reset) {
    if (reset) { S.takes = null; S.takesN = 10; }
    if (!S.poll || S.poll.takes_off) return;
    H.rpc('ct_takes', { p_short: S.short, p_limit: S.takesN || 10 }).then(r => { S.takes = r; if (S.view === 'poll') H.render(); }).catch(() => { S.takes = []; });
  }
  async function loadResp() {
    const key = [S.short, S.respOpt, S.respGroup && S.respGroup.dim, S.respGroup && S.respGroup.val, S.respAll].join('|');
    S.respFor = key; S.resp = 'loading';
    try { const r = await H.rpc('ct_respondents', { p_short: S.short, p_idx: S.respOpt, p_dim: S.respGroup ? S.respGroup.dim : null,
      p_val: S.respGroup ? S.respGroup.val : null, p_limit: S.respAll ? 200 : 5 }); if (S.respFor === key) S.resp = r; }
    catch (x) { if (S.respFor === key) S.resp = 'failed'; }
    if (S.view === 'poll') H.render();
  }
  async function loadCut(dim) {
    S.dim = dim; S.cut = null; S.cutState = 'loading'; H.render();
    try { S.cut = await H.rpc('ct_crosstab', { p_short: S.short, p_dim: dim }); S.cutState = 'ok'; } catch (x) { S.cutState = 'failed'; }
    if (S.view === 'poll') H.render();
  }

  /* ---------- pieces ---------- */
  const legend = p => p.kind === 'scale'
    ? `<div class="ct-legend"><span>${e(p.low_label || '1')}</span><span class="ct-grad">${p.options.map(o => `<i style="background:${col(p, o.idx)}" title="${e(o.label)}"></i>`).join('')}</span><span>${e(p.high_label || p.options.length)}</span></div>`
    : `<div class="ct-legend">${p.options.map(o => `<span><i style="background:${col(p, o.idx)}"></i>${e(o.label)}</span>`).join('')}</div>`;
  /* a small picture of the result beside each poll in a list (D, 13 Dec 2026: "the polls page is a bit dull") */
  function mini(p) {
    const labels = p.labels || [], q = { kind: p.kind, tiers: p.tiers, options: labels.map((l, i) => ({ idx: i, label: l })) };
    if (!Array.isArray(p.counts)) {
      return `<div class="ct-mini ct-mini-off" title="Sign in to see the results">${p.kind === 'scale'
        ? `<span class="ct-mh">${labels.map((_, i) => `<i style="height:${30 + (i % 3) * 20}%"></i>`).join('')}</span>`
        : `<span class="ct-ms">${labels.map(() => '<i></i>').join('')}</span>`}<span class="ct-mt">${p.kind === 'scale' ? 'Score 1–' + labels.length : labels.length + ' options'}</span></div>`;
    }
    const t = isList(p) ? p.total : p.counts.reduce((a, b) => a + b, 0);
    if (!t) return `<div class="ct-mini"><span class="ct-ms ct-empty"></span><span class="ct-mt">No votes yet</span></div>`;
    if (isList(p)) { const l = listRows(p), x = l[0];
      return `<div class="ct-mini"><span class="ct-mh">${l.map(y => `<i style="height:${Math.max(4, y.w)}%;background:${p.kind === 'tier' ? (y.avg == null ? 'var(--ct-line)' : tcol(p, Math.round(y.avg))) : col(p, y.o.idx)}" title="${e(y.o.label)}: ${p.kind === 'tier' ? (y.avg == null ? 'not placed' : e(p.tiers[Math.round(y.avg) - 1])) : y.t}"></i>`).join('')}</span><span class="ct-mt" title="${e(x.o.label)}"><strong>${p.kind === 'tier' ? 'Top' : p.kind === 'rank' ? '1st' : x.t}</strong> ${e(x.o.label)}</span></div>`; }
    if (p.kind === 'scale') {
      const mx = Math.max(...p.counts), avg = avgOf(p.counts.map((n, idx) => ({ idx, n })));
      return `<div class="ct-mini"><span class="ct-mh">${p.counts.map((n, i) => `<i style="height:${Math.max(4, Math.round(n / mx * 100))}%;background:${col(q, i)}"></i>`).join('')}</span><span class="ct-mt"><strong>${fmtAvg(avg)}</strong> / ${labels.length}</span></div>`;
    }
    if (p.resolved && p.answer) { const ai = labels.indexOf(p.answer), sa = p.answer.length > 20 ? p.answer.slice(0, 19) + '…' : p.answer;
      return `<div class="ct-mini"><span class="ct-ms">${p.counts.map((n, i) => n ? `<i style="width:${pct(n, t)}%;background:${i === ai ? '#2a9d8f' : 'var(--ct-line)'}"></i>` : '').join('')}</span><span class="ct-mt ct-ans" title="The answer: ${e(p.answer)}">✓ ${e(sa)} · ${pct(p.counts[ai] || 0, t)}% called it</span></div>`; }
    let top = 0; p.counts.forEach((n, i) => { if (n > p.counts[top]) top = i; });
    const lab = labels[top] || '', short = lab.length > 22 ? lab.slice(0, 21) + '…' : lab;
    return `<div class="ct-mini"><span class="ct-ms">${p.counts.map((n, i) => n ? `<i style="width:${pct(n, t)}%;background:${col(q, i)}" title="${e(labels[i])}: ${pct(n, t)}%"></i>` : '').join('')}</span><span class="ct-mt" title="${e(lab)}"><strong>${pct(p.counts[top], t)}%</strong> ${e(short)}</span></div>`;
  }
  function pollCard(p) {
    return `<li class="ct-card"><div class="ct-cardtxt"><button type="button" class="ct-q" data-ct-open="${e(p.short)}">${e(p.question)}</button>
      <div class="ct-meta">${p.author ? `<span>by ${H.personLink(p.author)}</span>` : ''}<span>${e(H.fmtDate(p.created_at))}</span>${p.total != null ? `<span>${p.total} vote${p.total === 1 ? '' : 's'}</span>` : ''}${p.kind !== 'choice' ? `<span class="ct-tag">${KIND[p.kind]}</span>` : ''}${p.voted ? '<span class="ct-tag">You voted</span>' : ''}${p.resolved ? `<span class="ct-tag ct-closedtag">Closed${p.resolved_at ? ' ' + e(H.fmtDate(p.resolved_at)) : ''}</span>` : ''}</div></div>
      <button type="button" class="ct-minib" data-ct-open="${e(p.short)}" aria-label="Open the poll">${mini(p)}</button></li>`;
  }
  /* featured polls in full (D, 13 Dec 2026): the result for signed-in people, and for everyone a taste of the
     crosstabs (one public cut, e.g. members v fans) to show what's behind the paywall */
  function featCard(p) {
    const labels = p.labels || [], q = { kind: p.kind, tiers: p.tiers, options: labels.map((l, i) => ({ idx: i, label: l })) }, tz = (S.teasers || {})[p.short];
    let res = '';
    if (Array.isArray(p.counts)) {
      const t = p.counts.reduce((a, b) => a + b, 0);
      if (isList(p)) { const l = listRows(p);
        res = p.total && p.kind === 'tier' ? `${verdict(p, l, true)}<p class="ct-note">${votes(p.total)} · average tier</p>` : p.total ? `<ul class="ct-fbars">${l.slice(0, 4).map((x, i) => barRow(p, x, i)).join('')}</ul><p class="ct-note">${votes(p.total)}${l.length > 4 ? ` · top 4 of ${l.length} options` : ''}${p.kind === 'rank' ? ' · average position, 1 is best' : ' · people could pick more than one'}</p>` : '<p class="ct-note">No votes yet</p>'; }
      else if (p.kind === 'scale') { const mx = Math.max(1, ...p.counts);
        res = `<div class="ct-fres"><div class="ct-avg"><strong>${fmtAvg(avgOf(p.counts.map((n, idx) => ({ idx, n }))))}</strong> <span>average out of ${labels.length} · ${t} vote${t === 1 ? '' : 's'}</span></div>
          <div class="ct-histo ct-histo-s">${p.counts.map((n, i) => `<div class="ct-hcol"><span class="ct-hn">${n || ''}</span><i style="height:${Math.round(n / mx * 100)}%;background:${col(q, i)}"></i><span class="ct-hl">${e(labels[i])}</span></div>`).join('')}</div></div>`; }
      else { const order = p.counts.map((n, i) => [n, i]).sort((a, b) => b[0] - a[0]).slice(0, 4);
        res = `<ul class="ct-fbars">${order.map(([n, i]) => `<li><span class="ct-fl">${e(labels[i])}</span><span class="ct-bar"><i style="width:${pct(n, t)}%;background:${col(q, i)}"></i></span><span class="ct-pc">${pct(n, t)}%</span></li>`).join('')}</ul>
          ${labels.length > 4 ? `<p class="ct-note">${t} vote${t === 1 ? '' : 's'} · top 4 of ${labels.length} options</p>` : `<p class="ct-note">${t} vote${t === 1 ? '' : 's'}</p>`}`; }
    }
    let teaser = '';
    if (tz && tz.groups && tz.groups.length) {
      teaser = `<div class="ct-tz"><h4 class="ct-sub">Crosstab: ${e(tz.label)}</h4>${isList(p) ? groupCards(q, tz.groups, tz.dim) : `${legend(q)}<ul class="ct-cut">${tz.groups.map(x => `<li><span class="ct-gl">${e(H.groupLabel(tz.dim, x.val, x.label))}</span><span class="ct-stack">${x.counts.filter(c => c.n).map(c => `<i style="width:${pct(c.n, x.n)}%;background:${col(q, c.idx)}" title="${e(labels[c.idx])}: ${pct(c.n, x.n)}%"></i>`).join('')}</span><span class="ct-n">${p.kind === 'scale' ? `<strong>${fmtAvg(avgOf(x.counts))}</strong> · ` : ''}${x.n}</span></li>`).join('')}</ul>`}
        <p class="ct-note">Superfans can cut every poll by fan group, nationality, age, gender and home club.</p></div>`;
    }
    return `<li class="ct-feat"><button type="button" class="ct-q" data-ct-open="${e(p.short)}">${e(p.question)}</button>
      <div class="ct-meta">${p.author ? `<span>by ${H.personLink(p.author)}</span>` : ''}<span>${e(H.fmtDate(p.created_at))}</span><span class="ct-tag">${KIND[p.kind]}</span>${p.voted ? '<span class="ct-tag">You voted</span>' : ''}</div>
      ${res}${teaser}
      <div class="acts"><button type="button" class="btn${p.voted ? '' : ' go'}" data-ct-open="${e(p.short)}">${H.signedIn() ? (p.voted ? 'See the poll' : 'Vote') : 'See the poll'}</button></div></li>`;
  }
  function featBlock() {
    const l = S.lists.featured;
    if (!Array.isArray(l) || !l.length) return '';
    return `<section class="ct-sec"><h3>Featured</h3><ul class="ct-feats">${l.map(featCard).join('')}</ul></section>`;
  }
  function listBlock(title, k, empty) {
    const l = S.lists[k];
    if (l === 'failed') return `<section class="ct-sec"><h3>${title}</h3><p class="ct-note">Couldn’t be loaded just now.</p></section>`;
    if (!Array.isArray(l)) return `<section class="ct-sec"><h3>${title}</h3><p class="ct-note">Loading…</p></section>`;
    if (!l.length) return empty ? `<section class="ct-sec"><h3>${title}</h3><p class="ct-note">${empty}</p></section>` : '';
    return `<section class="ct-sec"><h3>${title}</h3><ul class="ct-list">${l.map(pollCard).join('')}</ul></section>`;
  }

  /* ---------- pages ---------- */
  function home(el) {
    const signed = H.signedIn(), hadFocus = document.activeElement && document.activeElement.id === 'ct-sq';
    el.innerHTML = `<div class="ct ct-home"><div class="ct-top"><div><h2>${e(H.homeTitle || 'Polls')}</h2><p class="ct-note">Ask the yacht racing world anything. Every vote is public, and you can change your mind: your history shows.</p></div>
      ${signed ? '<button type="button" class="btn go" data-ct-new="1">Create a poll</button>' : ''}</div>
      ${signed ? '' : `<div class="ct-cta">${H.joinHtml('vote')}</div>`}
      ${S.msg ? `<div class="msg">${e(S.msg)}</div>` : ''}
      <div class="ct-search"><input type="search" id="ct-sq" placeholder="Search polls: a question, team, sailor, event…" aria-label="Search polls" value="${e(S.sq || '')}" autocomplete="off"></div>
      <div id="ct-sres">${searchHtml()}</div>
      <div id="ct-hmain"${S.sq && S.sq.length >= 2 ? ' hidden' : ''}>${featBlock()}
      <div class="ct-cols"><div>${listBlock('Latest', 'latest', 'No polls yet. Be the first.')}</div>
      <div>${listBlock('Most voted', 'popular')}${S.board && S.board.length ? `<section class="ct-sec"><h3>Who called it</h3><p class="ct-note">Most right answers on polls the editors have marked. Bragging rights only.</p>
        <ol class="ct-board">${S.board.map(b => `<li>${H.avatar(b.person.photo, b.person.name)}${H.personLink(b.person)}<span class="ct-n">${b.right} of ${b.of}</span></li>`).join('')}</ol></section>` : ''}
      ${listBlock('Recently closed', 'answered')}${Array.isArray(S.lists.answered) && S.lists.answered.length ? '<div class="acts"><button type="button" class="btn" data-ct-archive="1">The archive: all closed polls</button></div>' : ''}</div></div></div></div>`;
    if (hadFocus) { const i = el.querySelector('#ct-sq'); if (i) { i.focus(); const n = i.value.length; i.setSelectionRange(n, n); } }
  }
  /* duplicates (D, 13 Dec 2026): while typing a question, open polls that look like the same question */
  function simHtml() {
    const l = S.sim; if (!Array.isArray(l) || !l.length) return '';
    return `<div class="ct-sim"><strong>This may already be a poll.</strong> One poll per question keeps the votes together, so vote there if it’s the same:<ul>${l.map(x => `<li><button type="button" class="linky" data-ct-go="${e(x.short)}">${e(x.question)}</button></li>`).join('')}</ul></div>`;
  }
  let simTimer = null, simSeq = 0;
  function runSimilar(q) {
    clearTimeout(simTimer); const my = ++simSeq;
    if (q.length < 10) { S.sim = null; const b = document.getElementById('ct-sim'); if (b) b.innerHTML = ''; return; }
    simTimer = setTimeout(async () => { let r; try { r = await H.rpc('ct_similar', { p_question: q }); } catch (x) { r = null; }
      if (my !== simSeq) return; S.sim = r; const b = document.getElementById('ct-sim'); if (b) b.innerHTML = simHtml(); }, 500);
  }
  /* search (D, 13 Dec 2026): questions and answers, open and closed polls, newest first */
  function searchHtml() {
    if (!S.sq || S.sq.length < 2) return '';
    if (S.sBusy && !Array.isArray(S.sres)) return '<p class="ct-note">Searching…</p>';
    if (S.sres === 'failed') return '<p class="ct-note">Search didn’t work just now. Try again.</p>';
    const l = S.sres || [];
    return `<section class="ct-sec"><h3>${l.length ? `${l.length}${l.length === 50 ? '+' : ''} poll${l.length === 1 ? '' : 's'} for “${e(S.sq)}”` : `No polls for “${e(S.sq)}”`}</h3>${l.length ? `<ul class="ct-list">${l.map(pollCard).join('')}</ul>` : '<p class="ct-note">Try a shorter word, or a team or sailor’s name.</p>'}</section>`;
  }
  let sTimer = null, sSeq = 0;
  function runSearch(q) {
    S.sq = q; const hm = document.getElementById('ct-hmain'), box = document.getElementById('ct-sres');
    if (hm) hm.hidden = q.length >= 2;
    clearTimeout(sTimer);
    if (q.length < 2) { S.sres = null; if (box) box.innerHTML = ''; return; }
    S.sBusy = true; S.sres = null; if (box) box.innerHTML = searchHtml();
    const my = ++sSeq;
    sTimer = setTimeout(async () => {
      let r; try { r = await H.rpc('ct_list', { p_kind: 'search', p_person: q, p_limit: 50 }); } catch (x) { r = 'failed'; }
      if (my !== sSeq) return; S.sres = r; S.sBusy = false; const b = document.getElementById('ct-sres'); if (b) b.innerHTML = searchHtml();
    }, 300);
  }

  const limSel = (id, v) => `<select id="${id}"><option value="">as many as they like</option>${[2, 3, 4, 5].map(n => `<option value="${n}"${+v === n ? ' selected' : ''}>up to ${n}</option>`).join('')}</select>`;
  function newForm(el) {
    const f = S.form, signed = H.signedIn(), refs = H.refOptions();
    if (!signed) { el.innerHTML = `<div class="ct"><h2>Create a poll</h2><div class="ct-cta">${H.joinHtml('create')}</div><div class="acts"><button type="button" class="btn" data-ct-home="1">All polls</button></div></div>`; return; }
    const sc = f.kind === 'scale', rk = f.kind === 'rank', mu = f.kind === 'multi', ti = f.kind === 'tier';
    const kind = (k, t) => `<label class="inl"><input type="radio" name="ct-kind" value="${k}"${f.kind === k ? ' checked' : ''} data-ct-kind="${k}"> <span><strong>${KIND[k]}</strong>: ${t}</span></label>`;
    el.innerHTML = `<div class="ct ct-new"><h2>Create a poll</h2><p class="ct-note">Serious or silly. No end date. Everyone can see who voted what, so keep it about the sport, not personal.</p>
      ${S.msg ? `<div class="msg">${e(S.msg)}</div>` : ''}
      <form data-ct-form="1">
        <div class="ct-kinds" role="radiogroup" aria-label="Kind of poll">${kind('choice', 'people choose one of your options')}${kind('multi', 'people choose as many as apply')}
          ${kind('rank', 'people put your options in order, first to last')}${kind('tier', 'people put each one in a tier, A to F or your own names')}
          ${kind('scale', 'people rate it, e.g. 1 to 10')}</div>
        ${Array.isArray(S.pages) && S.pages.length ? `<label>Post as<select id="ct-as"><option value="">Yourself</option>${S.pages.map(pg => `<option value="${e(pg.ref)}"${f.as === pg.ref ? ' selected' : ''}>${e(pg.name)}</option>`).join('')}</select><span class="ct-note">As an owner or manager you can post as the organisation: the poll shows on its entry, and everyone who manages it can manage the poll.</span></label>` : ''}
        <label>Question<input id="ct-q" maxlength="200" required value="${e(f.q)}" placeholder="${sc ? 'How do you rate the new SailGP race weekend format?' : mu ? 'How do you watch sailing?' : rk ? 'Rank these sailing venues' : ti ? 'How was each SailGP team’s season?' : 'Who will win SailGP season 7?'}"></label>
        <div id="ct-sim" aria-live="polite">${simHtml()}</div>
        <label>Note (optional)<textarea id="ct-note" maxlength="500" rows="2">${e(f.note)}</textarea></label>
        ${sc ? `<fieldset class="ct-opts"><legend>Score</legend>
          <label>From 1 to <select id="ct-max">${[10, 5].map(n => `<option value="${n}"${f.max === n ? ' selected' : ''}>${n}</option>`).join('')}</select></label>
          <div class="ct-ends"><label>1 means (optional)<input id="ct-low" maxlength="40" value="${e(f.low)}" placeholder="Bad"></label><label>${f.max} means (optional)<input id="ct-high" maxlength="40" value="${e(f.high)}" placeholder="Great"></label></div></fieldset>`
        : `<fieldset class="ct-opts"><legend>${ti ? `What to put in tiers (2 to ${maxOpt()})` : rk ? `What to rank (2 to ${maxOpt()}; around 10 is plenty on a phone)` : `Options (2 to ${maxOpt()})`}</legend>
          ${f.opts.map((v, i) => `<div class="ct-optrow"><input id="ct-o${i}" list="ct-refs" maxlength="80" value="${e(v)}" placeholder="Option ${i + 1}: type, or pick a sailor, team or event from the book">${f.opts.length > 2 ? `<button type="button" class="btn" data-ct-rmopt="${i}" aria-label="Remove option ${i + 1}">×</button>` : ''}</div>`).join('')}
          <datalist id="ct-refs">${refs.map(r => `<option value="${e(r.label)}">`).join('')}</datalist>
          ${f.opts.length < maxOpt() ? '<button type="button" class="btn" data-ct-addopt="1">Add an option</button>' : ''}</fieldset>
        ${ti ? `<fieldset class="ct-opts ct-tnames"><legend>Tiers, best first (2 to 7)</legend><p class="ct-note">Keep the letters or use your own words, e.g. Crushed it at the top and Absolute shocker at the bottom.</p>
          ${f.tiers.map((v, i) => `<div class="ct-optrow"><span class="ct-tsw" style="background:${tcol(f, i + 1)}"></span><input id="ct-t${i}" maxlength="24" value="${e(v)}" aria-label="Tier ${i + 1}">${f.tiers.length > 2 ? `<button type="button" class="btn" data-ct-rmtier="${i}" aria-label="Remove tier ${i + 1}">×</button>` : ''}</div>`).join('')}
          ${f.tiers.length < 7 ? '<button type="button" class="btn" data-ct-addtier="1">Add a tier</button>' : ''}</fieldset>` : ''}
        ${mu ? `<label>People can pick ${limSel('ct-lim', f.lim)}</label>` : ''}
        ${rk || ti ? '' : `<label class="inl"><input type="checkbox" id="ct-oth"${f.other ? ' checked' : ''}> <span>Add an <strong>Other</strong> answer, where people say what. Only you (and the editors) see what they write, and you can turn a popular one into a real answer.</span></label>`}
        ${rk || mu || ti ? '' : `<label class="inl"><input type="checkbox" id="ct-ans"${f.ans ? ' checked' : ''}> <span>This question will have a right answer (e.g. who wins). The editors mark it when it’s known, which closes the poll and counts towards Who called it.</span></label>`}`}
        <div class="acts"><button class="btn go"${S.busy ? ' disabled' : ''}>${S.busy ? 'Creating…' : 'Create the poll'}</button><button type="button" class="btn" data-ct-home="1">Cancel</button></div>
      </form></div>`;
  }
  function readForm() {
    const f = S.form; const v = id => (document.getElementById(id) || {}).value || '';
    f.q = v('ct-q'); f.note = v('ct-note'); if (document.getElementById('ct-as')) f.as = v('ct-as');
    if (f.kind === 'scale') { f.max = +v('ct-max') || 10; f.low = v('ct-low'); f.high = v('ct-high'); }
    else { const on = (id, was) => { const x = document.getElementById(id); return x ? x.checked : was; }; f.ans = on('ct-ans', f.ans); f.other = on('ct-oth', f.other); if (document.getElementById('ct-lim')) f.lim = v('ct-lim'); f.opts = f.opts.map((_, i) => v('ct-o' + i)); if (document.getElementById('ct-t0')) f.tiers = f.tiers.map((_, i) => v('ct-t' + i)); }
  }

  /* editing a poll (D, 13 Dec 2026): its managers and editors fix the question, note, score labels and answers */
  function editView(el) {
    const p = S.poll, sc = p.kind === 'scale', ti = p.kind === 'tier', rk = p.kind === 'rank', locked = rk && p.total > 0, cnt = new Map((p.counts || []).map(x => [x.idx, x.n])), refs = H.refOptions(), n = p.options.length;
    el.innerHTML = `<div class="ct ct-edit"><h2>Edit poll</h2>
      <p class="ct-note">Fix a mistake. Everyone who voted sees the poll as it is now, marked Edited.</p>
      ${S.msg ? `<div class="msg">${e(S.msg)}</div>` : ''}
      <div class="ct-form"><label>Question<input id="ce-q" maxlength="200" value="${e(p.question)}"></label>
        <label>Note (optional)<textarea id="ce-note" maxlength="500" rows="3">${e(p.note || '')}</textarea></label>
        ${sc ? `<label>1 means<input id="ce-low" maxlength="40" value="${e(p.low_label || '')}"></label><label>${n} means<input id="ce-high" maxlength="40" value="${e(p.high_label || '')}"></label>` : ''}
        <div class="acts"><button type="button" class="btn go" data-ce-save="1">Save changes</button></div></div>
      ${sc ? `<p class="ct-note">A score poll keeps its 1 to ${n} range.</p>` : `<section class="ct-sec"><h3>Answers</h3>
        <ul class="ct-elist">${p.options.map(o => { const v = cnt.get(o.idx) || 0;
          return `<li>${o.other ? '<span class="ct-otherlab">Other (people say what)</span>' : `<input data-ce-label="${o.idx}" maxlength="80" value="${e(o.label)}" list="ce-refs" aria-label="Answer"><button type="button" class="btn" data-ce-rename="${o.idx}">Save</button>`}
            ${S.rmIdx === o.idx ? `<span class="ct-confirm">${!v ? 'Remove this answer?' : ti ? `Remove it from the ${votes(v)} that placed it? Those voters keep the rest of their tiers.` : rk ? 'Remove it? In everyone’s ranking, the answers below it move up.' : p.kind === 'multi' ? `Remove it from the ${votes(v)} that include it? Those voters keep their other answers; anyone who picked only this can vote again.` : `Remove it and its ${votes(v)}? Those voters can vote again.`} <button type="button" class="btn go" data-ce-remove="${o.idx}">Yes, remove</button><button type="button" class="btn" data-ce-rmcancel="1">Keep it</button></span>`
              : (o.other || p.options.filter(x => !x.other).length > 2) ? `<button type="button" class="btn" data-ce-rmask="${o.idx}">Remove${v && !rk ? ` (${v} vote${v === 1 ? '' : 's'})` : ''}</button>` : ''}</li>`; }).join('')}</ul>
        ${locked ? '<p class="ct-note">People have already ranked these, so you can’t add an answer. Duplicate the poll to start again with a longer list.</p>' : n < maxOpt() ? `<div class="ct-assignrow"><label>Add an answer<input id="ce-add" maxlength="80" list="ce-refs" placeholder="Type, or pick a sailor, team or event"></label><button type="button" class="btn" data-ce-add="1">Add</button></div>` : `<p class="ct-note">That’s the most answers a poll can have (${maxOpt()}).</p>`}
        ${rk || ti || p.options.some(o => o.other) ? '' : '<div class="ct-sim ct-suggest"><strong>Add an Other answer?</strong> People who pick it say what they mean. Only you and the editors see what they write, and you can turn a popular one into a real answer, with everyone who wrote it moved onto it. <div class="acts"><button type="button" class="btn go" data-ce-addother="1">Add Other</button></div></div>'}
        <datalist id="ce-refs">${refs.map(r => `<option value="${e(r.label)}">`).join('')}</datalist></section>`}
      ${ti ? `<section class="ct-sec ct-tnames"><h3>Tiers, best first</h3><p class="ct-note">${p.total ? 'Rename them any time. People have voted, so the number of tiers is fixed.' : 'Rename them, or leave one blank to drop it (2 to 7 tiers).'}</p>
        ${Array.from({ length: p.total ? p.tiers.length : 7 }, (_, i) => `<div class="ct-optrow"><span class="ct-tsw" style="background:${p.total ? tcol(p, i + 1) : 'transparent'}"></span><input data-ce-tier maxlength="24" value="${e(p.tiers[i] || '')}" aria-label="Tier ${i + 1}"></div>`).join('')}
        <div class="acts"><button type="button" class="btn" data-ce-tiers="1">Save the tiers</button></div></section>` : ''}
      ${(p.kind === 'choice' && !p.has_answer) || p.kind === 'multi' ? `<section class="ct-sec"><h3>More than one answer</h3>
        <p class="ct-note">${p.kind === 'multi' ? 'People can pick more than one answer. You can go back to pick one only while nobody has picked more.' : 'Let people pick more than one answer. Votes so far are kept, and those voters can add to theirs.'}</p>
        <div class="ct-assignrow"><label>People can pick ${limSel('ce-lim', p.max_picks)}</label><button type="button" class="btn" data-ce-multi="on">${p.kind === 'multi' ? 'Save' : 'Allow more than one'}</button>${p.kind === 'multi' ? '<button type="button" class="btn" data-ce-multi="off">Back to pick one</button>' : ''}</div></section>` : ''}
      <section class="ct-sec"><h3>Takes</h3><p class="ct-note">${p.takes_off ? 'Takes are off for this poll.' : 'Paid members can add a one-line take to their vote, and people can like and report them.'}</p>
        <div class="acts"><button type="button" class="btn" data-ce-takes="${p.takes_off ? 'on' : 'off'}">${p.takes_off ? 'Turn takes on' : 'Turn takes off for this poll'}</button></div></section>
      <div class="acts"><button type="button" class="btn" data-ce-done="1">Done</button></div></div>`;
  }
  /* ---------- pick any and rankings: choices are drafted on the page, then sent in one go ---------- */
  const draft = p => S.draft || (p.kind === 'rank' && p.my_picks && !S.reRank ? [] : p.my_picks || []);
  const same = (a, b) => a.length === b.length && a.every((x, i) => x === b[i]);
  function multiOpts(p) {
    const c = p.can, d = draft(p), full = p.max_picks && d.length >= p.max_picks, tot = Array.isArray(p.counts), my = p.my_picks || [];
    const othOn = p.options.some(o => o.other && d.includes(o.idx)), changed = !same(d, my) || (othOn && S.draftOther != null && S.draftOther.trim() !== (p.my_other || ''));
    return rows(p, p.counts || [], p.total || 0, true).map(x => { const o = x.o, on = d.includes(o.idx), mine = my.includes(o.idx);
      const tag = mine ? ` <span class="ct-tag">Your vote${o.other && p.my_other ? ': ' + e(p.my_other) : ''}</span>` : '';
      return `<li class="ct-opt${on ? ' ct-mine' : ''}">${c.vote ? `<button type="button" class="ct-pick ct-tick" role="checkbox" data-ct-tick="${o.idx}" aria-checked="${on}" aria-label="${e(o.label)}"${!on && full ? ' disabled' : ''}>${on ? '✓' : ''}</button>` : ''}<span class="ct-ol">${o.ref ? H.refLink(o.ref, o.label) : e(o.label)}${tag}</span>${tot ? `<span class="ct-bar"><i style="width:${x.w}%;background:${col(p, o.idx)}"></i></span><span class="ct-pc">${x.t}</span>` : ''}
        ${o.other && on && c.vote ? `<div class="ct-otherin"><input id="ct-moth" maxlength="40" placeholder="Say what (only the poll’s owner sees this)" aria-label="Say what Other is" value="${e(S.draftOther != null ? S.draftOther : p.my_other || '')}"></div>` : ''}</li>`; }).join('')
      + (tot && p.total ? '<li class="ct-foot ct-note">Percentages are of voters, so they can add up to more than 100%.</li>' : '')
      + (c.vote ? `<li class="ct-foot acts"><button type="button" class="btn go" data-ct-cast="1"${S.busy || !d.length || !changed ? ' disabled' : ''}>${p.my_picks ? 'Change my vote' : d.length > 1 ? `Vote for these ${d.length}` : 'Vote'}</button>${p.my_picks && changed ? '<button type="button" class="btn" data-ct-undraft="1">Keep my vote</button>' : ''}</li>` : '');
  }
  /* ranking: tap in order (the last one places itself), then adjust with the arrows */
  function rankOpts(p) {
    const c = p.can, N = p.options.length, lab = new Map(p.options.map(o => [o.idx, o])), d = draft(p).filter(i => lab.has(i)), tot = Array.isArray(p.counts), my = p.my_picks || [];
    const open = c.vote && (!p.my_picks || S.reRank), left = p.options.filter(o => !d.includes(o.idx));
    const name = o => o.ref && !open ? H.refLink(o.ref, o.label) : e(o.label);
    const ed = !open ? '' : `<li class="ct-foot ct-rank"><ol class="ct-rlist">${d.map((i, n) => { const l = e(lab.get(i).label);
        return `<li><span class="ct-rn">${n + 1}</span><span class="ct-ol">${l}</span><button type="button" class="ct-rb" data-ct-mv="up" data-i="${i}" aria-label="Move ${l} up"${n ? '' : ' disabled'}>↑</button><button type="button" class="ct-rb" data-ct-mv="down" data-i="${i}" aria-label="Move ${l} down"${n < d.length - 1 ? '' : ' disabled'}>↓</button><button type="button" class="ct-rb" data-ct-mv="out" data-i="${i}" aria-label="Take ${l} out of your ranking">×</button></li>`; }).join('')}</ol>
      ${left.length ? `<p class="ct-note">${d.length ? `Tap your number ${d.length + 1}:` : 'Tap your number 1:'}</p><div class="ct-left">${left.map(o => `<button type="button" class="ct-chip" data-ct-mv="in" data-i="${o.idx}">${e(o.label)}</button>`).join('')}</div>` : ''}
      <div class="acts"><button type="button" class="btn go" data-ct-cast="1"${S.busy || d.length < N || same(d, my) ? ' disabled' : ''}>${p.my_picks ? 'Change my ranking' : 'Submit my ranking'}</button>${d.length && !p.my_picks ? '<button type="button" class="btn" data-ct-undraft="1">Start again</button>' : ''}${p.my_picks ? '<button type="button" class="btn" data-ct-undraft="1">Keep my ranking</button>' : ''}</div></li>`;
    const res = !tot ? (open ? '' : p.options.map(o => `<li class="ct-opt"><span class="ct-ol">${name(o)}</span></li>`).join(''))
      : !p.total ? (open ? '' : p.options.map(o => `<li class="ct-opt"><span class="ct-ol">${name(o)}</span></li>`).join('') + '<li class="ct-foot ct-note">Nobody has ranked these yet.</li>')
      : `${open ? '<li class="ct-foot"><h3 class="ct-sofar">The ranking so far</h3></li>' : ''}${rows(p, p.counts, p.total).map((x, i) => { const at = my.indexOf(x.o.idx);
        return `<li class="ct-opt ct-ropt"><span class="ct-rn">${i + 1}</span><span class="ct-ol">${name(x.o)}${at >= 0 ? ` <span class="ct-tag">Your no. ${at + 1}</span>` : ''}${x.first ? ` <span class="ct-firsts">first for ${x.first}</span>` : ''}</span><span class="ct-bar"><i style="width:${x.w}%;background:${col(p, x.o.idx)}"></i></span><span class="ct-pc">${x.t}</span></li>`; }).join('')}<li class="ct-foot ct-note">In order of average position, shown on the right: 1 is best.</li>`;
    return ed + res + (c.vote && !open ? '<li class="ct-foot acts"><button type="button" class="btn" data-ct-rerank="1">Change my ranking</button></li>' : '');
  }
  /* tiers: the highlighted option goes in the tier you tap, then the next one is up; or drag. S.draft = {idx: tier} */
  const myTiers = p => Object.fromEntries((p.my_picks || []).map((x, i) => [x, p.my_tiers[i]]));
  const tdraft = p => { const d = S.draft || myTiers(p); return Object.fromEntries(p.options.filter(o => d[o.idx]).map(o => [o.idx, d[o.idx]])); };
  const tkey = d => JSON.stringify(Object.keys(d).sort((a, b) => a - b).map(k => [k, d[k]]));
  function tierOpts(p) {
    const c = p.can, open = c.vote && (!p.my_picks || S.reRank), tot = Array.isArray(p.counts) && p.total > 0;
    let ed = '';
    if (open) {
      const d = tdraft(p), left = p.options.filter(o => !d[o.idx]), cur = p.options.find(o => o.idx === S.sel) || left[0], n = p.options.length - left.length;
      const chip = o => `<button type="button" class="ct-tchip${cur === o ? ' on' : ''}" draggable="true" data-ct-tsel="${o.idx}" aria-pressed="${cur === o}">${e(o.label)}</button>`;
      ed = `<li class="ct-foot ct-rank ct-tedit"><p class="ct-tnow" aria-live="polite">${cur ? `Where does <strong>${e(cur.label)}</strong> go? Tap a tier.${d[cur.idx] ? ' <button type="button" class="linky" data-ct-tput="0">Take it out</button>' : ''}` : 'All placed. Tap one to move it, or submit.'}</p>
        <div class="ct-tboard">${p.tiers.map((t, i) => tierRow(p, i + 1, p.options.filter(o => d[o.idx] === i + 1).map(chip).join(''), `<button type="button" data-ct-tput="${i + 1}" aria-label="${cur ? `Put ${e(cur.label)} in ${e(t)}` : e(t)}">${e(t)}</button>`, ` data-ct-tput="${i + 1}"`)).join('')}</div>
        ${left.length ? `<div class="ct-tray" data-ct-tput="0" data-tray="1">${left.map(chip).join('')}</div><p class="ct-note">Leave out any you have no view on.</p>` : ''}
        <div class="acts"><button type="button" class="btn go" data-ct-tcast="1"${S.busy || !n || tkey(d) === tkey(myTiers(p)) ? ' disabled' : ''}>${p.my_picks ? 'Change my tiers' : n && left.length ? `Submit my tiers (${n} of ${p.options.length})` : 'Submit my tiers'}</button>${p.my_picks ? '<button type="button" class="btn" data-ct-undraft="1">Keep my tiers</button>' : n ? '<button type="button" class="btn" data-ct-undraft="1">Start again</button>' : ''}</div></li>`;
    }
    const mine = !open && p.my_picks && S.tview === 'mine', l = tot ? rows(p, p.counts, p.total) : [];
    const sw = !open && p.my_picks && tot ? `<div class="ct-chips"><button type="button" class="ct-chip${mine ? '' : ' on'}" data-ct-tview="all">Everyone’s verdict</button><button type="button" class="ct-chip${mine ? ' on' : ''}" data-ct-tview="mine">Your tiers</button></div>` : '';
    const res = mine ? board(p, p.my_picks.map(i => p.options.find(o => o.idx === i)).concat(p.options.filter(o => !p.my_picks.includes(o.idx))), new Map(Object.entries(myTiers(p)).map(([k, v]) => [+k, v])))
      : tot ? `${open ? '<h3 class="ct-sofar">The verdict so far</h3>' : ''}${verdict(p, l)}<p class="ct-note">The average tier from the people who placed each one. <button type="button" class="linky" data-ct-spread="1" aria-expanded="${!!S.spread}">${S.spread ? 'Hide the spread' : 'See the spread'}</button></p>
        ${S.spread ? `<ul class="ct-cut">${l.filter(x => x.n).map(x => `<li><span class="ct-gl">${e(x.o.label)}</span><span class="ct-stack">${(x.dist || []).map((n, i) => n ? `<i style="width:${n / x.n * 100}%;background:${tcol(p, i + 1)}" title="${e(p.tiers[i])}: ${votes(n)}"></i>` : '').join('')}</span><span class="ct-n">${x.n}</span></li>`).join('')}</ul><p class="ct-note">Green is the top tier. The figure is how many people placed it.</p>` : ''}`
      : open ? '' : `<div class="ct-tboard">${p.tiers.map((_, i) => tierRow(p, i + 1, '')).join('')}</div><div class="ct-tray">${p.options.map(o => `<span class="ct-tchip">${e(o.label)}</span>`).join('')}</div>${Array.isArray(p.counts) ? '<p class="ct-note">No votes yet.</p>' : ''}`;
    return ed + (sw || res ? `<li class="ct-foot">${sw}${res}</li>` : '') + (c.vote && !open ? '<li class="ct-foot acts"><button type="button" class="btn" data-ct-rerank="1">Change my tiers</button></li>' : '');
  }
  function pollPage(el) {
    if (S.pollState === 'loading' && !S.poll) { el.innerHTML = '<div class="ct"><p class="ct-note">Loading…</p></div>'; return; }
    if (!S.poll) { el.innerHTML = `<div class="ct"><h2>Poll not found</h2><p class="ct-note">${S.pollState === 'failed' ? 'It couldn’t be loaded just now.' : 'This poll doesn’t exist or has been taken down.'}</p><div class="acts"><button type="button" class="btn" data-ct-home="1">All polls</button></div></div>`; return; }
    const p = S.poll, c = p.can, total = p.total || 0, counts = new Map((p.counts || []).map(x => [x.idx, x.n])), tot = Array.isArray(p.counts);
    const closed = p.correct != null;
    let opts;
    if (p.kind === 'scale') {
      const max = Math.max(1, ...p.options.map(o => counts.get(o.idx) || 0)), avg = avgOf([...counts].map(([idx, n]) => ({ idx, n })));
      opts = `<li class="ct-scale">${c.vote ? `<div class="ct-scorebtns">${p.options.map(o => `<button type="button" class="ct-score${p.my_vote === o.idx ? ' on' : ''}" data-ct-vote="${o.idx}" aria-pressed="${p.my_vote === o.idx}" style="--c:${col(p, o.idx)}">${e(o.label)}</button>`).join('')}</div>`
          : p.my_vote != null ? `<p>Your score: <strong>${e(p.options[p.my_vote].label)}</strong> out of ${p.options.length}</p>`
          : `<div class="ct-scorebtns" aria-label="The scores">${p.options.map(o => `<span class="ct-score ct-static" style="--c:${col(p, o.idx)}">${e(o.label)}</span>`).join('')}</div>`}
        ${p.low_label || p.high_label ? `<div class="ct-endl"><span>1 = ${e(p.low_label || '')}</span><span>${p.options.length} = ${e(p.high_label || '')}</span></div>` : ''}
        ${tot ? `<div class="ct-avg"><strong>${fmtAvg(avg)}</strong> <span>average out of ${p.options.length}</span></div>
          <div class="ct-histo">${p.options.map(o => { const n = counts.get(o.idx) || 0; return `<div class="ct-hcol${p.my_vote === o.idx ? ' ct-mine' : ''}" title="${e(o.label)}: ${n} vote${n === 1 ? '' : 's'}"><span class="ct-hn">${n || ''}</span><i style="height:${Math.round(n / max * 100)}%;background:${col(p, o.idx)}"></i><span class="ct-hl">${e(o.label)}</span></div>`; }).join('')}</div>` : ''}</li>`;
    } else if (isList(p)) opts = p.kind === 'multi' ? multiOpts(p) : p.kind === 'tier' ? tierOpts(p) : rankOpts(p);
    else opts = p.options.map(o => {
      const n = counts.get(o.idx) || 0, mine = p.my_vote === o.idx, right = closed && p.correct === o.idx;
      const bar = tot ? `<span class="ct-bar"><i style="width:${pct(n, total)}%;background:${col(p, o.idx)}"></i></span><span class="ct-pc">${pct(n, total)}%</span>` : '';
      const label = `<span class="ct-ol">${o.ref ? H.refLink(o.ref, o.label) : e(o.label)}${right ? ' <span class="ct-tag ct-done">Right answer</span>' : ''}${mine ? ' <span class="ct-tag">Your vote</span>' : ''}</span>`;
      if (o.other) { const open = c.vote && (S.otherOpen === o.idx);
        const lab = `<span class="ct-ol">Other${mine && p.my_other ? ` <span class="ct-tag">Your vote: ${e(p.my_other)}</span>` : mine ? ' <span class="ct-tag">Your vote</span>' : ''}</span>`;
        return `<li class="ct-opt${mine ? ' ct-mine' : ''}">${c.vote ? `<button type="button" class="ct-pick" data-ct-other="${o.idx}" aria-pressed="${mine}" title="${mine ? 'Change what you said' : 'Vote Other and say what'}">${mine ? '●' : '○'}</button>` : ''}${lab}${bar}
          ${open ? `<div class="ct-otherin"><input id="ct-othtext" maxlength="40" placeholder="Say what (only the poll’s owner sees this)" value="${e(p.my_other || '')}"><button type="button" class="btn go" data-ct-othergo="${o.idx}">${mine ? 'Save' : 'Vote'}</button><button type="button" class="btn" data-ct-othercancel="1">Cancel</button></div>` : ''}</li>`; }
      return `<li class="ct-opt${mine ? ' ct-mine' : ''}">${c.vote ? `<button type="button" class="ct-pick" data-ct-vote="${o.idx}" aria-pressed="${mine}" title="${mine ? 'Your vote' : p.my_vote != null ? 'Change your vote to this' : 'Vote for this'}">${mine ? '●' : '○'}</button>` : ''}${label}${bar}</li>`;
    }).join('');
    const mod = c.moderate ? `<div class="ct-mod"><strong>Editors</strong>
        <button type="button" class="btn" data-ct-mod="${p.featured ? 'unfeature' : 'feature'}">${p.featured ? 'Unfeature' : 'Feature'}</button>
        <button type="button" class="btn" data-ct-mod="${p.hidden ? 'unhide' : 'hide'}">${p.hidden ? 'Show again' : 'Take down'}</button>
        ${p.has_answer ? `<select id="ct-right"><option value="">${closed ? 'Reopen (no right answer yet)' : 'Mark the right answer…'}</option>${p.options.map(o => `<option value="${o.idx}"${p.correct === o.idx ? ' selected' : ''}>${e(o.label)}</option>`).join('')}</select><button type="button" class="btn" data-ct-mod="resolve">Save</button>` : ''}
        ${H.pageOptions ? `<div class="ct-assign"><span class="ct-note">Shown on: ${(p.pages || []).length ? (p.pages || []).map(pg => `<span class="ct-pg">${e(pg.name)}<button type="button" class="ct-pgx" data-ct-unassign="${e(pg.ref)}" title="Take it off ${e(pg.name)}" aria-label="Take it off ${e(pg.name)}">×</button></span>`).join('') : 'no pages yet'}</span>
          <div class="ct-assignrow"><label>Show on another page <input id="ct-page" list="ct-pages" placeholder="Organisation, team, club, event…"></label><datalist id="ct-pages">${H.pageOptions().map(r => `<option value="${e(r.label)}">`).join('')}</datalist><button type="button" class="btn" data-ct-assign="1">Add</button></div></div>` : ''}</div>` : '';
    el.innerHTML = `<div class="ct ct-poll"><p class="ct-crumb"><button type="button" class="linky" data-ct-home="1">Polls</button>${p.featured ? ' · <span class="ct-tag">Featured</span>' : ''}${p.hidden ? ' · <span class="ct-tag ct-warn">Taken down</span>' : ''}${c.edit ? '<button type="button" class="btn ct-editbtn" data-ct-editon="1">Edit poll</button>' : ''}</p>
      <h2>${e(p.question)}</h2>
      <div class="ct-meta">${p.author ? `<span>by ${H.personLink(p.author)}</span>` : ''}<span>${e(H.fmtDate(p.created_at))}</span>${p.edited_at ? `<span title="Edited ${e(H.fmtDate(p.edited_at))}">Edited</span>` : ''}${p.kind !== 'choice' ? `<span class="ct-tag">${KIND[p.kind]}</span>` : ''}${tot ? `<span>${votes(total)}</span>` : ''}${closed ? `<span>Closed ${e(H.fmtDate(p.resolved_at))}</span>` : ''}</div>
      ${closed ? `<div class="ct-closedbar"><strong>Closed ${e(H.fmtDate(p.resolved_at))}.</strong> The answer: <strong>${e((p.options.find(o => o.idx === p.correct) || {}).label)}</strong>${p.called != null && total ? ` · ${p.called} of ${total} called it (${pct(p.called, total)}%)` : ''}${p.my_vote != null ? (p.my_vote === p.correct ? ' · <span class="ct-tag ct-done">You called it</span>' : ' · <span class="ct-tag">You missed this one</span>') : ''} · <button type="button" class="linky" data-ct-archive="1">More closed polls</button></div>` : ''}
      ${p.note ? `<p class="ct-notep">${e(p.note)}</p>` : ''}
      ${S.msg ? `<div class="msg">${e(S.msg)}</div>` : ''}
      ${c.vote && (S.pending == null || p.my_vote == null) ? voteNote(p) : ''}
      <ul class="ct-opts-list">${opts}</ul>
      ${c.vote && S.pending != null && p.my_vote != null ? voteNote(p) : ''}
      ${(p.pages || []).filter(pg => pg.ref !== p.as_ref).length ? `<p class="ct-note">Also on ${p.pages.filter(pg => pg.ref !== p.as_ref).map(pg => H.personLink(pg)).join(', ')}</p>` : ''}
      ${p.posted_by ? `<p class="ct-note">Posted by ${H.personLink(p.posted_by)} for ${e(p.author ? p.author.name : '')}. Only its managers and the editors see this.</p>` : ''}
      ${!c.results ? `<div class="ct-cta">${H.joinHtml('results')}</div>` : ''}
      ${takesBlock(p)}
      ${c.edit && p.options.some(o => o.other) ? othersBlock(p) : ''}
      ${c.embed || c.own ? embedBlock(p) : ''}
      ${H.qr ? qrBlock(p) : ''}
      ${c.results ? respBlock(p) : ''}
      ${c.results ? cutBlock(p) : ''}
      ${mod}
      <div class="acts"><button type="button" class="btn" data-ct-copy="1">Copy link</button>${H.signedIn() ? '<button type="button" class="btn" data-ct-dup="1" title="A new poll with the same answers, to edit before you post it">Duplicate</button>' : ''}${c.edit ? '<button type="button" class="btn" data-ct-editon="1">Edit poll</button>' : ''}${c.own && !p.hidden ? `<button type="button" class="btn" data-ct-withdraw="1">${p.as_ref ? 'Withdraw this poll' : 'Withdraw my poll'}</button>` : ''}${H.signedIn() ? '<button type="button" class="btn" data-ct-report="1">Report this poll</button>' : ''}<button type="button" class="btn" data-ct-home="1">All polls</button></div></div>`;
  }

  /* QR codes (D, 22 Dec 2026: "Good for people who produce video for non-phone devices"): a code that opens the poll,
     to put on screen in a video, on TV, on a slide or in print. Three downloads: a see-through overlay tile, a full 16:9
     slide, and an SVG for designers. Anyone can make one: it's only the poll's link. */
  const qrLink = sh => (H.qrUrl ? H.qrUrl(sh) : H.shareUrl(sh));
  function qrSvgOf(text, fg, bg) {
    const q = H.qr(text); if (!q) return '';
    const n = q.getModuleCount(), m = 4; let d = '';
    for (let r = 0; r < n; r++) for (let c = 0; c < n; c++) if (q.isDark(r, c)) d += `M${c + m} ${r + m}h1v1h-1z`;
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${n + 2 * m} ${n + 2 * m}" shape-rendering="crispEdges" role="img" aria-label="QR code for this poll"><rect width="100%" height="100%" fill="${bg || '#fff'}"/><path d="${d}" fill="${fg || '#0b1630'}"/></svg>`;
  }
  function qrBlock(p) {
    if (!S.qrOpen) return `<section class="ct-sec ct-qr"><h3>QR code for this poll</h3><p class="ct-note">For video, TV, slides and print: viewers scan it with their phone to vote.</p><div class="acts"><button type="button" class="btn" data-ct-qr="1" aria-expanded="false">Get the QR code</button></div></section>`;
    const url = qrLink(p.short), svg = qrSvgOf(url);
    return `<section class="ct-sec ct-qr"><h3>QR code for this poll</h3>
      <p class="ct-note">Put it on screen in a video, on TV, on a slide or in print: viewers scan it with their phone and land on the poll to vote. It opens <span class="ct-mono">${e(url)}</span></p>
      <div class="ct-qrbox">${svg || '<p class="ct-note">Drawing the code…</p>'}</div>
      ${svg ? `<div class="acts"><button type="button" class="btn go" data-ct-qrdl="tile">Overlay for video (see-through PNG)</button><button type="button" class="btn" data-ct-qrdl="slide">Landscape slide (16:9, 1920 × 1080)</button><button type="button" class="btn" data-ct-qrdl="tall">Portrait card (9:16, 1080 × 1920)</button><button type="button" class="btn" data-ct-qrdl="svg">SVG for designers</button></div>
      <p class="ct-note">For video: keep the code at least a fifth of the screen's height and on screen for five seconds or more, and keep the white tile behind it over moving footage.</p>` : ''}</section>`;
  }
  function qrDownload(kind) {
    const p = S.poll; if (!p) return; const url = qrLink(p.short), q = H.qr(url); if (!q) return;
    const site = H.siteName ? H.siteName() : '';
    const base = (p.question.replace(/[^\p{L}\p{N} _-]/gu, '').trim().slice(0, 60) || 'Poll') + ' - QR';
    const save = (blob, name) => { const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = name; document.body.appendChild(a); a.click(); setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 1000); };
    if (kind === 'svg') return save(new Blob([qrSvgOf(url)], { type: 'image/svg+xml' }), base + '.svg');
    const n = q.getModuleCount(), quiet = 4;
    const draw = (x, ox, oy, size) => { const cell = Math.floor(size / (n + 2 * quiet)), s2 = cell * (n + 2 * quiet), dx = Math.round(ox + (size - s2) / 2), dy = Math.round(oy + (size - s2) / 2);
      x.fillStyle = '#ffffff'; x.fillRect(dx, dy, s2, s2); x.fillStyle = '#0b1630';
      for (let r = 0; r < n; r++) for (let c = 0; c < n; c++) if (q.isDark(r, c)) x.fillRect(dx + (c + quiet) * cell, dy + (r + quiet) * cell, cell, cell); };
    const wrap = (x, text, maxW) => { const words = text.split(/\s+/), lines = []; let l = '';
      for (const w of words) { const t = l ? l + ' ' + w : w; if (x.measureText(t).width > maxW && l) { lines.push(l); l = w; } else l = t; } if (l) lines.push(l); return lines; };
    const cv = document.createElement('canvas'), x = cv.getContext('2d');
    if (kind === 'tile') {   /* white rounded tile on a see-through picture: drop it over video */
      const W = 720, H2 = 900; cv.width = W; cv.height = H2;
      x.fillStyle = '#ffffff'; const r = 40; x.beginPath(); x.moveTo(r, 0); x.arcTo(W, 0, W, H2, r); x.arcTo(W, H2, 0, H2, r); x.arcTo(0, H2, 0, 0, r); x.arcTo(0, 0, W, 0, r); x.closePath(); x.fill();
      draw(x, 40, 40, W - 80);
      x.fillStyle = '#12264d'; x.textAlign = 'center'; x.font = '700 62px "IBM Plex Sans",system-ui,sans-serif'; x.fillText('Scan to vote', W / 2, W + 40);
      if (site) { x.fillStyle = '#5a6680'; x.font = '400 34px "IBM Plex Sans",system-ui,sans-serif'; x.fillText(site, W / 2, W + 100); }
    } else if (kind === 'tall') {   /* 9:16 card for phone-shaped video (Reels, Shorts, TikTok, Stories): question on top, big code below */
      const W = 1080, H2 = 1920, qs = 820; cv.width = W; cv.height = H2;
      x.fillStyle = '#12264d'; x.fillRect(0, 0, W, H2); x.textAlign = 'center';
      x.fillStyle = '#9fb3d9'; x.font = '600 40px "IBM Plex Sans",system-ui,sans-serif'; x.fillText((site ? site + ' · ' : '') + 'Poll', W / 2, 220);
      x.fillStyle = '#ffffff'; x.font = '600 72px "Newsreader",Georgia,serif';
      const lines = wrap(x, p.question, W - 160).slice(0, 5); lines.forEach((l, i) => x.fillText(l, W / 2, 360 + i * 88));
      const qy = Math.max(360 + lines.length * 88 + 40, 820); draw(x, (W - qs) / 2, qy, qs);
      x.fillStyle = '#f2b880'; x.font = '700 64px "IBM Plex Sans",system-ui,sans-serif'; x.fillText('Scan to vote', W / 2, qy + qs + 110);
      x.fillStyle = '#9fb3d9'; x.font = '400 32px "IBM Plex Sans",system-ui,sans-serif'; x.fillText(url.replace(/^https?:\/\//, ''), W / 2, H2 - 90, W - 120);
    } else {                  /* 16:9 slide: the question on the left, the code on the right */
      const W = 1920, H2 = 1080, qs = 760; cv.width = W; cv.height = H2;
      x.fillStyle = '#12264d'; x.fillRect(0, 0, W, H2);
      draw(x, W - 120 - qs, (H2 - qs) / 2, qs);
      x.fillStyle = '#9fb3d9'; x.font = '600 40px "IBM Plex Sans",system-ui,sans-serif'; x.fillText((site ? site + ' · ' : '') + 'Poll', 120, 200);
      x.fillStyle = '#ffffff'; x.font = '600 76px "Newsreader",Georgia,serif';
      wrap(x, p.question, W - qs - 360).slice(0, 6).forEach((l, i) => x.fillText(l, 120, 330 + i * 92));
      x.fillStyle = '#f2b880'; x.font = '700 54px "IBM Plex Sans",system-ui,sans-serif'; x.fillText('Scan to vote →', 120, H2 - 170);
      x.fillStyle = '#9fb3d9'; x.font = '400 34px "IBM Plex Sans",system-ui,sans-serif'; x.fillText(url.replace(/^https?:\/\//, ''), 120, H2 - 110);
    }
    cv.toBlob(b => { if (b) save(b, base + (kind === 'tile' ? ' overlay' : kind === 'tall' ? ' portrait' : ' slide') + '.png'); }, 'image/png');
  }

  /* D, 13 Dec 2026: make it clear you can change your vote, and that every change is recorded */
  const optName = (p, idx) => (p.options.find(x => x.idx === idx) || {}).label || '';
  /* a list vote in words; long rankings show the top 3 with the rest folded */
  function tierText(p, picks, tiers) {
    const l = p.tiers.map((t, k) => { const x = (picks || []).filter((_, i) => tiers[i] === k + 1); return x.length ? `${t}: ${x.map(i => optName(p, i)).join(', ')}` : ''; }).filter(Boolean);
    return `${e(l[0] || '')}${l.length > 1 ? ` <details class="ct-more"><summary>the rest</summary> ${e(l.slice(1).join(' · '))}</details>` : ''}`;
  }
  function listText(p, picks, other, tiers) {
    if (p.kind === 'tier') return tierText(p, picks, tiers || []);
    const l = (picks || []).map((i, n) => (p.kind === 'rank' ? `${n + 1}. ` : '') + optName(p, i) + (other && p.options.some(o => o.idx === i && o.other) ? ` (${other})` : ''));
    return p.kind === 'rank' && l.length > 4 ? `${e(l.slice(0, 3).join(', '))} <details class="ct-more"><summary>all ${l.length}</summary> ${e(l.slice(3).join(', '))}</details>` : e(l.join(', '));
  }
  /* earlier votes, without repeats (taking an answer off a poll can leave two the same) */
  const hkey = x => `${x.picks || x.idx}|${x.tiers || ''}`, histOf = h => (h || []).filter((x, i, a) => !i || hkey(x) !== hkey(a[i - 1]));
  function listNote(p) {
    if (!p.my_picks) return `<p class="ct-rule">${p.kind === 'tier' ? '<strong>How it works:</strong> one name is highlighted at a time. Tap the coloured tier it belongs in and the next one comes up. To do them in your own order, tap a name first, then its tier. Submit when you’re done.' : p.kind === 'multi' ? `Tick ${p.max_picks ? `up to ${p.max_picks} answers` : 'all that apply'}, then Vote.` : 'Tap them in order, best first; the arrows fix a slip. Rank them all, then Submit.'} You can change your vote while the poll is open, but <strong>every change is recorded</strong> and shown with your name.</p>`;
    const h = histOf(p.my_history);
    return `<div class="ct-rule">Your ${p.kind === 'tier' ? 'tiers' : p.kind === 'rank' ? 'ranking' : 'vote'}: <strong>${listText(p, p.my_picks, p.my_other, p.my_tiers)}</strong>${h.length ? ` (${e(H.fmtDate(h[h.length - 1].at))})` : ''}.${h.length > 1 ? `<div>Before: ${h.slice(0, -1).map(x => `${listText(p, x.picks, null, x.tiers)} (${e(H.fmtDate(x.at))})`).join(' → ')}.</div>` : ''} You can change it; your earlier votes stay on the record.</div>`;
  }
  const optLabel = (p, idx) => { const o = p.options.find(x => x.idx === idx); return o ? (p.kind === 'scale' ? o.label + '/' + p.options.length : o.other && p.my_vote === idx && p.my_other ? `Other (${p.my_other})` : o.label) : ''; };
  function voteNote(p) {
    if (isList(p)) return listNote(p);
    if (S.pending != null && p.my_vote != null && S.pending !== p.my_vote) return `<div class="ct-confirm" role="alert"><p>Change your vote from <strong>${e(optLabel(p, p.my_vote))}</strong> to <strong>${e(optLabel(p, S.pending))}</strong>? Your earlier vote stays on the record and is shown with your name.</p>
      <div class="acts"><button type="button" class="btn go" data-ct-confirm="1">Change my vote</button><button type="button" class="btn" data-ct-keep="1">Keep ${e(optLabel(p, p.my_vote))}</button></div></div>`;
    if (p.my_vote == null) return `<p class="ct-rule">${p.kind === 'scale' ? 'Tap a score' : 'Tap an option'} to vote. You can change your vote while the poll is open, but <strong>every change is recorded</strong> and shown with your name.</p>`;
    const h = p.my_history || [];
    return `<p class="ct-rule">Your vote: <strong>${e(optLabel(p, p.my_vote))}</strong>${h.length ? ` (${e(H.fmtDate(h[h.length - 1].at))})` : ''}.${h.length > 1 ? ` Your record: ${h.map(x => `${e(optLabel(p, x.idx))} (${e(H.fmtDate(x.at))})`).join(' → ')}.` : ''} Changed your mind? Tap another ${p.kind === 'scale' ? 'score' : 'option'}; your earlier votes stay on the record.</p>`;
  }
  function othersBlock(p) {
    const l = S.others;
    return `<section class="ct-sec ct-others"><h3>What people wrote under Other</h3><p class="ct-note">Only you${p.can.moderate && !p.can.own ? ' (the poll’s managers)' : ''} and the editors see this. Make a popular one a real answer and everyone who wrote it moves onto it.</p>
      ${!Array.isArray(l) ? '<p class="ct-note">Loading…</p>' : !l.length ? '<p class="ct-note">Nobody has voted Other yet.</p>'
        : `<ul class="ct-plist">${l.map(x => `<li><strong>${e(x.text)}</strong> · ${x.n} vote${x.n === 1 ? '' : 's'} <button type="button" class="btn" data-ct-promote="${e(x.text)}">Make it an answer</button></li>`).join('')}</ul>`}</section>`;
  }
  function takesBlock(p) {
    if (p.takes_off) return '';
    const l = S.takes, c = p.can, signed = H.signedIn();
    const mine = c.take ? (p.my_vote == null ? '<p class="ct-note">Vote, then add your take.</p>'
      : `<div class="ct-takein"><textarea id="ct-take" maxlength="140" rows="2" placeholder="Your take, in a line (140 characters). Shown with your name and your vote.">${e(p.my_take || '')}</textarea>
         <div class="acts"><button type="button" class="btn go" data-ct-takego="1">${p.my_take ? 'Save my take' : 'Post my take'}</button>${p.my_take ? '<button type="button" class="btn" data-ct-takedel="1">Delete it</button>' : ''}</div></div>`)
      : signed ? `<p class="ct-note">${H.takeUpgradeHtml ? H.takeUpgradeHtml() : 'Paid members can add their take.'}</p>` : '';
    const list = !Array.isArray(l) ? (l === null ? '' : '') : l.map(t => `<li class="ct-take${t.hidden ? ' ct-hid' : ''}"><div class="ct-takehd">${H.personLink(t.person)} <span class="ct-tag">${e(t.answer || '')}</span>${t.hidden ? ' <span class="ct-tag ct-warn">Hidden</span>' : ''}</div>
        <p>${e(t.text)}</p>
        <div class="ct-takeft">${signed && !t.mine ? `<button type="button" class="ct-like${t.liked ? ' on' : ''}" data-ct-like="${e(t.id)}" aria-pressed="${t.liked}">♥ ${t.likes || ''}</button>` : `<span class="ct-likes">♥ ${t.likes}</span>`}
          ${signed && !t.mine ? (t.reported ? '<span class="ct-note">Reported</span>' : `<button type="button" class="linky" data-ct-treport="${e(t.id)}">Report</button>`) : ''}
          ${c.moderate ? `<button type="button" class="linky" data-ct-thide="${e(t.id)}" data-on="${t.hidden ? 'show' : 'hide'}">${t.hidden ? 'Show again' : 'Hide'}</button>` : ''}</div></li>`).join('');
    if (!mine && !(Array.isArray(l) && l.length)) return '';
    return `<section class="ct-sec ct-takes"><h3>Takes${p.takes_n ? ` <span class="cnt">${p.takes_n}</span>` : ''}</h3>${mine}
      ${list ? `<ul class="ct-takelist">${list}</ul>` : ''}
      ${Array.isArray(l) && signed && l.length >= (S.takesN || 10) ? '<div class="acts"><button type="button" class="btn" data-ct-takemore="1">More takes</button></div>' : ''}
      ${!signed && Array.isArray(l) && l.length ? `<p class="ct-note">The most liked takes. ${H.joinHtml ? '' : ''}</p>` : ''}</section>`;
  }
  /* embedding on other websites (D, 13 Dec 2026): a paid feature, for the poll's managers */
  function embedBlock(p) {
    if (!p.can.embed) return `<section class="ct-sec ct-emb"><h3>Embed this poll on your website</h3>${H.embedUpgradeHtml()}</section>`;
    if (!p.embed_on) return `<section class="ct-sec ct-emb"><h3>Embed this poll on your website</h3><p class="ct-note">Show the question and the overall result on another site, such as your own website or blog. Any poll can be embedded, not only your own. Readers click through to vote here; who voted and the crosstabs stay on the book.</p><div class="acts"><button type="button" class="btn go" data-ct-embed="on">Get the embed code</button></div></section>`;
    const code = `<iframe src="${H.embedUrl(p.short)}" data-ct-poll title="Poll: ${p.question.replace(/"/g, '&quot;')}" loading="lazy" style="width:100%;max-width:640px;height:420px;border:0"></iframe><script async src="${H.embedScript()}"></scr` + `ipt>`;
    const st = S.embStats;
    return `<section class="ct-sec ct-emb"><h3>Embed this poll on your website</h3><p class="ct-note">Paste this where the poll should appear (in WordPress, use a Custom HTML block). It shows the question and the overall result; clicks open the poll here to vote.</p>
      <textarea class="ct-code" readonly rows="4" id="ct-embcode">${e(code)}</textarea>
      <div class="acts"><button type="button" class="btn go" data-ct-embcopy="1">Copy the code</button><a class="btn" href="${e(H.embedUrl(p.short))}" target="_blank" rel="noopener">Preview</a>${p.can.embed_off ? '<button type="button" class="btn" data-ct-embed="off" title="Editors only: it stops working on every site it’s on">Turn embedding off</button>' : ''}</div>
      ${!p.can.embed_stats ? '' : `<h4 class="ct-sub">Where it’s been seen</h4>${!Array.isArray(st) ? '<p class="ct-note">Loading…</p>' : !st.length ? '<p class="ct-note">No views from other websites yet.</p>'
        : `<ul class="ct-plist">${st.map(x => `<li>${e(x.site)}: ${x.views} view${x.views === 1 ? '' : 's'}, ${x.clicks} click${x.clicks === 1 ? '' : 's'} through</li>`).join('')}</ul>`}`}</section>`;
  }
  function respBlock(p) {
    const r = S.resp, byIdx = new Map(p.options.map(o => [o.idx, p.kind === 'scale' ? o.label + '/' + p.options.length : o.label]));
    const filt = `<div class="ct-chips"><button type="button" class="ct-chip${S.respOpt == null ? ' on' : ''}" data-ct-ropt="">Everyone</button>${p.options.map(o => `<button type="button" class="ct-chip${S.respOpt === o.idx ? ' on' : ''}" data-ct-ropt="${o.idx}">${e(byIdx.get(o.idx))}</button>`).join('')}</div>
      ${p.kind === 'rank' ? '<p class="ct-note">Tap an answer to see who put it first.</p>' : p.kind === 'tier' ? '<p class="ct-note">Tap one to see where people put it.</p>' : ''}
      ${S.respGroup ? `<p class="ct-note">Only ${e(S.respGroup.label)} · <button type="button" class="linky" data-ct-rgroup="">show everyone</button></p>` : ''}`;
    let list;
    if (r === 'loading' || r == null) list = '<p class="ct-note">Loading…</p>';
    else if (r === 'failed') list = '<p class="ct-note">Couldn’t be loaded just now.</p>';
    else if (!r.length) list = '<p class="ct-note">No votes here yet.</p>';
    else list = `<ul class="ct-resp">${r.map(x => {
      const hist = histOf(x.history).slice(0, -1), say = v => p.kind === 'tier' && S.respOpt != null ? ((i => i < 0 ? 'not placed' : e(p.tiers[v.tiers[i] - 1]))((v.picks || []).indexOf(S.respOpt))) : isList(p) ? listText(p, v.picks, null, v.tiers) : e(byIdx.get(v.idx));
      return `<li>${H.avatar(x.person.photo, x.person.name)}<div><div>${H.personLink(x.person)} <span class="ct-arrow">→</span> <strong>${say(x)}</strong> <span class="ct-when">${e(H.fmtDate(x.at))}</span></div>
        ${hist.length ? `<div class="ct-hist">Before: ${hist.map(h => `${say(h)} (${e(H.fmtDate(h.at))})`).join(' → ')}</div>` : ''}</div></li>`; }).join('')}</ul>
      ${!S.respAll && r.length >= 5 ? '<div class="acts"><button type="button" class="btn" data-ct-rall="1">Show all</button></div>' : ''}`;
    return `<section class="ct-sec"><h3>Who voted</h3>${filt}${list}</section>`;
  }

  function cutBlock(p) {
    if (!p.can.crosstab) return `<section class="ct-sec ct-lock"><h3>Crosstabs</h3><p class="ct-note">See how members, fans of each team, nationalities, age groups and home clubs voted, side by side.</p>${H.upgradeHtml()}</section>`;
    const dims = Array.isArray(S.dims) ? S.dims : [];
    const chips = `<div class="ct-chips">${dims.map(d => `<button type="button" class="ct-chip${S.dim === d.dim ? ' on' : ''}" data-ct-dim="${e(d.dim)}">${e(d.label)}</button>`).join('')}</div>`;
    let body = '<p class="ct-note">Pick a way to cut the results.</p>';
    if (S.dim) {
      if (S.cutState === 'loading') body = '<p class="ct-note">Loading…</p>';
      else if (S.cutState === 'failed' || !S.cut) body = '<p class="ct-note">Couldn’t be loaded just now.</p>';
      else {
        const g = S.cut.groups || [];
        body = (g.length && isList(p) ? groupCards(p, g, S.cut.dim, !S.cut.private) : g.length ? legend(p) + `<ul class="ct-cut">${g.map(x => { const t = x.n;
          return `<li${S.cut.private ? '' : ` data-ct-rgroup="${e(x.val)}" data-ct-rlabel="${e(H.groupLabel(S.cut.dim, x.val, x.label))}" class="ct-click" title="See who"`}><span class="ct-gl">${e(H.groupLabel(S.cut.dim, x.val, x.label))}</span>
            <span class="ct-stack">${x.counts.filter(c => c.n).map(c => `<i style="width:${pct(c.n, t)}%;background:${col(p, c.idx)}" title="${e(p.options.find(o => o.idx === c.idx).label)}: ${pct(c.n, t)}%"></i>`).join('')}</span><span class="ct-n">${p.kind === 'scale' ? `<strong>${fmtAvg(avgOf(x.counts))}</strong> · ` : ''}${t}</span></li>`; }).join('')}</ul>` : '<p class="ct-note">No groups to show yet.</p>')
          + (S.cut.private ? `<p class="ct-note">Built from answers people keep private: shown as totals only, and groups of fewer than ${S.cut.min_group} people are left out${S.cut.hidden_groups ? ` (${S.cut.hidden_groups} hidden)` : ''}.</p>` : '<p class="ct-note">Tap a group to see who in it voted what.</p>');
      }
    }
    return `<section class="ct-sec"><h3>Crosstabs</h3>${chips}${body}</section>`;
  }

  function archive(el) {
    const a = S.arch || [], byMonth = new Map();
    a.forEach(p => { const d = new Date(p.resolved_at || p.created_at), k = d.toLocaleDateString('en-GB', { month: 'long', year: 'numeric' }); if (!byMonth.has(k)) byMonth.set(k, []); byMonth.get(k).push(p); });
    el.innerHTML = `<div class="ct ct-arch"><p class="ct-crumb"><button type="button" class="linky" data-ct-home="1">Polls</button></p><h2>The archive</h2>
      <p class="ct-note">Closed polls: the right answer has been marked, so voting has ended. Newest first.</p>${S.msg ? `<div class="msg">${e(S.msg)}</div>` : ''}
      ${!a.length && !S.archBusy ? '<p class="ct-note">No closed polls yet.</p>' : ''}
      ${[...byMonth].map(([m, ps]) => `<section class="ct-sec"><h3>${e(m)}</h3><ul class="ct-list">${ps.map(pollCard).join('')}</ul></section>`).join('')}
      ${S.archBusy ? '<p class="ct-note">Loading…</p>' : S.archMore ? '<div class="acts"><button type="button" class="btn" data-ct-archmore="1">Show more</button></div>' : ''}</div>`;
  }
  function render(el) { if (!H) return; if (S.view === 'archive') archive(el); else if (S.view === 'new') newForm(el); else if (S.view === 'poll') (S.editing && S.poll && S.poll.can.edit ? editView(el) : pollPage(el)); else home(el); bind(el); }

  /* ---------- events (bound once per container) ---------- */
  function tierPut(idx, k) { const d = { ...tdraft(S.poll) }; if (k) d[idx] = k; else delete d[idx]; S.draft = d; S.sel = null; S.msg = ''; H.render(); }
  const bound = new WeakSet();
  function bind(el) {
    if (bound.has(el)) return; bound.add(el);
    el.addEventListener('input', ev => { if (ev.target.id === 'ct-sq') runSearch(ev.target.value.trim()); else if (ev.target.id === 'ct-q') runSimilar(ev.target.value.trim());
      else if (ev.target.id === 'ct-moth') { S.draftOther = ev.target.value; const g = el.querySelector('[data-ct-cast]'); if (g && S.poll) g.disabled = same(draft(S.poll), S.poll.my_picks || []) && S.draftOther.trim() === (S.poll.my_other || ''); } });
    /* tiers: drag and drop for mice; tapping does the same job on a phone or keyboard */
    let drag = null, over = null; const zone = ev => drag != null && ev.target.closest && ev.target.closest('.ct-tr[data-ct-tput],.ct-tray[data-ct-tput]'), lit = z => { if (over !== z) { if (over) over.classList.remove('ct-over'); over = z; if (z) z.classList.add('ct-over'); } };
    el.addEventListener('dragstart', ev => { const b = ev.target.closest && ev.target.closest('[data-ct-tsel]'); if (!b) return; drag = +b.dataset.ctTsel; ev.dataTransfer.setData('text/plain', b.textContent); ev.dataTransfer.effectAllowed = 'move'; });
    el.addEventListener('dragover', ev => { const z = zone(ev); if (z) ev.preventDefault(); if (drag != null) lit(z || null); });
    el.addEventListener('drop', ev => { const z = zone(ev); if (!z) return; ev.preventDefault(); const i = drag; drag = null; lit(null); tierPut(i, +z.dataset.ctTput); });
    el.addEventListener('dragend', () => { drag = null; lit(null); });
    el.addEventListener('click', async ev => {
      if (!['home', 'poll', 'new', 'archive'].includes(S.view) || !el.querySelector('.ct')) return;
      const t = ev.target; let b;
      if (b = t.closest('[data-ct-open]')) { ev.preventDefault(); H.go('poll=' + b.dataset.ctOpen); return; }
      if (t.closest('[data-ct-home]')) { ev.preventDefault(); H.go('polls'); return; }
      if (t.closest('[data-ct-archive]')) { ev.preventDefault(); H.go('polls-archive'); return; }
      if (t.closest('[data-ct-archmore]')) { ev.preventDefault(); loadArchive(); return; }
      if (t.closest('[data-ct-new]')) { ev.preventDefault(); S.form = { kind: 'choice', q: '', note: '', ans: false, opts: ['', ''], max: 10, low: '', high: '', as: '', lim: '', tiers: [...TIERS] }; H.go('polls-new'); return; }
      if (b = t.closest('[data-ct-kind]')) { readForm(); S.form.kind = b.dataset.ctKind; H.render(); return; }
      if (t.closest('[data-ct-addopt]')) { ev.preventDefault(); readForm(); S.form.opts.push(''); H.render(); return; }
      if (t.closest('[data-ct-addtier]')) { ev.preventDefault(); readForm(); S.form.tiers.push(''); H.render(); return; }
      if (b = t.closest('[data-ct-rmtier]')) { ev.preventDefault(); readForm(); S.form.tiers.splice(+b.dataset.ctRmtier, 1); H.render(); return; }
      if (b = t.closest('[data-ct-rmopt]')) { ev.preventDefault(); readForm(); S.form.opts.splice(+b.dataset.ctRmopt, 1); H.render(); return; }
      if (t.closest('[data-ct-keep]')) { ev.preventDefault(); S.pending = null; H.render(); return; }
      if ((b = t.closest('[data-ct-vote]')) && S.poll && S.poll.my_vote != null && +b.dataset.ctVote !== S.poll.my_vote && S.pending !== +b.dataset.ctVote) { ev.preventDefault(); S.pending = +b.dataset.ctVote; H.render(); return; }
      if ((b = t.closest('[data-ct-vote]')) && S.poll && +b.dataset.ctVote === S.poll.my_vote) { ev.preventDefault(); S.pending = null; H.render(); return; }
      if ((b = t.closest('[data-ct-vote]')) || t.closest('[data-ct-confirm]')) { ev.preventDefault(); if (S.busy) return; S.busy = true; S.msg = '';
        const idx = b ? +b.dataset.ctVote : S.pending; const changed = S.poll && S.poll.my_vote != null; S.pending = null; S.otherOpen = null;
        try { S.poll = await H.rpc('ct_vote', { p_short: S.short, p_idx: idx }); if (changed) S.msg = 'Vote changed. Your earlier vote stays on the record.'; DASH = null; S.person.clear(); S.cut = null; S.dim = ''; loadResp(); } catch (x) { S.msg = errText(x.message); }
        S.busy = false; H.render(); return; }
      const refocus = q => { const x = el.querySelector(q); if (x && !x.disabled) x.focus({ preventScroll: true }); };
      if (b = t.closest('[data-ct-tick]')) { ev.preventDefault(); const i = +b.dataset.ctTick, d = draft(S.poll), on = d.includes(i);
        S.draft = on ? d.filter(x => x !== i) : [...d, i].sort((x, y) => x - y); S.msg = ''; H.render();
        refocus(!on && S.poll.options.some(o => o.idx === i && o.other) ? '#ct-moth' : `[data-ct-tick="${i}"]`); return; }
      if (b = t.closest('[data-ct-mv]')) { ev.preventDefault(); const i = +b.dataset.i, a = b.dataset.ctMv, d = [...draft(S.poll)], at = d.indexOf(i); S.msg = '';
        if (a === 'in') { if (at < 0) d.push(i); const l = S.poll.options.filter(o => !d.includes(o.idx)); if (l.length === 1) d.push(l[0].idx); }
        else if (a === 'out') d.splice(at, 1);
        else { const to = at + (a === 'up' ? -1 : 1); if (to >= 0 && to < d.length) [d[at], d[to]] = [d[to], d[at]]; }
        S.draft = d; H.render(); refocus(a === 'in' ? '[data-ct-mv="in"]' : `[data-ct-mv="${a}"][data-i="${i}"]`); return; }
      if (b = t.closest('[data-ct-tsel]')) { ev.preventDefault(); S.sel = +b.dataset.ctTsel; H.render(); refocus(`[data-ct-tsel="${S.sel}"]`); return; }
      if ((b = t.closest('[data-ct-tput]')) && S.poll) { if (b.dataset.tray) return; ev.preventDefault(); const k = +b.dataset.ctTput, d = tdraft(S.poll), cur = S.poll.options.find(o => o.idx === S.sel) || S.poll.options.find(o => !d[o.idx]);
        if (cur) tierPut(cur.idx, k); if (t.closest('button')) refocus(`button[data-ct-tput="${k}"]`); return; }
      if (b = t.closest('[data-ct-tview]')) { ev.preventDefault(); S.tview = b.dataset.ctTview; H.render(); refocus(`[data-ct-tview="${S.tview}"]`); return; }
      if (t.closest('[data-ct-spread]')) { ev.preventDefault(); S.spread = !S.spread; H.render(); refocus('[data-ct-spread]'); return; }
      if (t.closest('[data-ct-tcast]')) { ev.preventDefault(); if (S.busy) return; S.busy = true; S.msg = ''; const d = tdraft(S.poll), k = Object.keys(d).map(Number), changed = !!S.poll.my_picks;
        try { S.poll = await H.rpc('ct_tier_vote', { p_short: S.short, p_picks: k, p_tiers: k.map(i => d[i]) }); S.draft = null; S.sel = null; S.reRank = false; S.tview = 'all';
          if (changed) S.msg = 'Tiers changed. Your earlier ones stay on the record.'; S.lists = {}; DASH = null; S.person.clear(); S.cut = null; S.dim = ''; loadResp(); loadTakes(); }
        catch (x) { S.msg = errText(x.message); }
        S.busy = false; H.render(); return; }
      if (t.closest('[data-ct-rerank]')) { ev.preventDefault(); S.reRank = true; S.draft = null; S.msg = ''; H.render(); return; }
      if (t.closest('[data-ct-undraft]')) { ev.preventDefault(); S.draft = null; S.sel = null; S.draftOther = null; S.reRank = false; S.msg = ''; H.render(); return; }
      if (t.closest('[data-ct-cast]')) { ev.preventDefault(); if (S.busy) return; S.busy = true; S.msg = ''; const p = S.poll, changed = !!p.my_picks, d = draft(p);
        const oth = p.options.some(o => o.other && d.includes(o.idx)) ? (S.draftOther != null ? S.draftOther : p.my_other || '') : null;
        try { S.poll = await H.rpc('ct_ballot', { p_short: S.short, p_picks: d, p_other: oth }); S.draft = null; S.draftOther = null; S.reRank = false;
          if (changed) S.msg = `${p.kind === 'rank' ? 'Ranking' : 'Vote'} changed. Your earlier one stays on the record.`; S.lists = {}; DASH = null; S.person.clear(); S.cut = null; S.dim = ''; loadResp(); loadTakes();
          if (S.poll.can.edit && S.poll.options.some(o => o.other)) H.rpc('ct_others', { p_short: S.short }).then(r => { S.others = r; H.render(); }).catch(() => {}); }
        catch (x) { S.msg = errText(x.message); }
        S.busy = false; H.render(); return; }
      if (b = t.closest('[data-ct-ropt]')) { ev.preventDefault(); S.respOpt = b.dataset.ctRopt === '' ? null : +b.dataset.ctRopt; S.respAll = false; loadResp(); return; }
      if (b = t.closest('[data-ct-rgroup]')) { ev.preventDefault(); const v = b.dataset.ctRgroup;
        S.respGroup = v ? { dim: S.dim, val: v, label: b.dataset.ctRlabel || v } : null; S.respAll = false; loadResp();
        const w = el.querySelector('.ct-resp, .ct-sec h3'); if (w && v) w.scrollIntoView({ behavior: 'smooth', block: 'start' }); return; }
      if (t.closest('[data-ct-rall]')) { ev.preventDefault(); S.respAll = true; loadResp(); return; }
      if (b = t.closest('[data-ct-dim]')) { ev.preventDefault(); loadCut(b.dataset.ctDim); return; }
      if (b = t.closest('[data-ct-mod]')) { ev.preventDefault(); const a = b.dataset.ctMod; let idx = null;
        if (a === 'resolve') { const s = document.getElementById('ct-right'); idx = s && s.value !== '' ? +s.value : null; }
        if (a === 'hide' && !confirmLike()) return;
        try { S.poll = await H.rpc('ct_moderate', { p_short: S.short, p_action: a, p_idx: idx }); S.msg = a === 'resolve' ? (idx == null ? 'Reopened.' : 'Right answer saved; the poll is closed.') : 'Saved.'; S.lists = {}; DASH = null; } catch (x) { S.msg = errText(x.message); }
        H.render(); return; }
      if ((b = t.closest('[data-ct-assign]')) || (b = t.closest('[data-ct-unassign]'))) { ev.preventDefault(); let ref, on = !b.dataset.ctUnassign;
        if (on) { const v = (document.getElementById('ct-page').value || '').trim().toLowerCase();
          const hit = v && H.pageOptions().find(r => r.label.toLowerCase() === v);
          if (!hit) { S.msg = 'Pick a page from the list.'; H.render(); return; } ref = hit.ref; }
        else ref = b.dataset.ctUnassign;
        try { S.poll = await H.rpc('ct_assign', { p_short: S.short, p_ref: ref, p_on: on }); S.msg = on ? 'Added: the poll shows on that page too.' : 'Taken off that page.'; S.person.clear(); } catch (x) { S.msg = errText(x.message); }
        H.render(); return; }
      if (t.closest('[data-ct-withdraw]')) { ev.preventDefault();
        try { S.poll = await H.rpc('ct_moderate', { p_short: S.short, p_action: 'withdraw', p_idx: null }); S.msg = 'Your poll is withdrawn: only you and the editors can see it now.'; } catch (x) { S.msg = errText(x.message); }
        H.render(); return; }
      if (b = t.closest('[data-ct-embed]')) { ev.preventDefault();
        try { S.poll = await H.rpc('ct_embed_set', { p_short: S.short, p_on: b.dataset.ctEmbed === 'on' }); S.embStats = []; S.msg = b.dataset.ctEmbed === 'on' ? 'Embedding is on. Copy the code below.' : 'Embedding is off: the poll no longer shows on other websites.'; } catch (x) { S.msg = errText(x.message); }
        H.render(); return; }
      if (t.closest('[data-ct-embcopy]')) { ev.preventDefault(); const ta = document.getElementById('ct-embcode'); try { await navigator.clipboard.writeText(ta.value); S.msg = 'Embed code copied.'; } catch (x) { ta.select(); S.msg = 'Select the code and copy it.'; } H.render(); return; }
      /* D, 13 Dec 2026: duplicate a poll (e.g. Who will win season 7 → the Hong Kong round) with the same answers */
      if (t.closest('[data-ct-dup]') && S.poll) { ev.preventDefault(); const p = S.poll, sc = p.kind === 'scale';
        S.form = { kind: p.kind, tiers: [...(p.tiers || TIERS)], lim: p.max_picks || '', q: p.question, note: p.note || '', ans: !!p.has_answer, opts: sc ? ['', ''] : p.options.filter(o => !o.other).map(o => o.label), other: p.options.some(o => o.other),
                   max: sc ? p.options.length : 10, low: p.low_label || '', high: p.high_label || '', as: '' };
        S.msg = ''; H.go('polls-new'); setTimeout(() => { const q = document.getElementById('ct-q'); if (q) { q.focus(); q.select(); } }, 50); return; }
      if (b = t.closest('[data-ct-other]')) { ev.preventDefault(); S.otherOpen = +b.dataset.ctOther; S.pending = null; H.render(); const i = document.getElementById('ct-othtext'); if (i) i.focus(); return; }
      if (t.closest('[data-ct-othercancel]')) { ev.preventDefault(); S.otherOpen = null; H.render(); return; }
      if (b = t.closest('[data-ct-othergo]')) { ev.preventDefault(); if (S.busy) return; S.busy = true; const changed = S.poll.my_vote != null && S.poll.my_vote !== +b.dataset.ctOthergo;
        try { S.poll = await H.rpc('ct_vote', { p_short: S.short, p_idx: +b.dataset.ctOthergo, p_other: (document.getElementById('ct-othtext') || {}).value || '' }); S.otherOpen = null; S.msg = changed ? 'Vote changed. Your earlier vote stays on the record.' : ''; DASH = null; S.person.clear(); S.cut = null; S.dim = ''; loadResp(); loadTakes(); }
        catch (x) { S.msg = errText(x.message); }
        S.busy = false; H.render(); return; }
      if (b = t.closest('[data-ct-promote]')) { ev.preventDefault();
        try { S.poll = await H.rpc('ct_edit_option', { p_short: S.short, p_action: 'promote', p_label: b.dataset.ctPromote }); S.msg = `“${b.dataset.ctPromote}” is now an answer, with everyone who wrote it.`; S.others = await H.rpc('ct_others', { p_short: S.short }); loadResp(); loadTakes(); }
        catch (x) { S.msg = errText(x.message); }
        H.render(); return; }
      if (t.closest('[data-ct-takego]') || t.closest('[data-ct-takedel]')) { ev.preventDefault(); const del = !!t.closest('[data-ct-takedel]');
        try { S.poll = await H.rpc('ct_take_set', { p_short: S.short, p_text: del ? '' : (document.getElementById('ct-take') || {}).value || '' }); S.msg = del ? 'Your take is deleted.' : 'Your take is up.'; loadTakes(); }
        catch (x) { S.msg = errText(x.message); }
        H.render(); return; }
      if ((b = t.closest('[data-ct-like]')) || (b = t.closest('[data-ct-treport]')) || (b = t.closest('[data-ct-thide]'))) { ev.preventDefault();
        const id = b.dataset.ctLike || b.dataset.ctTreport || b.dataset.ctThide;
        const act = b.dataset.ctLike ? (b.classList.contains('on') ? 'unlike' : 'like') : b.dataset.ctTreport ? 'report' : b.dataset.on;
        try { await H.rpc('ct_take_act', { p_take: id, p_action: act }); if (act === 'report') S.msg = 'Thanks. A take hides itself once a few people report it, and the editors can look at it.'; loadTakes(); }
        catch (x) { S.msg = errText(x.message); H.render(); }
        return; }
      if (t.closest('[data-ct-takemore]')) { ev.preventDefault(); S.takesN = (S.takesN || 10) + 20; loadTakes(); return; }
      if (b = t.closest('[data-ce-takes]')) { ev.preventDefault();
        try { S.poll = await H.rpc('ct_takes_set', { p_short: S.short, p_on: b.dataset.ceTakes === 'on' }); S.msg = S.poll.takes_off ? 'Takes are off for this poll.' : 'Takes are on.'; loadTakes(true); } catch (x) { S.msg = errText(x.message); }
        H.render(); return; }
      if (b = t.closest('[data-ce-multi]')) { ev.preventDefault(); const on = b.dataset.ceMulti === 'on', lim = +(document.getElementById('ce-lim') || {}).value || null;
        try { S.poll = await H.rpc('ct_multi_set', { p_short: S.short, p_on: on, p_max: on ? lim : null }); S.draft = null; S.lists = {}; DASH = null; S.msg = on ? `People can pick ${lim ? 'up to ' + lim : 'as many answers as they like'}.` : 'People pick one answer again.'; } catch (x) { S.msg = errText(x.message); }
        H.render(); return; }
      if (t.closest('[data-ce-tiers]')) { ev.preventDefault(); const l = [...el.querySelectorAll('[data-ce-tier]')].map(x => x.value.trim());
        try { S.poll = await H.rpc('ct_tiers_set', { p_short: S.short, p_tiers: S.poll.total ? l : l.filter(Boolean) }); S.draft = null; S.lists = {}; DASH = null; S.msg = 'Tiers saved.'; } catch (x) { S.msg = errText(x.message); }
        H.render(); return; }
      if (t.closest('[data-ce-addother]')) { ev.preventDefault();
        try { S.poll = await H.rpc('ct_edit_option', { p_short: S.short, p_action: 'add_other' }); S.msg = 'Other added.'; } catch (x) { S.msg = errText(x.message); }
        H.render(); return; }
      if (t.closest('[data-ct-editon]')) { ev.preventDefault(); S.editing = true; S.rmIdx = null; S.msg = ''; H.render(); window.scrollTo(0, 0); return; }
      if (t.closest('[data-ce-done]')) { ev.preventDefault(); S.editing = false; S.rmIdx = null; S.msg = ''; S.person.clear(); H.render(); return; }
      if (b = t.closest('[data-ce-rmask]')) { ev.preventDefault(); S.rmIdx = +b.dataset.ceRmask; H.render(); return; }
      if (t.closest('[data-ce-rmcancel]')) { ev.preventDefault(); S.rmIdx = null; H.render(); return; }
      if ((b = t.closest('[data-ce-save]')) || (b = t.closest('[data-ce-rename]')) || (b = t.closest('[data-ce-remove]')) || (b = t.closest('[data-ce-add]'))) { ev.preventDefault();
        const v = id => { const x = document.getElementById(id); return x ? x.value.trim() : ''; };
        const refOf = l => { const r = H.refOptions().find(o => o.label.toLowerCase() === l.toLowerCase()); return r ? r.ref : null; };
        try {
          if (b.dataset.ceSave) S.poll = await H.rpc('ct_edit_poll', { p_short: S.short, p_question: v('ce-q'), p_note: v('ce-note'), p_low: v('ce-low'), p_high: v('ce-high') }), S.msg = 'Saved.';
          else if (b.dataset.ceRename != null) { const i = +b.dataset.ceRename, l = (el.querySelector(`[data-ce-label="${i}"]`).value || '').trim();
            S.poll = await H.rpc('ct_edit_option', { p_short: S.short, p_action: 'rename', p_idx: i, p_label: l, p_ref: refOf(l) }); S.msg = 'Answer saved.'; }
          else if (b.dataset.ceRemove != null) { S.poll = await H.rpc('ct_edit_option', { p_short: S.short, p_action: 'remove', p_idx: +b.dataset.ceRemove }); S.rmIdx = null; S.msg = 'Answer removed.'; }
          else { const l = v('ce-add'); if (!l) { S.msg = 'Type the answer to add.'; H.render(); return; }
            S.poll = await H.rpc('ct_edit_option', { p_short: S.short, p_action: 'add', p_label: l, p_ref: refOf(l) }); S.msg = 'Answer added.'; }
        } catch (x) { S.msg = errText(x.message); }
        H.render(); return; }
      if (t.closest('[data-ct-qr]')) { ev.preventDefault(); S.qrOpen = !S.qrOpen; H.render(); return; }
      if (b = t.closest('[data-ct-qrdl]')) { ev.preventDefault(); qrDownload(b.dataset.ctQrdl); return; }
      if (t.closest('[data-ct-copy]')) { ev.preventDefault(); try { await navigator.clipboard.writeText(H.shareUrl(S.short)); S.msg = 'Link copied.'; } catch (x) { S.msg = H.shareUrl(S.short); } H.render(); return; }
      if (t.closest('[data-ct-report]')) { ev.preventDefault(); H.report(S.short); return; }
    });
    el.addEventListener('submit', async ev => {
      const f = ev.target.closest('[data-ct-form]'); if (!f) return; ev.preventDefault(); ev.stopImmediatePropagation(); if (S.busy) return;
      readForm(); const refs = new Map(H.refOptions().map(r => [r.label.toLowerCase(), r.ref]));
      const sc = S.form.kind === 'scale';
      const opts = sc ? [] : S.form.opts.map(s => s.trim()).filter(Boolean).map(s => { const r = refs.get(s.toLowerCase()); return r ? { ref: r } : { label: s }; });
      if (S.form.q.trim().length < 5) { S.msg = 'The question needs 5 to 200 characters.'; return H.render(); }
      if (!sc && opts.length < 2) { S.msg = 'A poll needs at least 2 options.'; return H.render(); }
      const ti = S.form.kind === 'tier', tn = S.form.tiers.map(x => x.trim()).filter(Boolean);
      if (ti && (tn.length < 2 || new Set(tn.map(x => x.toLowerCase())).size < tn.length)) { S.msg = 'Use 2 to 7 tiers, each with a different name.'; return H.render(); }
      S.busy = true; S.msg = ''; H.render();
      try { const sh = ti ? await H.rpc('ct_create_tier', { p_question: S.form.q.trim(), p_note: S.form.note.trim(), p_options: opts, p_tiers: tn, p_as: S.form.as || null }) : await H.rpc('ct_create', { p_question: S.form.q.trim(), p_note: S.form.note.trim(), p_options: opts, p_has_answer: S.form.kind === 'choice' && !!S.form.ans,
          p_kind: S.form.kind, p_scale_max: sc ? S.form.max : null, p_low: sc ? S.form.low.trim() : '', p_high: sc ? S.form.high.trim() : '', p_as: S.form.as || null, p_other: (S.form.kind === 'choice' || S.form.kind === 'multi') && !!S.form.other, p_max_picks: S.form.kind === 'multi' && S.form.lim ? +S.form.lim : null });
        S.busy = false; S.form = null; S.lists = {}; DASH = null; S.person.clear(); H.go('poll=' + sh); }
      catch (x) { S.busy = false; S.msg = errText(x.message); H.render(); }
    }, true);
  }
  document.addEventListener('change', ev => { if (ev.target.id === 'ct-max' && S.form) { readForm(); H.render(); } });
  function confirmLike() { return true; } /* moderation is reversible (Show again), so no browser dialog */

  /* ---------- on profiles ---------- */
  /* opts.page: an organisation, event… page rather than a person: the list is headed just Polls (D, 13 Dec 2026) */
  function personBlock(link, opts) {
    if (!H || !link) return '';
    /* fetched again when older than a minute or when it failed (e.g. on first load before sign-in is ready), so a poll
       just posted or put on a page shows without a reload */
    const c = S.person.get(link), now = Date.now();
    const tries = c && c.st === 'failed' ? c.n || 1 : 0;
    if (!c || (c.st !== 'loading' && ((c.st === 'failed' && tries < 3 && now - c.at > 2500) || (c.st === 'ok' && now - c.at > 60000)))) {
      S.person.set(link, { st: 'loading', at: now, r: c && c.r, n: tries });
      H.rpc('ct_person', { p_person: link }).then(r => { S.person.set(link, { st: 'ok', at: Date.now(), r }); H.render(); })
        .catch(() => { S.person.set(link, { st: 'failed', at: Date.now(), r: c && c.r, n: tries + 1 }); if (tries < 2) setTimeout(H.render, 3000); });
    }
    const r = (S.person.get(link) || {}).r; if (!r || typeof r !== 'object') return '';
    const made = r.made || [], votes = r.votes || [];
    if (!made.length && !votes.length) return '';
    return `<section class="ct-person">${made.length ? `<h3>${opts && opts.page ? 'Polls' : 'Polls made'} <span class="cnt">${made.length}</span></h3><ul class="ct-plist">${made.map(m => `<li><button type="button" class="linky" data-ct-go="${e(m.short)}">${e(m.question)}</button></li>`).join('')}</ul>` : ''}
      ${votes.length ? `<h3>How they voted <span class="cnt">${votes.length}</span></h3><ul class="ct-plist">${votes.slice(0, 10).map(v => `<li><button type="button" class="linky" data-ct-go="${e(v.short)}">${e(v.question)}</button> <span class="ct-arrow">→</span> ${e(v.answer)}${v.of ? '/' + v.of : ''}${v.right === true ? ' <span class="ct-tag ct-done">Called it</span>' : v.right === false ? ' <span class="ct-tag">Missed</span>' : ''}</li>`).join('')}</ul>` : ''}</section>`;
  }
  /* on the host's dashboard: featured polls (marked when you haven't voted), your polls and your latest votes */
  let DASH = null;
  /* part: 'featured' or 'mine' (your polls and votes); both when left out */
  function dashBlock(link, part) {
    if (!H) return '';
    if (DASH === null || (DASH.link === '' && link)) { DASH = 'loading';
      Promise.all([H.rpc('ct_list', { p_kind: 'featured', p_limit: 3 }), H.signedIn() ? H.rpc('ct_list', { p_kind: 'mine', p_limit: 5 }) : Promise.resolve([]), link ? H.rpc('ct_person', { p_person: link }) : Promise.resolve(null)])
        .then(([f, m, pr]) => { DASH = { link: link || '', featured: f || [], mine: m || [], votes: (pr && pr.votes) || [] }; H.render(); })
        .catch(() => { DASH = 'failed'; H.render(); }); }
    const d = DASH; let body;
    if (d === 'loading') body = '<p class="ct-note">Loading…</p>';
    else if (d === 'failed') body = '<p class="ct-note">Couldn’t be loaded just now.</p>';
    else {
      if (part === 'featured' && !d.featured.length) return '';
      const fe = part === 'mine' ? [] : d.featured, mi = part === 'featured' ? [] : d.mine, vo = part === 'featured' ? [] : d.votes;
      const row = (p, sub) => `<li class="ct-drow"><div class="ct-dtxt"><button type="button" class="ct-dq" data-ct-go="${e(p.short)}">${e(p.question)}</button>${sub ? `<div class="ct-dsub">${sub}</div>` : ''}</div><button type="button" class="ct-minib" data-ct-go="${e(p.short)}" aria-label="Open the poll">${mini(p)}</button></li>`;
      const vrow = v => `<li class="ct-drow ct-dvote"><div class="ct-dtxt"><button type="button" class="ct-dq" data-ct-go="${e(v.short)}">${e(v.question)}</button><div class="ct-dsub">You: <strong>${e(v.answer)}${v.of ? '/' + v.of : ''}</strong>${v.right === true ? ' <span class="ct-tag ct-done">Called it</span>' : v.right === false ? ' <span class="ct-tag">Missed</span>' : ''}</div></div></li>`;
      body = `${fe.length ? `${part ? '' : '<h4 class="ct-sub">Featured</h4>'}<ul class="ct-dlist">${fe.map(x => row(x, x.voted ? '<span class="ct-tag">Voted</span>' : '<span class="ct-tag ct-done">Vote now</span>')).join('')}</ul>` : ''}
      ${mi.length ? `<h4 class="ct-sub">Your polls</h4><ul class="ct-dlist">${mi.map(x => row(x, `${x.total != null ? `${x.total} vote${x.total === 1 ? '' : 's'}` : ''}${x.resolved ? ' · Closed' : ''}`)).join('')}</ul>` : ''}
      ${vo.length ? `<h4 class="ct-sub">Your latest votes</h4><ul class="ct-dlist">${vo.slice(0, 3).map(vrow).join('')}</ul>` : ''}
      ${!fe.length && !mi.length && !vo.length ? '<p class="ct-note">Ask the yacht racing world anything, or vote in other people’s polls. Every vote is public.</p>' : ''}`;
    }
    return body;
  }
  function dashReset() { DASH = null; }
  function forget(link) { if (link) S.person.delete(link); else S.person.clear(); }

  /* links to polls from anywhere on the host page (profiles) */
  document.addEventListener('click', ev => { const b = ev.target.closest('[data-ct-go]'); if (!b || !H) return; ev.preventDefault(); H.go('poll=' + b.dataset.ctGo); });

  window.Crosstabs = { init, route, hash, render, personBlock, forget, dashBlock, dashReset, active: v => S.view === v };
})();
