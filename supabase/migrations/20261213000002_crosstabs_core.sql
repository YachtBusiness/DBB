-- Crosstabs core (D, 13 Dec 2026): polls where every vote is visible, results can be cut by group, and people can
-- change their vote with the history kept. Inspired by Bolt (c. 1999–2000). Site-independent: everything about the
-- host site comes from schema crosstabs_host (see ..._crosstabs_host.sql). The app reaches this only through the
-- public ct_* functions below; the tables are not exposed.
--
-- Rules built in (D, 13 Dec 2026): pick one option; no end date (a poll stays open until a moderator marks the right
-- answer, which closes it); no comments; votes can be changed and the history is kept and shown; no rewards for being
-- right, but a leaderboard of correct calls on polls a moderator has resolved; editors feature polls (their own or
-- anyone's); a poll shows on its author's profile, not on the profiles of people it is about.
-- Two kinds (D, 13 Dec 2026): 'choice' (pick one of 2–10 options) and 'scale' (a score from 1 to 5 or 1 to 10, e.g.
-- "How do you rate the new SailGP race weekend format?", with optional words for the two ends). A scale poll's options
-- are its numbers, so votes, history and cuts work the same; results also show the average. Scale polls have no right answer.
-- Polls posted as a page of the host site (as_ref, e.g. an organisation in the book), managed by everyone who may post
-- as that page (D, 13 Dec 2026). Overall results are public when the host's public_totals is on (who voted and the
-- cuts are not). Embeds: a poll can be shown on another website once someone allowed to embed switches it on
-- (embed_on); views and clicks are counted by site.

create schema if not exists crosstabs;
revoke all on schema crosstabs from public, anon, authenticated;

create table crosstabs.polls (
  id uuid primary key default gen_random_uuid(),
  short text not null unique check (short ~ '^[a-z0-9]{8}$'),
  author uuid references auth.users(id) on delete set null,
  question text not null check (char_length(btrim(question)) between 5 and 200),
  note text not null default '' check (char_length(note) <= 500),
  kind text not null default 'choice' check (kind in ('choice', 'scale')),
  low_label text not null default '' check (char_length(low_label) <= 40),   -- scale: what the lowest score means
  high_label text not null default '' check (char_length(high_label) <= 40), -- scale: what the highest score means
  has_answer boolean not null default false,          -- a question with a right answer (who will win…)
  correct smallint,                                   -- set by a moderator; closes the poll
  resolved_at timestamptz, resolved_by uuid references auth.users(id) on delete set null,
  featured_at timestamptz,                            -- featured on the Polls page by a moderator
  hidden boolean not null default false,              -- hidden by a moderator (or the author withdrew it)
  as_ref text,                                        -- posted as this page of the host site (an organisation…); null = as the author
  embed_on boolean not null default false,            -- may be shown on other websites
  page_ref text,                                      -- shown on this page of the host site by a moderator (keeps its author)
  created_at timestamptz not null default now()
);
create index polls_as on crosstabs.polls(as_ref, created_at desc) where as_ref is not null;
create index polls_page on crosstabs.polls(page_ref) where page_ref is not null;
create index polls_author on crosstabs.polls(author, created_at desc);
create index polls_recent on crosstabs.polls(created_at desc) where not hidden;

create table crosstabs.options (
  poll_id uuid not null references crosstabs.polls(id) on delete cascade,
  idx smallint not null check (idx between 0 and 49),
  label text not null check (char_length(btrim(label)) between 1 and 80),
  ref text,                                           -- something on the host site this option is (an entry in the book)
  primary key (poll_id, idx)
);

create table crosstabs.votes (
  poll_id uuid not null references crosstabs.polls(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  idx smallint not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (poll_id, user_id)
);
create index votes_user on crosstabs.votes(user_id, updated_at desc);

create table crosstabs.vote_history (
  poll_id uuid not null references crosstabs.polls(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  idx smallint not null,
  at timestamptz not null default now()
);
create index vote_history_pu on crosstabs.vote_history(poll_id, user_id, at);

create table crosstabs.embed_hits (
  poll_id uuid not null references crosstabs.polls(id) on delete cascade,
  site text not null check (char_length(site) <= 120),
  day date not null default current_date,
  views int not null default 0,
  clicks int not null default 0,
  primary key (poll_id, site, day)
);

revoke all on all tables in schema crosstabs from public, anon, authenticated;

create or replace function crosstabs.new_short() returns text
language plpgsql set search_path to '' as $$
declare c text;
begin
  loop c := lower(substr(translate(encode(extensions.gen_random_bytes(10), 'base64'), '+/=OoIl01', ''), 1, 8));
    exit when length(c) = 8 and not exists (select 1 from crosstabs.polls where short = c); end loop;
  return c;
end $$;

-- who shows as a poll's author: the page it was posted as, or the person
create or replace function crosstabs.author_json(p crosstabs.polls) returns jsonb
language sql stable security definer set search_path to '' as $$
  select case when p.as_ref is not null then crosstabs_host.page(p.as_ref) when p.author is not null then crosstabs_host.person(p.author) end $$;
-- who manages a poll: its author (for their own polls), or anyone who may post as its page
create or replace function crosstabs.can_manage(p crosstabs.polls, me uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select me is not null and ((p.as_ref is null and p.author = me) or (p.as_ref is not null and crosstabs_host.can_post_as(me, p.as_ref))) $$;
-- overall results (bars, averages): for everyone when the host says so, otherwise for those who see results
create or replace function crosstabs.totals_ok(me uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select coalesce(crosstabs_host.setting('public_totals'), 'false') = 'true' or crosstabs_host.can_see_results(me) $$;

-- a poll as the caller may see it
create or replace function crosstabs.poll_json(p crosstabs.polls, me uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object(
    'short', p.short, 'question', p.question, 'note', p.note, 'has_answer', p.has_answer,
    'kind', p.kind, 'low_label', p.low_label, 'high_label', p.high_label,
    'correct', p.correct, 'resolved_at', p.resolved_at, 'featured', p.featured_at is not null, 'hidden', p.hidden,
    'created_at', p.created_at, 'author', crosstabs.author_json(p), 'as_ref', p.as_ref, 'embed_on', p.embed_on,
    'page', case when p.page_ref is not null then crosstabs_host.page(p.page_ref) end, 'page_ref', p.page_ref,
    'posted_by', case when p.as_ref is not null and p.author is not null and (crosstabs_host.is_moderator(me) or crosstabs.can_manage(p, me)) then crosstabs_host.person(p.author) end,
    'options', (select jsonb_agg(jsonb_build_object('idx', o.idx, 'label', o.label, 'ref', o.ref) order by o.idx) from crosstabs.options o where o.poll_id = p.id),
    'total', case when crosstabs.totals_ok(me) then (select count(*) from crosstabs.votes v where v.poll_id = p.id) end,
    'counts', case when crosstabs.totals_ok(me) then
       (select jsonb_agg(jsonb_build_object('idx', o.idx, 'n', (select count(*) from crosstabs.votes v where v.poll_id = p.id and v.idx = o.idx)) order by o.idx)
          from crosstabs.options o where o.poll_id = p.id) end,
    'my_vote', (select v.idx from crosstabs.votes v where v.poll_id = p.id and v.user_id = me),
    'my_history', (select jsonb_agg(jsonb_build_object('idx', h.idx, 'at', h.at) order by h.at) from crosstabs.vote_history h where h.poll_id = p.id and h.user_id = me),
    'called', case when p.correct is not null and crosstabs_host.can_see_results(me) then (select count(*) from crosstabs.votes v where v.poll_id = p.id and v.idx = p.correct) end,
    'can', jsonb_build_object('vote', crosstabs_host.can_vote(me) and p.correct is null and not p.hidden,
                              'results', crosstabs_host.can_see_results(me), 'crosstab', crosstabs_host.can_crosstab(me),
                              'moderate', crosstabs_host.is_moderator(me), 'own', crosstabs.can_manage(p, me),
                              'embed', crosstabs.can_manage(p, me) and crosstabs_host.can_embed(me)))
$$;

-- ---------- what the app calls ----------

-- a poll
create or replace function public.ct_poll(p_short text) returns jsonb
language sql stable security definer set search_path to '' as $$
  select crosstabs.poll_json(p, (select auth.uid())) from crosstabs.polls p
   where p.short = lower(btrim(p_short))
     and (not p.hidden or p.author = (select auth.uid()) or crosstabs_host.is_moderator((select auth.uid())))
$$;
grant execute on function public.ct_poll(text) to anon, authenticated;

-- lists: 'featured', 'latest', 'popular' (open polls only), 'answered' (closed: a right answer has been marked; newest first,
-- page through it for the archive), 'by' (made by a person link), 'mine'
create or replace function public.ct_list(p_kind text, p_person text default null, p_limit int default 20, p_offset int default 0)
returns jsonb language sql stable security definer set search_path to '' as $$
  with me as (select (select auth.uid()) u),
  who as (select case when p_kind = 'by' then crosstabs_host.person_user(p_person) when p_kind = 'mine' then (select u from me) end w,
                case when p_kind = 'by' and p_person like 'e:%' then substr(p_person, 3) end pg),
  ps as (
    select p.*, (select count(*) from crosstabs.votes v where v.poll_id = p.id) nv from crosstabs.polls p
     where not p.hidden
       and case p_kind when 'featured' then p.featured_at is not null and p.correct is null
                       when 'latest' then p.correct is null
                       when 'popular' then p.correct is null
                       when 'answered' then p.correct is not null
                       when 'by' then (p.as_ref is null and p.author = (select w from who)) or p.as_ref = (select pg from who) or p.page_ref = (select pg from who)
                       when 'mine' then p.author = (select w from who)
                       else true end)
  select coalesce(jsonb_agg(t.j order by t.rn), '[]') from (
    select jsonb_build_object('short', ps.short, 'question', ps.question, 'created_at', ps.created_at, 'kind', ps.kind,
             'featured', ps.featured_at is not null, 'resolved', ps.correct is not null, 'resolved_at', ps.resolved_at,
             'answer', (select o.label from crosstabs.options o where o.poll_id = ps.id and o.idx = ps.correct),
             'total', case when crosstabs.totals_ok((select u from me)) then ps.nv end,
             'labels', (select jsonb_agg(o.label order by o.idx) from crosstabs.options o where o.poll_id = ps.id),
             'counts', case when crosstabs.totals_ok((select u from me)) then
                (select jsonb_agg((select count(*) from crosstabs.votes v where v.poll_id = ps.id and v.idx = o.idx) order by o.idx)
                   from crosstabs.options o where o.poll_id = ps.id) end,
             'author', case when ps.as_ref is not null then crosstabs_host.page(ps.as_ref) when ps.author is not null then crosstabs_host.person(ps.author) end,
             'voted', exists (select 1 from crosstabs.votes v where v.poll_id = ps.id and v.user_id = (select u from me))) j,
           row_number() over (order by case when p_kind = 'popular' then ps.nv end desc nulls last,
             case p_kind when 'featured' then ps.featured_at when 'answered' then ps.resolved_at else ps.created_at end desc) rn
      from ps order by rn
     limit least(greatest(coalesce(p_limit, 20), 1), 100) offset greatest(coalesce(p_offset, 0), 0)) t
$$;
grant execute on function public.ct_list(text, text, int, int) to anon, authenticated;

-- create a poll. choice: 2 to max_options options ([{label, ref}]), may have a right answer.
-- scale: p_scale_max 5 or 10 (options become 1..max), optional words for the ends, no right answer.
create or replace function public.ct_create(p_question text, p_note text, p_options jsonb, p_has_answer boolean default false,
                                            p_kind text default 'choice', p_scale_max int default null, p_low text default '', p_high text default '',
                                            p_as text default null)
returns text language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); q text := btrim(coalesce(p_question, '')); n text := btrim(coalesce(p_note, ''));
        k text := coalesce(p_kind, 'choice'); lo text := btrim(coalesce(p_low, '')); hi text := btrim(coalesce(p_high, ''));
        pid uuid; sh text; o jsonb; i int := 0; lbl text; rf text; mx int := crosstabs_host.setting('max_options')::int;
begin
  if not crosstabs_host.can_create(me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  if (select count(*) from crosstabs.polls where author = me and created_at > now() - interval '1 day')
     >= crosstabs_host.setting('create_per_day')::int then raise exception 'ct_too_many' using errcode = 'P0001'; end if;
  if char_length(q) < 5 or char_length(q) > 200 then raise exception 'ct_question' using errcode = 'P0001'; end if;
  if char_length(n) > 500 then raise exception 'ct_note' using errcode = 'P0001'; end if;
  if not crosstabs_host.text_ok(q) or not crosstabs_host.text_ok(n) then raise exception 'ct_text' using errcode = 'P0001'; end if;
  if k not in ('choice', 'scale') then raise exception 'ct_kind' using errcode = 'P0001'; end if;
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
  if jsonb_typeof(p_options) <> 'array' or jsonb_array_length(p_options) < 2 or jsonb_array_length(p_options) > mx then
    raise exception 'ct_options' using errcode = 'P0001'; end if;
  sh := crosstabs.new_short();
  insert into crosstabs.polls (short, author, question, note, has_answer, as_ref) values (sh, me, q, n, coalesce(p_has_answer, false), p_as) returning id into pid;
  for o in select * from jsonb_array_elements(p_options) loop
    lbl := btrim(coalesce(o->>'label', '')); rf := nullif(btrim(coalesce(o->>'ref', '')), '');
    if rf is not null then lbl := coalesce(crosstabs_host.ref_label(rf), ''); if lbl = '' then raise exception 'ct_ref' using errcode = 'P0001'; end if; end if;
    if char_length(lbl) < 1 or char_length(lbl) > 80 then raise exception 'ct_option' using errcode = 'P0001'; end if;
    if rf is null and not crosstabs_host.text_ok(lbl) then raise exception 'ct_text' using errcode = 'P0001'; end if;
    if exists (select 1 from crosstabs.options where poll_id = pid and lower(label) = lower(lbl)) then raise exception 'ct_duplicate' using errcode = 'P0001'; end if;
    insert into crosstabs.options (poll_id, idx, label, ref) values (pid, i, lbl, rf);
    i := i + 1;
  end loop;
  return sh;
end $$;
revoke execute on function public.ct_create(text, text, jsonb, boolean, text, int, text, text, text) from public, anon;
grant execute on function public.ct_create(text, text, jsonb, boolean, text, int, text, text, text) to authenticated;

-- vote, or change your vote (history kept). Closed once a moderator marks the right answer.
create or replace function public.ct_vote(p_short text, p_idx int) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls; cur int;
begin
  if not crosstabs_host.can_vote(me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  select * into p from crosstabs.polls where short = lower(btrim(p_short)) and not hidden;
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if p.correct is not null then raise exception 'ct_closed' using errcode = 'P0001'; end if;
  if not exists (select 1 from crosstabs.options where poll_id = p.id and idx = p_idx) then raise exception 'ct_option' using errcode = 'P0001'; end if;
  select idx into cur from crosstabs.votes where poll_id = p.id and user_id = me;
  if cur is distinct from p_idx then
    insert into crosstabs.votes (poll_id, user_id, idx) values (p.id, me, p_idx)
    on conflict (poll_id, user_id) do update set idx = excluded.idx, updated_at = now();
    insert into crosstabs.vote_history (poll_id, user_id, idx) values (p.id, me, p_idx);
  end if;
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_vote(text, int) from public, anon;
grant execute on function public.ct_vote(text, int) to authenticated;

-- who voted (newest first), optionally only one option, optionally one public group (never a private one)
create or replace function public.ct_respondents(p_short text, p_idx int default null, p_dim text default null, p_val text default null,
                                                 p_limit int default 20, p_offset int default 0)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); pid uuid; r jsonb;
begin
  if not crosstabs_host.can_see_results(me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  select id into pid from crosstabs.polls where short = lower(btrim(p_short)) and not hidden;
  if pid is null then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if p_dim is not null and coalesce((select private from crosstabs_host.dims() d where d.dim = p_dim), true) then
    raise exception 'ct_private_group' using errcode = 'P0001'; end if;
  select coalesce(jsonb_agg(x order by x->>'at' desc), '[]') into r from (
    select jsonb_build_object('person', crosstabs_host.person(v.user_id), 'idx', v.idx, 'at', v.updated_at,
             'history', (select jsonb_agg(jsonb_build_object('idx', h.idx, 'at', h.at) order by h.at) from crosstabs.vote_history h
                          where h.poll_id = pid and h.user_id = v.user_id)) x
      from crosstabs.votes v
     where v.poll_id = pid and (p_idx is null or v.idx = p_idx)
       and (p_dim is null or exists (select 1 from crosstabs_host.groups(v.user_id) g where g.dim = p_dim and g.val = p_val))
     order by v.updated_at desc
     limit least(greatest(coalesce(p_limit, 20), 1), 200) offset greatest(coalesce(p_offset, 0), 0)) t(x);
  return r;
end $$;
revoke execute on function public.ct_respondents(text, int, text, text, int, int) from public, anon;
grant execute on function public.ct_respondents(text, int, text, text, int, int) to authenticated;

-- the groups results can be cut by
create or replace function public.ct_dims() returns jsonb
language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('dim', dim, 'label', label, 'private', private) order by sort), '[]') from crosstabs_host.dims()
$$;
grant execute on function public.ct_dims() to anon, authenticated;

-- the crosstab: for one kind of group, each group's votes per option. Superfans only. Groups built from private
-- answers are hidden below min_group people; "Fan of" shows only the biggest groups.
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
  with g as (select v.idx, gr.val, gr.label from crosstabs.votes v cross join lateral crosstabs_host.groups(v.user_id) gr
              where v.poll_id = pid and gr.dim = p_dim),
       t as (select val, min(label) label, count(*) n from g group by val),
       keep as (select * from t where (not priv or n >= mn) order by n desc, label limit case when p_dim = 'fan' then topn else 200 end)
  select jsonb_build_object('dim', p_dim, 'private', priv, 'min_group', mn,
           'hidden_groups', (select count(*) from t) - (select count(*) from keep),
           'groups', coalesce((select jsonb_agg(jsonb_build_object('val', k.val, 'label', k.label, 'n', k.n,
                        'counts', (select jsonb_agg(jsonb_build_object('idx', o.idx, 'n', (select count(*) from g where g.val = k.val and g.idx = o.idx)) order by o.idx)
                                     from crosstabs.options o where o.poll_id = pid)) order by k.n desc, k.label) from keep k), '[]'))
    into r;
  return r;
end $$;
revoke execute on function public.ct_crosstab(text, text) from public, anon;
grant execute on function public.ct_crosstab(text, text) to authenticated;

-- a taste of the crosstabs for everyone, visitors included (D, 13 Dec 2026): on featured polls only, one public cut
-- (the host's teaser_dim, here Members and fans), totals per group, never a private cut
create or replace function public.ct_teaser(p_short text) returns jsonb
language sql stable security definer set search_path to '' as $$
  with p as (select * from crosstabs.polls where short = lower(btrim(p_short)) and featured_at is not null and not hidden),
       d as (select crosstabs_host.setting('teaser_dim') dim),
       g as (select v.idx, gr.val, gr.label from crosstabs.votes v join p on p.id = v.poll_id
              cross join lateral crosstabs_host.groups(v.user_id) gr where gr.dim = (select dim from d)),
       t as (select val, min(label) label, count(*) n from g group by val)
  select case when exists (select 1 from p) and not coalesce((select private from crosstabs_host.dims() x where x.dim = (select dim from d)), true) then
    jsonb_build_object('dim', (select dim from d), 'label', (select label from crosstabs_host.dims() x where x.dim = (select dim from d)),
      'groups', coalesce((select jsonb_agg(jsonb_build_object('val', t.val, 'label', t.label, 'n', t.n,
          'counts', (select jsonb_agg(jsonb_build_object('idx', o.idx, 'n', (select count(*) from g where g.val = t.val and g.idx = o.idx)) order by o.idx)
                       from crosstabs.options o where o.poll_id = (select id from p))) order by t.n desc, t.label) from t), '[]')) end
$$;
grant execute on function public.ct_teaser(text) to anon, authenticated;

-- public pages (D, 13 Dec 2026): /polls and /polls/<code> are built on the server for visitors and search engines. They
-- never show voters; they show the overall results when public_totals is on, and the taster cut on featured polls. A poll page may be indexed once the poll is featured or
-- has at least the host's index_min_votes; until then it carries "noindex" (anyone can create a poll, so spam or joke
-- polls stay out of search engines).
create or replace function crosstabs.indexable(p crosstabs.polls) returns boolean
language sql stable security definer set search_path to '' as $$
  select not p.hidden and (p.featured_at is not null
    or (select count(*) from crosstabs.votes v where v.poll_id = p.id) >= coalesce(crosstabs_host.setting('index_min_votes')::int, 5))
$$;
create or replace function public.ct_public(p_short text) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('short', p.short, 'question', p.question, 'note', p.note, 'kind', p.kind, 'low_label', p.low_label, 'high_label', p.high_label,
           'created_at', p.created_at, 'featured', p.featured_at is not null, 'resolved_at', p.resolved_at,
           'answer', (select o.label from crosstabs.options o where o.poll_id = p.id and o.idx = p.correct),
           'author', crosstabs.author_json(p)->>'name',
           'options', (select jsonb_agg(o.label order by o.idx) from crosstabs.options o where o.poll_id = p.id),
           'counts', case when crosstabs.totals_ok(null) then (select jsonb_agg((select count(*) from crosstabs.votes v where v.poll_id = p.id and v.idx = o.idx) order by o.idx) from crosstabs.options o where o.poll_id = p.id) end,
           'indexable', crosstabs.indexable(p))
    from crosstabs.polls p where p.short = lower(btrim(p_short)) and not p.hidden
$$;
grant execute on function public.ct_public(text) to anon, authenticated;
create or replace function public.ct_indexable() returns jsonb
language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('short', p.short, 'at', coalesce(p.resolved_at, p.created_at)) order by p.created_at desc), '[]')
    from (select * from crosstabs.polls p where crosstabs.indexable(p) order by p.created_at desc limit 1000) p
$$;
grant execute on function public.ct_indexable() to anon, authenticated;

-- the pages the caller may post polls as (for the create form)
create or replace function public.ct_my_pages() returns jsonb
language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('ref', ref, 'name', name) order by name), '[]') from crosstabs_host.pages_for((select auth.uid()))
$$;
revoke execute on function public.ct_my_pages() from public, anon;
grant execute on function public.ct_my_pages() to authenticated;

-- embeds: switch a poll on for other websites (managers who may embed), the embed's data (anyone, only while on),
-- counting views and clicks by site, and the counts for managers
create or replace function public.ct_embed_set(p_short text, p_on boolean) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls;
begin
  select * into p from crosstabs.polls where short = lower(btrim(p_short)) and not hidden;
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if not (crosstabs.can_manage(p, me) and crosstabs_host.can_embed(me)) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  update crosstabs.polls set embed_on = coalesce(p_on, false) where id = p.id;
  select * into p from crosstabs.polls where id = p.id;
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_embed_set(text, boolean) from public, anon;
grant execute on function public.ct_embed_set(text, boolean) to authenticated;

create or replace function public.ct_embed(p_short text) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('short', p.short, 'question', p.question, 'kind', p.kind, 'low_label', p.low_label, 'high_label', p.high_label,
           'author', crosstabs.author_json(p)->>'name', 'resolved_at', p.resolved_at,
           'answer', (select o.label from crosstabs.options o where o.poll_id = p.id and o.idx = p.correct),
           'options', (select jsonb_agg(o.label order by o.idx) from crosstabs.options o where o.poll_id = p.id),
           'counts', (select jsonb_agg((select count(*) from crosstabs.votes v where v.poll_id = p.id and v.idx = o.idx) order by o.idx) from crosstabs.options o where o.poll_id = p.id))
    from crosstabs.polls p where p.short = lower(btrim(p_short)) and p.embed_on and not p.hidden
$$;
grant execute on function public.ct_embed(text) to anon, authenticated;

create or replace function public.ct_embed_hit(p_short text, p_site text, p_kind text default 'view') returns void
language sql security definer set search_path to '' as $$
  insert into crosstabs.embed_hits (poll_id, site, views, clicks)
  select p.id, left(coalesce(nullif(lower(regexp_replace(btrim(coalesce(p_site, '')), '^https?://(www\.)?|/.*$', '', 'g')), ''), 'unknown'), 120),
         case when p_kind = 'click' then 0 else 1 end, case when p_kind = 'click' then 1 else 0 end
    from crosstabs.polls p where p.short = lower(btrim(p_short)) and p.embed_on and not p.hidden
  on conflict (poll_id, site, day) do update set views = crosstabs.embed_hits.views + excluded.views, clicks = crosstabs.embed_hits.clicks + excluded.clicks
$$;
grant execute on function public.ct_embed_hit(text, text, text) to anon, authenticated;

create or replace function public.ct_embed_stats(p_short text) returns jsonb
language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('site', s.site, 'views', s.v, 'clicks', s.c) order by s.v desc), '[]')
    from (select h.site, sum(h.views) v, sum(h.clicks) c from crosstabs.embed_hits h join crosstabs.polls p on p.id = h.poll_id
           where p.short = lower(btrim(p_short)) and (crosstabs.can_manage(p, (select auth.uid())) or crosstabs_host.is_moderator((select auth.uid())))
           group by h.site) s
$$;
revoke execute on function public.ct_embed_stats(text) from public, anon;
grant execute on function public.ct_embed_stats(text) to authenticated;

-- moderators: feature / unfeature, hide / unhide, mark the right answer (closes the poll; null reopens it)
create or replace function public.ct_moderate(p_short text, p_action text, p_idx int default null) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls;
begin
  select * into p from crosstabs.polls where short = lower(btrim(p_short));
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if p_action = 'withdraw' and crosstabs.can_manage(p, me) then
    update crosstabs.polls set hidden = true where id = p.id;
  elsif not crosstabs_host.is_moderator(me) then raise exception 'ct_not_allowed' using errcode = '42501';
  elsif p_action = 'feature' then update crosstabs.polls set featured_at = now() where id = p.id;
  elsif p_action = 'unfeature' then update crosstabs.polls set featured_at = null where id = p.id;
  elsif p_action = 'hide' then update crosstabs.polls set hidden = true, featured_at = null where id = p.id;
  elsif p_action = 'unhide' then update crosstabs.polls set hidden = false where id = p.id;
  elsif p_action = 'resolve' then
    if not p.has_answer then raise exception 'ct_no_answer' using errcode = 'P0001'; end if;
    if p_idx is not null and not exists (select 1 from crosstabs.options where poll_id = p.id and idx = p_idx) then raise exception 'ct_option' using errcode = 'P0001'; end if;
    update crosstabs.polls set correct = p_idx, resolved_at = case when p_idx is null then null else now() end,
                               resolved_by = case when p_idx is null then null else me end where id = p.id;
  else raise exception 'ct_action' using errcode = 'P0001'; end if;
  select * into p from crosstabs.polls where id = p.id;
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_moderate(text, text, int) from public, anon;
grant execute on function public.ct_moderate(text, text, int) to authenticated;

-- leaderboard: people with the most correct final votes on polls a moderator has resolved (bragging rights only)
create or replace function public.ct_leaderboard(p_limit int default 20) returns jsonb
language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('person', crosstabs_host.person(t.user_id), 'right', t.right_n, 'of', t.of_n) order by t.right_n desc, t.of_n), '[]')
    from (select v.user_id, count(*) filter (where v.idx = p.correct) right_n, count(*) of_n
            from crosstabs.votes v join crosstabs.polls p on p.id = v.poll_id and p.correct is not null and not p.hidden
           where crosstabs_host.can_see_results((select auth.uid()))
           group by v.user_id having count(*) filter (where v.idx = p.correct) > 0
           order by 2 desc, 3 limit least(greatest(coalesce(p_limit, 20), 1), 100)) t
$$;
revoke execute on function public.ct_leaderboard(int) from public, anon;
grant execute on function public.ct_leaderboard(int) to authenticated;

-- a person's polls (anyone) and votes (signed in), for their profile; p_person is the host's person link
create or replace function public.ct_person(p_person text) returns jsonb
language sql stable security definer set search_path to '' as $$
  with u as (select crosstabs_host.person_user(p_person) uid, case when p_person like 'e:%' then substr(p_person, 3) end pg)
  select jsonb_build_object(
    'made', coalesce((select jsonb_agg(jsonb_build_object('short', p.short, 'question', p.question, 'created_at', p.created_at) order by p.created_at desc)
                        from crosstabs.polls p where ((p.as_ref is null and p.author = (select uid from u)) or p.as_ref = (select pg from u) or p.page_ref = (select pg from u)) and not p.hidden), '[]'),
    'votes', case when crosstabs_host.can_see_results((select auth.uid())) then
               coalesce((select jsonb_agg(jsonb_build_object('short', p.short, 'question', p.question, 'answer', o.label, 'at', v.updated_at, 'kind', p.kind,
                                   'of', case when p.kind = 'scale' then (select count(*) from crosstabs.options x where x.poll_id = p.id) end,
                                   'right', case when p.correct is null then null else v.idx = p.correct end) order by v.updated_at desc)
                           from crosstabs.votes v join crosstabs.polls p on p.id = v.poll_id and not p.hidden
                           join crosstabs.options o on o.poll_id = p.id and o.idx = v.idx
                          where v.user_id = (select uid from u)), '[]') end)
$$;
grant execute on function public.ct_person(text) to anon, authenticated;

-- D, 13 Dec 2026: editors can show any poll (a member's or reader's too) on an organisation's page.
-- The poll keeps its author; it is listed on that page. Null takes it off again.
create or replace function public.ct_assign(p_short text, p_ref text) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls; r text := nullif(btrim(coalesce(p_ref, '')), '');
begin
  if not crosstabs_host.is_moderator(me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  select * into p from crosstabs.polls where short = lower(btrim(p_short));
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if r is not null and not crosstabs_host.page_ok(r) then raise exception 'ct_ref' using errcode = 'P0001'; end if;
  update crosstabs.polls set page_ref = r where id = p.id;
  select * into p from crosstabs.polls where id = p.id;
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_assign(text, text) from public, anon;
grant execute on function public.ct_assign(text, text) to authenticated;
