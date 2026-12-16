-- Crosstabs (D, 16 Dec 2026): two new kinds of poll.
--   'multi'  pick any: "allow more than one answer", e.g. What is the primary way you watch sailing? An optional limit
--            (polls.max_picks, "up to 3"). Other works as on pick-one polls. Percentages are of voters, so add up to over 100.
--   'rank'   put every answer in order, e.g. Rank these sailing venues from 1 to 10. The result is each answer's average
--            position (lower is better) and how many people put it first. No Other answer.
-- Neither has a right answer (like scores), so they don't close or count towards the leaderboard.
--
-- A vote stays one row per person per poll. votes.picks holds everything they chose: one answer for pick-one and scores,
-- the ticked answers (in answer order) for pick any, every answer in their order for a ranking. votes.idx is always
-- picks[1], so a ranking's idx is the person's first place. vote_history works the same way.
-- A pick-one poll without a right answer can be switched to pick any afterwards (ct_multi_set); votes are kept.

-- ---------- tables ----------
alter table crosstabs.polls drop constraint if exists polls_kind_check;
alter table crosstabs.polls add constraint polls_kind_check check (kind in ('choice', 'multi', 'scale', 'rank'));
alter table crosstabs.polls add column if not exists max_picks smallint check (max_picks >= 2);   -- multi: at most this many; null = no limit

alter table crosstabs.votes add column if not exists picks smallint[];
update crosstabs.votes set picks = array[idx] where picks is null;
alter table crosstabs.votes alter column picks set not null;
alter table crosstabs.votes add constraint votes_picks_check check (cardinality(picks) >= 1 and picks[1] = idx);
alter table crosstabs.vote_history add column if not exists picks smallint[];
update crosstabs.vote_history set picks = array[idx] where picks is null;
alter table crosstabs.vote_history alter column picks set not null;
alter table crosstabs.vote_history add constraint vote_history_picks_check check (cardinality(picks) >= 1 and picks[1] = idx);

-- ---------- helpers ----------
create or replace function crosstabs.sorted(a smallint[]) returns smallint[]
language sql immutable set search_path to '' as $$ select array_agg(x order by x) from unnest(a) x $$;

-- each answer's result: n = voters who chose it, first = who put it first, pos = the sum of its positions (rankings)
create or replace function crosstabs.tally(p_poll uuid) returns table (idx smallint, n bigint, first bigint, pos bigint)
language sql stable security definer set search_path to '' as $$
  select o.idx, count(v.user_id), count(*) filter (where v.picks[1] = o.idx), coalesce(sum(array_position(v.picks, o.idx)), 0)
    from crosstabs.options o left join crosstabs.votes v on v.poll_id = o.poll_id and o.idx = any(v.picks)
   where o.poll_id = p_poll group by o.idx
$$;
create or replace function crosstabs.tally_json(p_poll uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_agg(jsonb_build_object('idx', t.idx, 'n', t.n, 'first', t.first, 'pos', t.pos) order by t.idx) from crosstabs.tally(p_poll) t $$;
-- in answer order: votes per answer, and (rankings) average positions
create or replace function crosstabs.tally_n(p_poll uuid) returns jsonb
language sql stable security definer set search_path to '' as $$ select jsonb_agg(t.n order by t.idx) from crosstabs.tally(p_poll) t $$;
create or replace function crosstabs.tally_avg(p_poll uuid) returns jsonb
language sql stable security definer set search_path to '' as $$ select jsonb_agg(round(t.pos::numeric / nullif(t.n, 0), 2) order by t.idx) from crosstabs.tally(p_poll) t $$;

-- the same, cut by one kind of group (n = voters in the group)
create or replace function crosstabs.cut(p_poll uuid, p_dim text) returns table (val text, label text, n bigint, counts jsonb)
language sql stable security definer set search_path to '' as $$
  with g as (select v.picks, gr.val, gr.label from crosstabs.votes v cross join lateral crosstabs_host.groups(v.user_id) gr
              where v.poll_id = p_poll and gr.dim = p_dim),
       t as (select g.val, min(g.label) label, count(*) n from g group by g.val)
  select t.val, t.label, t.n,
         (select jsonb_agg(jsonb_build_object('idx', o.idx, 'n', c.n, 'first', c.f, 'pos', c.s) order by o.idx)
            from crosstabs.options o
            cross join lateral (select count(*) n, count(*) filter (where g.picks[1] = o.idx) f, coalesce(sum(array_position(g.picks, o.idx)), 0) s
                                  from g where g.val = t.val and o.idx = any(g.picks)) c
           where o.poll_id = p_poll)
    from t
$$;

-- a vote in words: "YouTube, Streaming service", or for a ranking its top 3: "1. Sydney, 2. Cowes, 3. Auckland…"
create or replace function crosstabs.ballot_text(p_poll uuid, p_kind text, p_picks smallint[]) returns text
language sql stable security definer set search_path to '' as $$
  select string_agg(case when p_kind = 'rank' then u.ord || '. ' else '' end || o.label, ', ' order by u.ord)
         || case when p_kind = 'rank' and cardinality(p_picks) > 3 then '…' else '' end
    from unnest(p_picks) with ordinality u(idx, ord) join crosstabs.options o on o.poll_id = p_poll and o.idx = u.idx
   where p_kind <> 'rank' or u.ord <= 3
$$;

-- keep Other last: move it after the highest answer (its votes, history and right answer go with it)
create or replace function crosstabs.other_last(p_poll uuid) returns void
language plpgsql security definer set search_path to '' as $$
declare o smallint; m smallint;
begin
  select idx into o from crosstabs.options where poll_id = p_poll and is_other;
  if o is null then return; end if;
  select max(idx) into m from crosstabs.options where poll_id = p_poll;
  if o = m then return; end if;
  m := m + 1;
  if m > 49 then raise exception 'ct_options' using errcode = 'P0001'; end if;
  update crosstabs.options set idx = m where poll_id = p_poll and idx = o;
  update crosstabs.votes v set picks = s.p, idx = s.p[1]
    from (select user_id, crosstabs.sorted(array_replace(picks, o, m)) p from crosstabs.votes where poll_id = p_poll and o = any(picks)) s
   where v.poll_id = p_poll and v.user_id = s.user_id;
  update crosstabs.vote_history set picks = crosstabs.sorted(array_replace(picks, o, m)), idx = (crosstabs.sorted(array_replace(picks, o, m)))[1]
   where poll_id = p_poll and o = any(picks);
  update crosstabs.polls set correct = m where id = p_poll and correct = o;
end $$;

-- an answer typed as "Other" becomes the real Other, except on a ranking (which can't have one: it stays a plain answer)
create or replace function crosstabs.options_other_typed() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  if not new.is_other and new.ref is null and lower(btrim(new.label)) in ('other', 'other…', 'other...', 'others', 'something else')
     and (select kind from crosstabs.polls where id = new.poll_id) in ('choice', 'multi') then
    if exists (select 1 from crosstabs.options where poll_id = new.poll_id and is_other) then raise exception 'ct_duplicate' using errcode = 'P0001'; end if;
    new.is_other := true; new.label := 'Other';
  end if;
  return new;
end $$;

-- ---------- the poll as the caller sees it (adds max_picks, my_picks, picks in my_history) ----------
create or replace function crosstabs.poll_json(p crosstabs.polls, me uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object(
    'short', p.short, 'question', p.question, 'note', p.note, 'has_answer', p.has_answer,
    'kind', p.kind, 'max_picks', p.max_picks, 'low_label', p.low_label, 'high_label', p.high_label,
    'correct', p.correct, 'resolved_at', p.resolved_at, 'featured', p.featured_at is not null, 'hidden', p.hidden,
    'created_at', p.created_at, 'edited_at', p.edited_at, 'author', crosstabs.author_json(p), 'as_ref', p.as_ref, 'embed_on', p.embed_on,
    'pages', coalesce((select jsonb_agg(crosstabs_host.page(pp.ref) || jsonb_build_object('ref', pp.ref) order by pp.added_at)
                         from crosstabs.poll_pages pp where pp.poll_id = p.id), '[]'),
    'posted_by', case when p.as_ref is not null and p.author is not null and (crosstabs_host.is_moderator(me) or crosstabs.can_manage(p, me)) then crosstabs_host.person(p.author) end,
    'options', (select jsonb_agg(jsonb_build_object('idx', o.idx, 'label', o.label, 'ref', o.ref, 'other', o.is_other) order by o.idx) from crosstabs.options o where o.poll_id = p.id),
    'total', case when crosstabs.totals_ok(me) then (select count(*) from crosstabs.votes v where v.poll_id = p.id) end,
    'counts', case when crosstabs.totals_ok(me) then crosstabs.tally_json(p.id) end,
    'my_vote', (select v.idx from crosstabs.votes v where v.poll_id = p.id and v.user_id = me),
    'my_picks', (select to_jsonb(v.picks) from crosstabs.votes v where v.poll_id = p.id and v.user_id = me),
    'my_other', (select x.text from crosstabs.other_text x where x.poll_id = p.id and x.user_id = me),
    'my_history', (select jsonb_agg(jsonb_build_object('idx', h.idx, 'picks', h.picks, 'at', h.at) order by h.at) from crosstabs.vote_history h where h.poll_id = p.id and h.user_id = me),
    'called', case when p.correct is not null and crosstabs_host.can_see_results(me) then (select count(*) from crosstabs.votes v where v.poll_id = p.id and v.idx = p.correct) end,
    'takes_off', p.takes_off,
    'takes_n', (select count(*) from crosstabs.takes t join crosstabs.votes v on v.poll_id = t.poll_id and v.user_id = t.user_id
                 where t.poll_id = p.id and crosstabs.take_visible(t, me)),
    'my_take', (select t.text from crosstabs.takes t where t.poll_id = p.id and t.user_id = me),
    'can', jsonb_build_object('vote', crosstabs_host.can_vote(me) and p.correct is null and not p.hidden,
                              'results', crosstabs_host.can_see_results(me), 'crosstab', crosstabs_host.can_crosstab(me),
                              'moderate', crosstabs_host.is_moderator(me), 'own', crosstabs.can_manage(p, me),
                              'edit', crosstabs.can_edit(p, me),
                              'take', crosstabs_host.can_take(me) and not p.takes_off and not p.hidden,
                              'embed', crosstabs_host.can_embed(me) and not p.hidden,
                              'embed_off', crosstabs_host.is_moderator(me),
                              'embed_stats', crosstabs.can_manage(p, me) or crosstabs_host.is_moderator(me)))
$$;

-- ---------- voting: one function for every kind ----------
create or replace function crosstabs.cast_vote(p_short text, p_picks int[], p_other text, me uuid) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare p crosstabs.polls; pk smallint[] := p_picks::smallint[]; cur smallint[]; k int := coalesce(cardinality(p_picks), 0); w text := btrim(coalesce(p_other, ''));
begin
  if not crosstabs_host.can_vote(me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  select * into p from crosstabs.polls where short = lower(btrim(p_short)) and not hidden for share;
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if p.correct is not null then raise exception 'ct_closed' using errcode = 'P0001'; end if;
  -- every pick is an answer of this poll, and none is there twice
  if k < 1 or (select count(*) from crosstabs.options o where o.poll_id = p.id and o.idx = any(pk)) <> k then raise exception 'ct_option' using errcode = 'P0001'; end if;
  if p.kind in ('choice', 'scale') and k <> 1 then raise exception 'ct_option' using errcode = 'P0001'; end if;
  if p.kind = 'multi' then
    if k > p.max_picks then raise exception 'ct_pick_limit' using errcode = 'P0001'; end if;
    pk := crosstabs.sorted(pk);
  elsif p.kind = 'rank' and k <> (select count(*) from crosstabs.options o where o.poll_id = p.id) then
    raise exception 'ct_need_all' using errcode = 'P0001';
  end if;
  if exists (select 1 from crosstabs.options o where o.poll_id = p.id and o.is_other and o.idx = any(pk)) then
    if char_length(w) < 2 or char_length(w) > 40 then raise exception 'ct_other' using errcode = 'P0001'; end if;
    if not crosstabs_host.text_ok(w) then raise exception 'ct_text' using errcode = 'P0001'; end if;
    insert into crosstabs.other_text (poll_id, user_id, text) values (p.id, me, w)
    on conflict (poll_id, user_id) do update set text = excluded.text, at = now();
  else
    delete from crosstabs.other_text where poll_id = p.id and user_id = me;
  end if;
  select picks into cur from crosstabs.votes where poll_id = p.id and user_id = me;
  if cur is distinct from pk then
    insert into crosstabs.votes (poll_id, user_id, idx, picks) values (p.id, me, pk[1], pk)
    on conflict (poll_id, user_id) do update set idx = excluded.idx, picks = excluded.picks, updated_at = now();
    insert into crosstabs.vote_history (poll_id, user_id, idx, picks) values (p.id, me, pk[1], pk);
  end if;
  return crosstabs.poll_json(p, me);
end $$;

create or replace function public.ct_vote(p_short text, p_idx int, p_other text default null) returns jsonb
language sql security definer set search_path to '' as $$ select crosstabs.cast_vote(p_short, array[p_idx], p_other, (select auth.uid())) $$;
revoke execute on function public.ct_vote(text, int, text) from public, anon;
grant execute on function public.ct_vote(text, int, text) to authenticated;

-- pick any: the ticked answers; a ranking: every answer, first place first
create or replace function public.ct_ballot(p_short text, p_picks int[], p_other text default null) returns jsonb
language sql security definer set search_path to '' as $$ select crosstabs.cast_vote(p_short, p_picks, p_other, (select auth.uid())) $$;
revoke execute on function public.ct_ballot(text, int[], text) from public, anon;
grant execute on function public.ct_ballot(text, int[], text) to authenticated;

-- ---------- creating (adds kinds multi and rank, p_max_picks) ----------
drop function if exists public.ct_create(text, text, jsonb, boolean, text, int, text, text, text, boolean);
create or replace function public.ct_create(p_question text, p_note text, p_options jsonb, p_has_answer boolean default false,
                                            p_kind text default 'choice', p_scale_max int default null, p_low text default '', p_high text default '',
                                            p_as text default null, p_other boolean default false, p_max_picks int default null)
returns text language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); q text := btrim(coalesce(p_question, '')); n text := btrim(coalesce(p_note, ''));
        k text := coalesce(p_kind, 'choice'); lo text := btrim(coalesce(p_low, '')); hi text := btrim(coalesce(p_high, ''));
        pid uuid; sh text; o jsonb; i int := 0; lbl text; rf text; mx int := crosstabs_host.setting('max_options')::int;
        oth boolean := coalesce(p_other, false) and coalesce(p_kind, 'choice') in ('choice', 'multi');
begin
  if not crosstabs_host.can_create(me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  if (select count(*) from crosstabs.polls where author = me and created_at > now() - interval '1 day')
     >= crosstabs_host.setting('create_per_day')::int then raise exception 'ct_too_many' using errcode = 'P0001'; end if;
  if char_length(q) < 5 or char_length(q) > 200 then raise exception 'ct_question' using errcode = 'P0001'; end if;
  if char_length(n) > 500 then raise exception 'ct_note' using errcode = 'P0001'; end if;
  if not crosstabs_host.text_ok(q) or not crosstabs_host.text_ok(n) then raise exception 'ct_text' using errcode = 'P0001'; end if;
  if k not in ('choice', 'multi', 'scale', 'rank') then raise exception 'ct_kind' using errcode = 'P0001'; end if;
  if p_as is not null and not crosstabs_host.can_post_as(me, p_as) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  if k = 'scale' then
    if coalesce(p_scale_max, 0) not in (5, 10) then raise exception 'ct_scale' using errcode = 'P0001'; end if;
    if char_length(lo) > 40 or char_length(hi) > 40 or not crosstabs_host.text_ok(lo) or not crosstabs_host.text_ok(hi) then raise exception 'ct_text' using errcode = 'P0001'; end if;
    sh := crosstabs.new_short();
    insert into crosstabs.polls (short, author, question, note, has_answer, kind, low_label, high_label, as_ref)
    values (sh, me, q, n, false, 'scale', lo, hi, p_as) returning id into pid;
    insert into crosstabs.options (poll_id, idx, label) select pid, g - 1, g::text from generate_series(1, p_scale_max) g;
    return sh;
  end if;
  if jsonb_typeof(p_options) <> 'array' or jsonb_array_length(p_options) < (case when oth then 1 else 2 end)
     or jsonb_array_length(p_options) + (case when oth then 1 else 0 end) > mx then
    raise exception 'ct_options' using errcode = 'P0001'; end if;
  if k = 'multi' and p_max_picks < 2 then raise exception 'ct_pick_limit' using errcode = 'P0001'; end if;
  sh := crosstabs.new_short();
  insert into crosstabs.polls (short, author, question, note, has_answer, as_ref, kind, max_picks)
  values (sh, me, q, n, k = 'choice' and coalesce(p_has_answer, false), p_as, k, case when k = 'multi' then least(p_max_picks, mx) end) returning id into pid;
  for o in select * from jsonb_array_elements(p_options) loop
    lbl := btrim(coalesce(o->>'label', '')); rf := nullif(btrim(coalesce(o->>'ref', '')), '');
    if rf is not null then lbl := coalesce(crosstabs_host.ref_label(rf), ''); if lbl = '' then raise exception 'ct_ref' using errcode = 'P0001'; end if; end if;
    if char_length(lbl) < 1 or char_length(lbl) > 80 then raise exception 'ct_option' using errcode = 'P0001'; end if;
    if rf is null and not crosstabs_host.text_ok(lbl) then raise exception 'ct_text' using errcode = 'P0001'; end if;
    if exists (select 1 from crosstabs.options where poll_id = pid and lower(label) = lower(lbl)) or (oth and lower(lbl) = 'other') then
      raise exception 'ct_duplicate' using errcode = 'P0001'; end if;
    insert into crosstabs.options (poll_id, idx, label, ref) values (pid, i, lbl, rf);
    i := i + 1;
  end loop;
  if oth then insert into crosstabs.options (poll_id, idx, label, is_other) values (pid, i, 'Other', true); end if;
  return sh;
end $$;
revoke execute on function public.ct_create(text, text, jsonb, boolean, text, int, text, text, text, boolean, int) from public, anon;
grant execute on function public.ct_create(text, text, jsonb, boolean, text, int, text, text, text, boolean, int) to authenticated;

-- ---------- editing ----------
-- switch a pick-one poll to pick any (p_on true, with an optional limit), change the limit, or switch back. Votes are
-- kept. Not for polls with a right answer. Switching back, or a lower limit, only while nobody's vote would break it.
create or replace function public.ct_multi_set(p_short text, p_on boolean, p_max int default null) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls; lim int := case when coalesce(p_on, false) then p_max else 1 end;
begin
  select * into p from crosstabs.polls where short = lower(btrim(p_short)) for update;
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if not crosstabs.can_edit(p, me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  if p.kind not in ('choice', 'multi') or p.has_answer then raise exception 'ct_kind' using errcode = 'P0001'; end if;
  if coalesce(p_on, false) and p_max < 2 then raise exception 'ct_pick_limit' using errcode = 'P0001'; end if;
  if exists (select 1 from crosstabs.votes where poll_id = p.id and cardinality(picks) > lim) then raise exception 'ct_multi_used' using errcode = 'P0001'; end if;
  update crosstabs.polls set kind = case when coalesce(p_on, false) then 'multi' else 'choice' end,
         max_picks = case when coalesce(p_on, false) then least(p_max, crosstabs_host.setting('max_options')::int) end, edited_at = now()
   where id = p.id returning * into p;
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_multi_set(text, boolean, int) from public, anon;
grant execute on function public.ct_multi_set(text, boolean, int) to authenticated;

-- answers of pick-one, pick-any and ranking polls. Removing an answer takes it out of every vote: a vote with nothing left
-- is deleted (that person can vote again); in a ranking the answers below it move up. A ranking can't get new answers once
-- someone has ranked, because their vote wouldn't include them.
create or replace function public.ct_edit_option(p_short text, p_action text, p_idx int default null, p_label text default null, p_ref text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls; lbl text := btrim(coalesce(p_label, '')); rf text := nullif(btrim(coalesce(p_ref, '')), '');
        nx smallint; mx int := crosstabs_host.setting('max_options')::int; oi smallint; ix smallint := p_idx::smallint;
begin
  select * into p from crosstabs.polls where short = lower(btrim(p_short)) for update;
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if not crosstabs.can_edit(p, me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  if p.kind = 'scale' or (p.kind = 'rank' and p_action in ('add_other', 'promote')) then raise exception 'ct_kind' using errcode = 'P0001'; end if;
  if p.kind = 'rank' and p_action = 'add' and exists (select 1 from crosstabs.votes where poll_id = p.id) then raise exception 'ct_rank_locked' using errcode = 'P0001'; end if;
  select idx into oi from crosstabs.options where poll_id = p.id and is_other;
  if p_action in ('rename', 'add', 'promote') then
    if rf is not null then lbl := coalesce(crosstabs_host.ref_label(rf), ''); if lbl = '' then raise exception 'ct_ref' using errcode = 'P0001'; end if; end if;
    if char_length(lbl) < 1 or char_length(lbl) > 80 then raise exception 'ct_option' using errcode = 'P0001'; end if;
    if rf is null and not crosstabs_host.text_ok(lbl) then raise exception 'ct_text' using errcode = 'P0001'; end if;
    if exists (select 1 from crosstabs.options where poll_id = p.id and lower(label) = lower(lbl) and idx is distinct from case when p_action = 'rename' then p_idx end) then
      raise exception 'ct_duplicate' using errcode = 'P0001'; end if;
  end if;
  if p_action = 'rename' then
    if not exists (select 1 from crosstabs.options where poll_id = p.id and idx = p_idx and not is_other) then raise exception 'ct_option' using errcode = 'P0001'; end if;
    update crosstabs.options set label = lbl, ref = rf where poll_id = p.id and idx = p_idx;
  elsif p_action in ('add', 'promote', 'add_other') then
    if p_action = 'add_other' and oi is not null then raise exception 'ct_duplicate' using errcode = 'P0001'; end if;
    if (select count(*) from crosstabs.options where poll_id = p.id) >= mx then raise exception 'ct_options' using errcode = 'P0001'; end if;
    select coalesce(max(idx), -1) + 1 into nx from crosstabs.options where poll_id = p.id;
    if nx > 49 then raise exception 'ct_options' using errcode = 'P0001'; end if;
    if p_action = 'add_other' then
      insert into crosstabs.options (poll_id, idx, label, is_other) values (p.id, nx, 'Other', true);
    else
      insert into crosstabs.options (poll_id, idx, label, ref) values (p.id, nx, lbl, rf);
      if p_action = 'promote' and oi is not null then
        -- everyone whose Other write-in matches (any case) moves onto the new answer, keeping their other picks
        with moved as (
          update crosstabs.votes v set picks = s.p, idx = s.p[1], updated_at = now()
            from (select y.user_id, crosstabs.sorted(array_replace(y.picks, oi, nx)) p from crosstabs.votes y
                    join crosstabs.other_text x on x.poll_id = y.poll_id and x.user_id = y.user_id
                   where y.poll_id = p.id and oi = any(y.picks) and lower(btrim(x.text)) = lower(btrim(coalesce(p_label, '')))) s
           where v.poll_id = p.id and v.user_id = s.user_id
          returning v.user_id, v.idx, v.picks)
        insert into crosstabs.vote_history (poll_id, user_id, idx, picks) select p.id, user_id, idx, picks from moved;
        delete from crosstabs.other_text x where x.poll_id = p.id and lower(btrim(x.text)) = lower(btrim(coalesce(p_label, '')))
          and exists (select 1 from crosstabs.votes v where v.poll_id = x.poll_id and v.user_id = x.user_id and nx = any(v.picks));
      end if;
      perform crosstabs.other_last(p.id);
    end if;
  elsif p_action = 'remove' then
    if not exists (select 1 from crosstabs.options where poll_id = p.id and idx = p_idx) then raise exception 'ct_option' using errcode = 'P0001'; end if;
    if (select count(*) from crosstabs.options where poll_id = p.id and not is_other) <= (case when p_idx = oi then 1 else 2 end) then raise exception 'ct_options' using errcode = 'P0001'; end if;
    if p_idx = oi then delete from crosstabs.other_text where poll_id = p.id; end if;
    delete from crosstabs.votes where poll_id = p.id and picks = array[ix];
    delete from crosstabs.vote_history where poll_id = p.id and picks = array[ix];
    update crosstabs.votes set picks = array_remove(picks, ix), idx = (array_remove(picks, ix))[1] where poll_id = p.id and ix = any(picks);
    update crosstabs.vote_history set picks = array_remove(picks, ix), idx = (array_remove(picks, ix))[1] where poll_id = p.id and ix = any(picks);
    delete from crosstabs.options where poll_id = p.id and idx = p_idx;
    if p.correct = p_idx then update crosstabs.polls set correct = null, resolved_at = null, resolved_by = null where id = p.id; end if;
  else raise exception 'ct_action' using errcode = 'P0001';
  end if;
  update crosstabs.polls set edited_at = now() where id = p.id returning * into p;
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_edit_option(text, text, int, text, text) from public, anon;
grant execute on function public.ct_edit_option(text, text, int, text, text) to authenticated;

-- write-ins under Other, grouped: for the poll's managers and editors only
create or replace function public.ct_others(p_short text) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls; r jsonb;
begin
  select * into p from crosstabs.polls where short = lower(btrim(p_short));
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if not crosstabs.can_edit(p, me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('text', g.label, 'n', g.n) order by g.n desc, g.label), '[]') into r
    from (select lower(x.text) k, count(*) n, mode() within group (order by x.text) label
            from crosstabs.other_text x join crosstabs.votes v on v.poll_id = x.poll_id and v.user_id = x.user_id
            join crosstabs.options o on o.poll_id = v.poll_id and o.idx = any(v.picks) and o.is_other
           where x.poll_id = p.id group by lower(x.text)) g;
  return r;
end $$;
revoke execute on function public.ct_others(text) from public, anon;
grant execute on function public.ct_others(text) to authenticated;

-- ---------- lists and results ----------
create or replace function public.ct_list(p_kind text, p_person text default null, p_limit int default 20, p_offset int default 0)
returns jsonb language sql stable security definer set search_path to '' as $$
  with me as (select (select auth.uid()) u),
  who as (select case when p_kind = 'by' then crosstabs_host.person_user(p_person) when p_kind = 'mine' then (select u from me) end w,
                case when p_kind = 'by' and p_person like 'e:%' then substr(p_person, 3) end pg,
                case when p_kind = 'search' then '%' || replace(replace(replace(left(btrim(coalesce(p_person, '')), 80), '\', '\\'), '%', '\%'), '_', '\_') || '%' end sq),
  ps as (
    select p.*, (select count(*) from crosstabs.votes v where v.poll_id = p.id) nv from crosstabs.polls p
     where not p.hidden
       and case p_kind when 'featured' then p.featured_at is not null and p.correct is null
                       when 'latest' then p.correct is null
                       when 'popular' then p.correct is null
                       when 'answered' then p.correct is not null
                       when 'by' then (p.as_ref is null and p.author = (select w from who)) or p.as_ref = (select pg from who)
                                   or exists (select 1 from crosstabs.poll_pages pp where pp.poll_id = p.id and pp.ref = (select pg from who))
                       when 'mine' then p.author = (select w from who)
                       when 'search' then char_length(btrim(coalesce(p_person, ''))) >= 2
                                     and (p.question ilike (select sq from who) or exists (select 1 from crosstabs.options o where o.poll_id = p.id and o.label ilike (select sq from who)))
                       else true end)
  select coalesce(jsonb_agg(t.j order by t.rn), '[]') from (
    select jsonb_build_object('short', ps.short, 'question', ps.question, 'created_at', ps.created_at, 'kind', ps.kind,
             'featured', ps.featured_at is not null, 'resolved', ps.correct is not null, 'resolved_at', ps.resolved_at,
             'answer', (select o.label from crosstabs.options o where o.poll_id = ps.id and o.idx = ps.correct),
             'total', case when crosstabs.totals_ok((select u from me)) then ps.nv end,
             'labels', (select jsonb_agg(o.label order by o.idx) from crosstabs.options o where o.poll_id = ps.id),
             'counts', case when crosstabs.totals_ok((select u from me)) then crosstabs.tally_n(ps.id) end,
             'avgs', case when ps.kind = 'rank' and crosstabs.totals_ok((select u from me)) then crosstabs.tally_avg(ps.id) end,
             'author', case when ps.as_ref is not null then crosstabs_host.page(ps.as_ref) when ps.author is not null then crosstabs_host.person(ps.author) end,
             'voted', exists (select 1 from crosstabs.votes v where v.poll_id = ps.id and v.user_id = (select u from me))) j,
           row_number() over (order by case when p_kind = 'popular' then ps.nv end desc nulls last,
             case p_kind when 'featured' then ps.featured_at when 'answered' then ps.resolved_at else ps.created_at end desc) rn
      from ps order by rn
     limit least(greatest(coalesce(p_limit, 20), 1), 100) offset greatest(coalesce(p_offset, 0), 0)) t
$$;
grant execute on function public.ct_list(text, text, int, int) to anon, authenticated;

-- who voted. p_idx: everyone who picked that answer; on a ranking, everyone who put it first
create or replace function public.ct_respondents(p_short text, p_idx int default null, p_dim text default null, p_val text default null,
                                                 p_limit int default 20, p_offset int default 0)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); pid uuid; k text; r jsonb;
begin
  if not crosstabs_host.can_see_results(me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  select id, kind into pid, k from crosstabs.polls where short = lower(btrim(p_short)) and not hidden;
  if pid is null then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if p_dim is not null and coalesce((select private from crosstabs_host.dims() d where d.dim = p_dim), true) then
    raise exception 'ct_private_group' using errcode = 'P0001'; end if;
  select coalesce(jsonb_agg(x order by x->>'at' desc), '[]') into r from (
    select jsonb_build_object('person', crosstabs_host.person(v.user_id), 'idx', v.idx, 'picks', v.picks, 'at', v.updated_at,
             'history', (select jsonb_agg(jsonb_build_object('idx', h.idx, 'picks', h.picks, 'at', h.at) order by h.at) from crosstabs.vote_history h
                          where h.poll_id = pid and h.user_id = v.user_id)) x
      from crosstabs.votes v
     where v.poll_id = pid and (p_idx is null or v.idx = p_idx or (k = 'multi' and p_idx = any(v.picks)))
       and (p_dim is null or exists (select 1 from crosstabs_host.groups(v.user_id) g where g.dim = p_dim and g.val = p_val))
     order by v.updated_at desc
     limit least(greatest(coalesce(p_limit, 20), 1), 200) offset greatest(coalesce(p_offset, 0), 0)) t(x);
  return r;
end $$;
revoke execute on function public.ct_respondents(text, int, text, text, int, int) from public, anon;
grant execute on function public.ct_respondents(text, int, text, text, int, int) to authenticated;

create or replace function public.ct_crosstab(p_short text, p_dim text) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); pid uuid; priv boolean; mn int := crosstabs_host.setting('min_group')::int;
        topn int := crosstabs_host.setting('fan_groups')::int; r jsonb;
begin
  if not crosstabs_host.can_crosstab(me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  select id into pid from crosstabs.polls where short = lower(btrim(p_short)) and not hidden;
  if pid is null then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  select d.private into priv from crosstabs_host.dims() d where d.dim = p_dim;
  if priv is null then raise exception 'ct_dim' using errcode = 'P0001'; end if;
  with t as materialized (select * from crosstabs.cut(pid, p_dim)),
       keep as (select * from t where (not priv or n >= mn) order by n desc, label limit case when p_dim = 'fan' then topn else 200 end)
  select jsonb_build_object('dim', p_dim, 'private', priv, 'min_group', mn,
           'hidden_groups', (select count(*) from t) - (select count(*) from keep),
           'groups', coalesce((select jsonb_agg(jsonb_build_object('val', k.val, 'label', k.label, 'n', k.n, 'counts', k.counts) order by k.n desc, k.label) from keep k), '[]'))
    into r;
  return r;
end $$;
revoke execute on function public.ct_crosstab(text, text) from public, anon;
grant execute on function public.ct_crosstab(text, text) to authenticated;

create or replace function public.ct_teaser(p_short text) returns jsonb
language sql stable security definer set search_path to '' as $$
  with p as (select * from crosstabs.polls where short = lower(btrim(p_short)) and featured_at is not null and not hidden),
       d as (select x.* from crosstabs_host.dims() x where x.dim = crosstabs_host.setting('teaser_dim') and not x.private)
  select jsonb_build_object('dim', d.dim, 'label', d.label,
           'groups', coalesce((select jsonb_agg(jsonb_build_object('val', t.val, 'label', t.label, 'n', t.n, 'counts', t.counts) order by t.n desc, t.label)
                                 from crosstabs.cut(p.id, d.dim) t), '[]'))
    from p cross join d
$$;
grant execute on function public.ct_teaser(text) to anon, authenticated;

create or replace function public.ct_public(p_short text) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('short', p.short, 'question', p.question, 'note', p.note, 'kind', p.kind, 'max_picks', p.max_picks, 'low_label', p.low_label, 'high_label', p.high_label,
           'created_at', p.created_at, 'featured', p.featured_at is not null, 'resolved_at', p.resolved_at,
           'answer', (select o.label from crosstabs.options o where o.poll_id = p.id and o.idx = p.correct),
           'author', crosstabs.author_json(p)->>'name',
           'options', (select jsonb_agg(o.label order by o.idx) from crosstabs.options o where o.poll_id = p.id),
           'total', case when crosstabs.totals_ok(null) then (select count(*) from crosstabs.votes v where v.poll_id = p.id) end,
           'counts', case when crosstabs.totals_ok(null) then crosstabs.tally_n(p.id) end,
           'avgs', case when p.kind = 'rank' and crosstabs.totals_ok(null) then crosstabs.tally_avg(p.id) end,
           'indexable', crosstabs.indexable(p))
    from crosstabs.polls p where p.short = lower(btrim(p_short)) and not p.hidden
$$;
grant execute on function public.ct_public(text) to anon, authenticated;

create or replace function public.ct_embed(p_short text) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('short', p.short, 'question', p.question, 'kind', p.kind, 'max_picks', p.max_picks, 'low_label', p.low_label, 'high_label', p.high_label,
           'author', crosstabs.author_json(p)->>'name', 'resolved_at', p.resolved_at,
           'answer', (select o.label from crosstabs.options o where o.poll_id = p.id and o.idx = p.correct),
           'options', (select jsonb_agg(o.label order by o.idx) from crosstabs.options o where o.poll_id = p.id),
           'total', (select count(*) from crosstabs.votes v where v.poll_id = p.id),
           'counts', crosstabs.tally_n(p.id), 'avgs', case when p.kind = 'rank' then crosstabs.tally_avg(p.id) end)
    from crosstabs.polls p where p.short = lower(btrim(p_short)) and p.embed_on and not p.hidden
$$;
grant execute on function public.ct_embed(text) to anon, authenticated;

create or replace function public.ct_person(p_person text) returns jsonb
language sql stable security definer set search_path to '' as $$
  with u as (select crosstabs_host.person_user(p_person) uid, case when p_person like 'e:%' then substr(p_person, 3) end pg)
  select jsonb_build_object(
    'made', coalesce((select jsonb_agg(jsonb_build_object('short', p.short, 'question', p.question, 'created_at', p.created_at) order by p.created_at desc)
                        from crosstabs.polls p where ((p.as_ref is null and p.author = (select uid from u)) or p.as_ref = (select pg from u)
                                                       or exists (select 1 from crosstabs.poll_pages pp where pp.poll_id = p.id and pp.ref = (select pg from u))) and not p.hidden), '[]'),
    'votes', case when crosstabs_host.can_see_results((select auth.uid())) then
               coalesce((select jsonb_agg(jsonb_build_object('short', p.short, 'question', p.question, 'answer', crosstabs.ballot_text(p.id, p.kind, v.picks), 'at', v.updated_at, 'kind', p.kind,
                                   'of', case when p.kind = 'scale' then (select count(*) from crosstabs.options x where x.poll_id = p.id) end,
                                   'right', case when p.correct is null then null else v.idx = p.correct end) order by v.updated_at desc)
                           from crosstabs.votes v join crosstabs.polls p on p.id = v.poll_id and not p.hidden
                          where v.user_id = (select uid from u)), '[]') end)
$$;
grant execute on function public.ct_person(text) to anon, authenticated;

create or replace function public.ct_takes(p_short text, p_limit int default 10, p_offset int default 0) returns jsonb
language sql stable security definer set search_path to '' as $$
  with me as (select (select auth.uid()) u), mod as (select crosstabs_host.is_moderator((select u from me)) m),
  p as (select * from crosstabs.polls where short = lower(btrim(p_short)) and not hidden),
  t as (select t.*, v.idx, v.picks, p.kind, (select count(*) from crosstabs.take_likes l where l.take_id = t.id) likes,
               not crosstabs.take_visible(t, (select u from me)) off
          from crosstabs.takes t join p on p.id = t.poll_id
          join crosstabs.votes v on v.poll_id = t.poll_id and v.user_id = t.user_id)
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'person', crosstabs_host.person(x.user_id), 'text', x.text,
            'answer', crosstabs.ballot_text(x.poll_id, x.kind, x.picks), 'idx', x.idx,
            'likes', x.likes, 'at', x.updated_at, 'hidden', x.off,
            'mine', x.user_id = (select u from me),
            'liked', exists (select 1 from crosstabs.take_likes l where l.take_id = x.id and l.user_id = (select u from me)),
            'reported', exists (select 1 from crosstabs.take_reports r where r.take_id = x.id and r.user_id = (select u from me)))
          order by x.off, x.likes desc, x.updated_at desc), '[]')
    from (select * from t where not t.off or (select m from mod) order by t.off, t.likes desc, t.updated_at desc
           limit case when (select u from me) is null then 3 else least(greatest(coalesce(p_limit, 10), 1), 100) end
           offset case when (select u from me) is null then 0 else greatest(coalesce(p_offset, 0), 0) end) x
$$;
grant execute on function public.ct_takes(text, int, int) to anon, authenticated;

revoke all on all functions in schema crosstabs from public, anon, authenticated;
