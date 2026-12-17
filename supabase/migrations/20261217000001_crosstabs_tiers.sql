-- Crosstabs (D, 17 Dec 2026): tier lists, poll kind 'tier'. Put each option in a tier, best first (A to F unless renamed,
-- e.g. "Crushed it" to "Absolute shocker"; 2 to 7 tiers). Options can be left out, so nobody has to judge a team they
-- don't follow, and options can be added later. The result is each option's average tier among those who placed it.
--   polls.tiers   the tier names, best first
--   votes.tiers   the tier (1 = best) of each option in votes.picks, same order; null on every other kind.
--                 picks are sorted best tier first, so idx = picks[1] still holds. vote_history the same.
-- Preview shares the live database, so the setting preview_kinds lists kinds the live app can't show yet: those polls
-- are only returned to the preview and sandbox sites. At ship: update crosstabs_host.settings set value = '' where key = 'preview_kinds';
-- Existing functions are changed by exact text replacement (pg_temp.patch stops if the text isn't there as expected).

create function pg_temp.patch(p_fn text, p_old text, p_new text, p_times int default 1) returns void language plpgsql as $p$
declare d text := pg_get_functiondef(p_fn::regprocedure); n int := (length(d) - length(replace(d, p_old, ''))) / length(p_old);
begin
  if n <> p_times then raise exception 'patch %: found % times, expected %: %', p_fn, n, p_times, p_old; end if;
  execute replace(d, p_old, p_new);
end $p$;

-- ---------- tables ----------
alter table crosstabs.polls drop constraint polls_kind_check;
alter table crosstabs.polls add constraint polls_kind_check check (kind in ('choice', 'multi', 'scale', 'rank', 'tier'));
alter table crosstabs.polls add column tiers text[], add constraint polls_tiers_check check ((kind = 'tier') = (tiers is not null));
alter table crosstabs.votes add column tiers smallint[], add constraint votes_tiers_check check (tiers is null or cardinality(tiers) = cardinality(picks));
alter table crosstabs.vote_history add column tiers smallint[], add constraint vote_history_tiers_check check (tiers is null or cardinality(tiers) = cardinality(picks));

-- ---------- kinds only preview shows ----------
insert into crosstabs_host.settings values ('preview_kinds', 'tier');
create function crosstabs_host.kind_shown(p_kind text) returns boolean
language sql stable security definer set search_path to '' as $$
  select not (p_kind = any (string_to_array(coalesce(crosstabs_host.setting('preview_kinds'), ''), ',')))
      or coalesce(nullif(current_setting('request.headers', true), '')::json ->> 'origin', '')
         ~ '^https?://(([a-z0-9-]+\.dbb-2k3\.pages\.dev)|((preview|sandbox)\.darkbluebook\.com)|((localhost|127\.0\.0\.1)(:[0-9]+)?))$' $$;
revoke execute on function crosstabs_host.kind_shown(text) from public, anon, authenticated;
select pg_temp.patch('public.ct_poll(text)', 'and (not p.hidden or', 'and crosstabs_host.kind_shown(p.kind) and (not p.hidden or');
select pg_temp.patch('public.ct_list(text,text,int,int)', 'where not p.hidden', 'where not p.hidden and crosstabs_host.kind_shown(p.kind)');
select pg_temp.patch('public.ct_similar(text)', 'where not p.hidden', 'where not p.hidden and crosstabs_host.kind_shown(p.kind)');
select pg_temp.patch('public.ct_public(text)', 'and not p.hidden', 'and not p.hidden and crosstabs_host.kind_shown(p.kind)');
select pg_temp.patch('public.ct_embed(text)', 'and not p.hidden', 'and not p.hidden and crosstabs_host.kind_shown(p.kind)');
select pg_temp.patch('public.ct_person(text)', 'and not p.hidden', 'and not p.hidden and crosstabs_host.kind_shown(p.kind)', 2);
select pg_temp.patch('crosstabs.indexable(crosstabs.polls)', 'not p.hidden and', 'not p.hidden and crosstabs_host.kind_shown(p.kind) and');

-- ---------- helpers ----------
-- where a vote put an option: its tier, or its position in the list
create function crosstabs.place(p_picks smallint[], p_tiers smallint[], p_idx smallint) returns int
language sql immutable set search_path to '' as $$
  select case when p_tiers is null then array_position(p_picks, p_idx) else p_tiers[array_position(p_picks, p_idx)]::int end $$;
create function crosstabs.drop_at(a smallint[], i int) returns smallint[]
language sql immutable set search_path to '' as $$ select a[1:i - 1] || a[i + 1:] $$;

-- for tier polls: first = how many put it in the top tier, pos = the sum of its tiers
create or replace function crosstabs.tally(p_poll uuid) returns table (idx smallint, n bigint, first bigint, pos bigint)
language sql stable security definer set search_path to '' as $$
  select o.idx, count(v.user_id), count(*) filter (where crosstabs.place(v.picks, v.tiers, o.idx) = 1), coalesce(sum(crosstabs.place(v.picks, v.tiers, o.idx)), 0)
    from crosstabs.options o left join crosstabs.votes v on v.poll_id = o.poll_id and o.idx = any(v.picks)
   where o.poll_id = p_poll group by o.idx
$$;
-- dist (tier polls): how many put it in each tier, best first
create or replace function crosstabs.tally_json(p_poll uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_agg(jsonb_build_object('idx', t.idx, 'n', t.n, 'first', t.first, 'pos', t.pos)
           || case when p.tiers is null then '{}'::jsonb else jsonb_build_object('dist',
                (select jsonb_agg((select count(*) from crosstabs.votes v where v.poll_id = p_poll and crosstabs.place(v.picks, v.tiers, t.idx) = k) order by k)
                   from generate_series(1, cardinality(p.tiers)) k)) end order by t.idx)
    from crosstabs.tally(p_poll) t join crosstabs.polls p on p.id = p_poll $$;
select pg_temp.patch('crosstabs.cut(uuid,text)', 'select v.picks, gr.val', 'select v.picks, v.tiers, gr.val');
select pg_temp.patch('crosstabs.cut(uuid,text)', 'g.picks[1] = o.idx', 'crosstabs.place(g.picks, g.tiers, o.idx) = 1');
select pg_temp.patch('crosstabs.cut(uuid,text)', 'sum(array_position(g.picks, o.idx))', 'sum(crosstabs.place(g.picks, g.tiers, o.idx))');

-- a tier vote in words: their highest tier used, up to 3 names: "Crushed it: Black Foils, Artemis"
create function crosstabs.ballot_text(p_poll uuid, p_kind text, p_picks smallint[], p_tiers smallint[]) returns text
language sql stable security definer set search_path to '' as $$
  select case when p_tiers is null then crosstabs.ballot_text(p_poll, p_kind, p_picks) else
    (select (select tiers[p_tiers[1]] from crosstabs.polls where id = p_poll) || ': ' || string_agg(o.label, ', ' order by u.ord) filter (where u.ord <= 3)
            || case when count(*) > 3 then '…' else '' end
       from unnest(p_picks, p_tiers) with ordinality u(idx, tier, ord) join crosstabs.options o on o.poll_id = p_poll and o.idx = u.idx
      where u.tier = p_tiers[1]) end $$;
select pg_temp.patch('public.ct_person(text)', 'crosstabs.ballot_text(p.id, p.kind, v.picks)', 'crosstabs.ballot_text(p.id, p.kind, v.picks, v.tiers)');
select pg_temp.patch('public.ct_takes(text,int,int)', 'v.idx, v.picks, p.kind', 'v.idx, v.picks, v.tiers, p.kind');
select pg_temp.patch('public.ct_takes(text,int,int)', 'crosstabs.ballot_text(x.poll_id, x.kind, x.picks)', 'crosstabs.ballot_text(x.poll_id, x.kind, x.picks, x.tiers)');

-- tier names, tidied: 2 to 7, up to 24 characters each, no links, all different
create function crosstabs.tier_names(p_tiers text[]) returns text[]
language plpgsql stable security definer set search_path to '' as $$
declare r text[];
begin
  select array_agg(btrim(coalesce(t, '')) order by i) into r from unnest(p_tiers) with ordinality x(t, i);
  if coalesce(cardinality(r), 0) not between 2 and 7 or exists (select 1 from unnest(r) t where char_length(t) not between 1 and 24)
     or (select count(distinct lower(t)) from unnest(r) t) <> cardinality(r) then raise exception 'ct_tiers' using errcode = 'P0001'; end if;
  if exists (select 1 from unnest(r) t where not crosstabs_host.text_ok(t)) then raise exception 'ct_text' using errcode = 'P0001'; end if;
  return r;
end $$;

-- ---------- the poll, lists, public page and embed carry the tier names and tiers ----------
select pg_temp.patch('crosstabs.poll_json(crosstabs.polls,uuid)', '''kind'', p.kind,', '''kind'', p.kind, ''tiers'', to_jsonb(p.tiers),');
select pg_temp.patch('crosstabs.poll_json(crosstabs.polls,uuid)', '''my_other'',', '''my_tiers'', (select to_jsonb(v.tiers) from crosstabs.votes v where v.poll_id = p.id and v.user_id = me),
    ''my_other'',');
select pg_temp.patch('crosstabs.poll_json(crosstabs.polls,uuid)', '''picks'', h.picks,', '''picks'', h.picks, ''tiers'', h.tiers,');
select pg_temp.patch('public.ct_list(text,text,int,int)', '''kind'', ps.kind,', '''kind'', ps.kind, ''tiers'', to_jsonb(ps.tiers),');
select pg_temp.patch('public.ct_list(text,text,int,int)', 'ps.kind = ''rank''', 'ps.kind in (''rank'', ''tier'')');
select pg_temp.patch('public.ct_public(text)', '''kind'', p.kind,', '''kind'', p.kind, ''tiers'', to_jsonb(p.tiers),');
select pg_temp.patch('public.ct_public(text)', 'p.kind = ''rank''', 'p.kind in (''rank'', ''tier'')');
select pg_temp.patch('public.ct_embed(text)', '''kind'', p.kind,', '''kind'', p.kind, ''tiers'', to_jsonb(p.tiers),');
select pg_temp.patch('public.ct_embed(text)', 'p.kind = ''rank''', 'p.kind in (''rank'', ''tier'')');
select pg_temp.patch('public.ct_respondents(text,int,text,text,int,int)', '''picks'', v.picks,', '''picks'', v.picks, ''tiers'', v.tiers,');
select pg_temp.patch('public.ct_respondents(text,int,text,text,int,int)', '''picks'', h.picks,', '''picks'', h.picks, ''tiers'', h.tiers,');
select pg_temp.patch('public.ct_respondents(text,int,text,text,int,int)', 'k = ''multi''', 'k in (''multi'', ''tier'')');

-- ---------- creating, voting, editing ----------
create function public.ct_create_tier(p_question text, p_note text, p_options jsonb, p_tiers text[], p_as text default null) returns text
language plpgsql security definer set search_path to '' as $$
declare sh text; t text[] := crosstabs.tier_names(p_tiers);
begin
  sh := public.ct_create(p_question, p_note, p_options, false, 'rank', p_as => p_as);   -- same checks and limits as a ranking
  update crosstabs.polls set kind = 'tier', tiers = t where short = sh;
  return sh;
end $$;
revoke execute on function public.ct_create_tier(text, text, jsonb, text[], text) from public, anon;
grant execute on function public.ct_create_tier(text, text, jsonb, text[], text) to authenticated;

-- ct_vote and ct_ballot don't take tier votes
select pg_temp.patch('crosstabs.cast_vote(text,int[],text,uuid)', '  if p.correct is not null then', '  if p.kind = ''tier'' then raise exception ''ct_kind'' using errcode = ''P0001''; end if;
  if p.correct is not null then');
-- p_picks: the options placed; p_tiers: the tier of each, 1 = best
create function public.ct_tier_vote(p_short text, p_picks int[], p_tiers int[]) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls; k int := coalesce(cardinality(p_picks), 0); pk smallint[]; tr smallint[]; cp smallint[]; ct smallint[];
begin
  if not crosstabs_host.can_vote(me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  select * into p from crosstabs.polls where short = lower(btrim(p_short)) and not hidden for share;
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if p.kind <> 'tier' then raise exception 'ct_kind' using errcode = 'P0001'; end if;
  if k < 1 or (select count(*) from crosstabs.options o where o.poll_id = p.id and o.idx = any(p_picks)) <> k
     or coalesce(cardinality(p_tiers), 0) <> k
     or exists (select 1 from unnest(p_tiers) t where t is null or t not between 1 and cardinality(p.tiers)) then raise exception 'ct_option' using errcode = 'P0001'; end if;
  select array_agg(x.i order by x.t, x.i), array_agg(x.t order by x.t, x.i) into pk, tr from unnest(p_picks::smallint[], p_tiers::smallint[]) x(i, t);
  select picks, tiers into cp, ct from crosstabs.votes where poll_id = p.id and user_id = me;
  if cp is distinct from pk or ct is distinct from tr then
    insert into crosstabs.votes (poll_id, user_id, idx, picks, tiers) values (p.id, me, pk[1], pk, tr)
    on conflict (poll_id, user_id) do update set idx = excluded.idx, picks = excluded.picks, tiers = excluded.tiers, updated_at = now();
    insert into crosstabs.vote_history (poll_id, user_id, idx, picks, tiers) values (p.id, me, pk[1], pk, tr);
  end if;
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_tier_vote(text, int[], int[]) from public, anon;
grant execute on function public.ct_tier_vote(text, int[], int[]) to authenticated;

-- rename the tiers (always); add or remove tiers only before the first vote
create function public.ct_tiers_set(p_short text, p_tiers text[]) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls; t text[] := crosstabs.tier_names(p_tiers);
begin
  select * into p from crosstabs.polls where short = lower(btrim(p_short)) for update;
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if not crosstabs.can_edit(p, me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  if p.kind <> 'tier' then raise exception 'ct_kind' using errcode = 'P0001'; end if;
  if cardinality(t) <> cardinality(p.tiers) and exists (select 1 from crosstabs.votes where poll_id = p.id) then raise exception 'ct_tier_count' using errcode = 'P0001'; end if;
  update crosstabs.polls set tiers = t, edited_at = now() where id = p.id returning * into p;
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_tiers_set(text, text[]) from public, anon;
grant execute on function public.ct_tiers_set(text, text[]) to authenticated;

select pg_temp.patch('public.ct_edit_option(text,text,int,text,text)', 'p.kind = ''rank'' and p_action in', 'p.kind in (''rank'', ''tier'') and p_action in');
select pg_temp.patch('public.ct_edit_option(text,text,int,text,text)', 'set picks = array_remove(picks, ix),', 'set tiers = case when tiers is not null then crosstabs.drop_at(tiers, array_position(picks, ix)) end, picks = array_remove(picks, ix),', 2);

revoke all on all functions in schema crosstabs from public, anon, authenticated;
