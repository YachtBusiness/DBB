-- Crosstabs (D, 13 Dec 2026): "Other: say what" and takes.
--
-- 1) Other: a pick-one poll can have an "Other" answer (options.is_other, always shown last). Voting Other needs a short
--    write-in (2–40 characters, no links). Write-ins are private: only the poll's managers and editors see them, grouped
--    ("Laser: 14"), and can make one a real answer, which moves everyone who wrote it onto that answer. Free, like voting.
-- 2) Takes: one short take per voter per poll (up to 140 characters, no links or HTML, no replies), shown with their
--    name and answer; anyone signed in likes and reports; a take hides itself after 3 reports (setting take_hide_reports);
--    editors hide or show takes. Writing takes is paid (crosstabs_host.can_take: the same switch as crosstabs: paid
--    members and editors, later Superfans). Visitors see the top 3. A poll's managers or editors can switch takes off.

-- ---------- host ----------
create or replace function crosstabs_host.can_take(p_user uuid) returns boolean
language sql stable security definer set search_path to '' as $$ select crosstabs_host.can_crosstab(p_user) $$;
revoke all on function crosstabs_host.can_take(uuid) from public, anon, authenticated;
insert into crosstabs_host.settings values ('take_hide_reports', '3'), ('takes_per_day', '20') on conflict (key) do nothing;

-- ---------- tables ----------
alter table crosstabs.options add column if not exists is_other boolean not null default false;
alter table crosstabs.polls add column if not exists takes_off boolean not null default false;

create table if not exists crosstabs.other_text (
  poll_id uuid not null references crosstabs.polls(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  text text not null check (char_length(text) between 2 and 40),
  at timestamptz not null default now(),
  primary key (poll_id, user_id)
);
create table if not exists crosstabs.takes (
  id uuid primary key default gen_random_uuid(),
  poll_id uuid not null references crosstabs.polls(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  text text not null check (char_length(text) between 2 and 140),
  hidden boolean not null default false,          -- by editors
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (poll_id, user_id)
);
create index if not exists takes_poll on crosstabs.takes(poll_id);
create index if not exists takes_user on crosstabs.takes(user_id, created_at desc);
create table if not exists crosstabs.take_likes (
  take_id uuid not null references crosstabs.takes(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  at timestamptz not null default now(),
  primary key (take_id, user_id)
);
create table if not exists crosstabs.take_reports (
  take_id uuid not null references crosstabs.takes(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  at timestamptz not null default now(),
  primary key (take_id, user_id)
);
revoke all on crosstabs.other_text, crosstabs.takes, crosstabs.take_likes, crosstabs.take_reports from public, anon, authenticated;

-- keep Other last: move it after the highest answer (its votes, history and right answer go with it)
create or replace function crosstabs.other_last(p_poll uuid) returns void
language plpgsql security definer set search_path to '' as $$
declare o int; m int;
begin
  select idx into o from crosstabs.options where poll_id = p_poll and is_other;
  if o is null then return; end if;
  select max(idx) into m from crosstabs.options where poll_id = p_poll;
  if o = m then return; end if;
  if m + 1 > 49 then raise exception 'ct_options' using errcode = 'P0001'; end if;
  update crosstabs.options set idx = m + 1 where poll_id = p_poll and idx = o;
  update crosstabs.votes set idx = m + 1 where poll_id = p_poll and idx = o;
  update crosstabs.vote_history set idx = m + 1 where poll_id = p_poll and idx = o;
  update crosstabs.polls set correct = m + 1 where id = p_poll and correct = o;
end $$;

create or replace function crosstabs.take_visible(t crosstabs.takes, me uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select not t.hidden and (select count(*) from crosstabs.take_reports r where r.take_id = t.id) < coalesce(crosstabs_host.setting('take_hide_reports')::int, 3)
$$;

-- ---------- the poll as the caller sees it ----------
create or replace function crosstabs.poll_json(p crosstabs.polls, me uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object(
    'short', p.short, 'question', p.question, 'note', p.note, 'has_answer', p.has_answer,
    'kind', p.kind, 'low_label', p.low_label, 'high_label', p.high_label,
    'correct', p.correct, 'resolved_at', p.resolved_at, 'featured', p.featured_at is not null, 'hidden', p.hidden,
    'created_at', p.created_at, 'edited_at', p.edited_at, 'author', crosstabs.author_json(p), 'as_ref', p.as_ref, 'embed_on', p.embed_on,
    'pages', coalesce((select jsonb_agg(crosstabs_host.page(pp.ref) || jsonb_build_object('ref', pp.ref) order by pp.added_at)
                         from crosstabs.poll_pages pp where pp.poll_id = p.id), '[]'),
    'posted_by', case when p.as_ref is not null and p.author is not null and (crosstabs_host.is_moderator(me) or crosstabs.can_manage(p, me)) then crosstabs_host.person(p.author) end,
    'options', (select jsonb_agg(jsonb_build_object('idx', o.idx, 'label', o.label, 'ref', o.ref, 'other', o.is_other) order by o.idx) from crosstabs.options o where o.poll_id = p.id),
    'total', case when crosstabs.totals_ok(me) then (select count(*) from crosstabs.votes v where v.poll_id = p.id) end,
    'counts', case when crosstabs.totals_ok(me) then
       (select jsonb_agg(jsonb_build_object('idx', o.idx, 'n', (select count(*) from crosstabs.votes v where v.poll_id = p.id and v.idx = o.idx)) order by o.idx)
          from crosstabs.options o where o.poll_id = p.id) end,
    'my_vote', (select v.idx from crosstabs.votes v where v.poll_id = p.id and v.user_id = me),
    'my_other', (select x.text from crosstabs.other_text x where x.poll_id = p.id and x.user_id = me),
    'my_history', (select jsonb_agg(jsonb_build_object('idx', h.idx, 'at', h.at) order by h.at) from crosstabs.vote_history h where h.poll_id = p.id and h.user_id = me),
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

-- ---------- voting (with Other) ----------
drop function if exists public.ct_vote(text, int);
create or replace function public.ct_vote(p_short text, p_idx int, p_other text default null) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls; cur int; isoth boolean; w text := btrim(coalesce(p_other, ''));
begin
  if not crosstabs_host.can_vote(me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  select * into p from crosstabs.polls where short = lower(btrim(p_short)) and not hidden;
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if p.correct is not null then raise exception 'ct_closed' using errcode = 'P0001'; end if;
  select is_other into isoth from crosstabs.options where poll_id = p.id and idx = p_idx;
  if isoth is null then raise exception 'ct_option' using errcode = 'P0001'; end if;
  if isoth then
    if char_length(w) < 2 or char_length(w) > 40 then raise exception 'ct_other' using errcode = 'P0001'; end if;
    if not crosstabs_host.text_ok(w) then raise exception 'ct_text' using errcode = 'P0001'; end if;
    insert into crosstabs.other_text (poll_id, user_id, text) values (p.id, me, w)
    on conflict (poll_id, user_id) do update set text = excluded.text, at = now();
  else
    delete from crosstabs.other_text where poll_id = p.id and user_id = me;
  end if;
  select idx into cur from crosstabs.votes where poll_id = p.id and user_id = me;
  if cur is distinct from p_idx then
    insert into crosstabs.votes (poll_id, user_id, idx) values (p.id, me, p_idx)
    on conflict (poll_id, user_id) do update set idx = excluded.idx, updated_at = now();
    insert into crosstabs.vote_history (poll_id, user_id, idx) values (p.id, me, p_idx);
  end if;
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_vote(text, int, text) from public, anon;
grant execute on function public.ct_vote(text, int, text) to authenticated;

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
            join crosstabs.options o on o.poll_id = v.poll_id and o.idx = v.idx and o.is_other
           where x.poll_id = p.id group by lower(x.text)) g;
  return r;
end $$;
revoke execute on function public.ct_others(text) from public, anon;
grant execute on function public.ct_others(text) to authenticated;

-- ---------- creating (with Other) ----------
drop function if exists public.ct_create(text, text, jsonb, boolean, text, int, text, text, text);
create or replace function public.ct_create(p_question text, p_note text, p_options jsonb, p_has_answer boolean default false,
                                            p_kind text default 'choice', p_scale_max int default null, p_low text default '', p_high text default '',
                                            p_as text default null, p_other boolean default false)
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
  if jsonb_typeof(p_options) <> 'array' or jsonb_array_length(p_options) < (case when coalesce(p_other, false) then 1 else 2 end)
     or jsonb_array_length(p_options) + (case when coalesce(p_other, false) then 1 else 0 end) > mx then
    raise exception 'ct_options' using errcode = 'P0001'; end if;
  sh := crosstabs.new_short();
  insert into crosstabs.polls (short, author, question, note, has_answer, as_ref) values (sh, me, q, n, coalesce(p_has_answer, false), p_as) returning id into pid;
  for o in select * from jsonb_array_elements(p_options) loop
    lbl := btrim(coalesce(o->>'label', '')); rf := nullif(btrim(coalesce(o->>'ref', '')), '');
    if rf is not null then lbl := coalesce(crosstabs_host.ref_label(rf), ''); if lbl = '' then raise exception 'ct_ref' using errcode = 'P0001'; end if; end if;
    if char_length(lbl) < 1 or char_length(lbl) > 80 then raise exception 'ct_option' using errcode = 'P0001'; end if;
    if rf is null and not crosstabs_host.text_ok(lbl) then raise exception 'ct_text' using errcode = 'P0001'; end if;
    if exists (select 1 from crosstabs.options where poll_id = pid and lower(label) = lower(lbl)) or (coalesce(p_other, false) and lower(lbl) = 'other') then
      raise exception 'ct_duplicate' using errcode = 'P0001'; end if;
    insert into crosstabs.options (poll_id, idx, label, ref) values (pid, i, lbl, rf);
    i := i + 1;
  end loop;
  if coalesce(p_other, false) then insert into crosstabs.options (poll_id, idx, label, is_other) values (pid, i, 'Other', true); end if;
  return sh;
end $$;
revoke execute on function public.ct_create(text, text, jsonb, boolean, text, int, text, text, text, boolean) from public, anon;
grant execute on function public.ct_create(text, text, jsonb, boolean, text, int, text, text, text, boolean) to authenticated;

-- ---------- editing answers (adds: add_other, promote; Other stays last) ----------
create or replace function public.ct_edit_option(p_short text, p_action text, p_idx int default null, p_label text default null, p_ref text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls; lbl text := btrim(coalesce(p_label, '')); rf text := nullif(btrim(coalesce(p_ref, '')), '');
        nx int; mx int := crosstabs_host.setting('max_options')::int; oi int;
begin
  select * into p from crosstabs.polls where short = lower(btrim(p_short));
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if not crosstabs.can_edit(p, me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  if p.kind <> 'choice' then raise exception 'ct_kind' using errcode = 'P0001'; end if;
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
        -- everyone whose Other write-in matches (any case) moves onto the new answer
        insert into crosstabs.vote_history (poll_id, user_id, idx)
          select v.poll_id, v.user_id, nx from crosstabs.votes v join crosstabs.other_text x on x.poll_id = v.poll_id and x.user_id = v.user_id
           where v.poll_id = p.id and v.idx = oi and lower(btrim(x.text)) = lower(btrim(coalesce(p_label, '')));
        update crosstabs.votes v set idx = nx, updated_at = now() from crosstabs.other_text x
         where x.poll_id = v.poll_id and x.user_id = v.user_id and v.poll_id = p.id and v.idx = oi and lower(btrim(x.text)) = lower(btrim(coalesce(p_label, '')));
        delete from crosstabs.other_text x where x.poll_id = p.id and lower(btrim(x.text)) = lower(btrim(coalesce(p_label, '')))
          and exists (select 1 from crosstabs.votes v where v.poll_id = x.poll_id and v.user_id = x.user_id and v.idx = nx);
      end if;
      perform crosstabs.other_last(p.id);
    end if;
  elsif p_action = 'remove' then
    if not exists (select 1 from crosstabs.options where poll_id = p.id and idx = p_idx) then raise exception 'ct_option' using errcode = 'P0001'; end if;
    if (select count(*) from crosstabs.options where poll_id = p.id and not is_other) <= (case when p_idx = oi then 1 else 2 end) then raise exception 'ct_options' using errcode = 'P0001'; end if;
    if p_idx = oi then delete from crosstabs.other_text where poll_id = p.id; end if;
    delete from crosstabs.votes where poll_id = p.id and idx = p_idx;
    delete from crosstabs.vote_history where poll_id = p.id and idx = p_idx;
    delete from crosstabs.options where poll_id = p.id and idx = p_idx;
    if p.correct = p_idx then update crosstabs.polls set correct = null, resolved_at = null, resolved_by = null where id = p.id; end if;
  else raise exception 'ct_action' using errcode = 'P0001';
  end if;
  update crosstabs.polls set edited_at = now() where id = p.id;
  select * into p from crosstabs.polls where id = p.id;
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_edit_option(text, text, int, text, text) from public, anon;
grant execute on function public.ct_edit_option(text, text, int, text, text) to authenticated;

-- ---------- takes ----------
-- write, change or (empty text) delete your take; needs a vote on the poll
create or replace function public.ct_take_set(p_short text, p_text text) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls; t text := btrim(coalesce(p_text, ''));
begin
  select * into p from crosstabs.polls where short = lower(btrim(p_short)) and not hidden;
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if t = '' then delete from crosstabs.takes where poll_id = p.id and user_id = me; return crosstabs.poll_json(p, me); end if;
  if not crosstabs_host.can_take(me) or p.takes_off then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  if not exists (select 1 from crosstabs.votes where poll_id = p.id and user_id = me) then raise exception 'ct_take_vote' using errcode = 'P0001'; end if;
  if char_length(t) < 2 or char_length(t) > 140 then raise exception 'ct_take_len' using errcode = 'P0001'; end if;
  if not crosstabs_host.text_ok(t) then raise exception 'ct_text' using errcode = 'P0001'; end if;
  if not exists (select 1 from crosstabs.takes where poll_id = p.id and user_id = me)
     and (select count(*) from crosstabs.takes where user_id = me and created_at > now() - interval '1 day') >= coalesce(crosstabs_host.setting('takes_per_day')::int, 20)
  then raise exception 'ct_too_many' using errcode = 'P0001'; end if;
  insert into crosstabs.takes (poll_id, user_id, text) values (p.id, me, t)
  on conflict (poll_id, user_id) do update set text = excluded.text, updated_at = now();
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_take_set(text, text) from public, anon;
grant execute on function public.ct_take_set(text, text) to authenticated;

-- the takes on a poll, most liked first; visitors get the top 3; editors also see hidden ones (marked)
create or replace function public.ct_takes(p_short text, p_limit int default 10, p_offset int default 0) returns jsonb
language sql stable security definer set search_path to '' as $$
  with me as (select (select auth.uid()) u), mod as (select crosstabs_host.is_moderator((select u from me)) m),
  p as (select * from crosstabs.polls where short = lower(btrim(p_short)) and not hidden),
  t as (select t.*, v.idx, (select count(*) from crosstabs.take_likes l where l.take_id = t.id) likes,
               not crosstabs.take_visible(t, (select u from me)) off
          from crosstabs.takes t join p on p.id = t.poll_id
          join crosstabs.votes v on v.poll_id = t.poll_id and v.user_id = t.user_id)
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'person', crosstabs_host.person(x.user_id), 'text', x.text,
            'answer', (select o.label from crosstabs.options o where o.poll_id = x.poll_id and o.idx = x.idx), 'idx', x.idx,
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

-- like, unlike, report a take; editors hide or show it
create or replace function public.ct_take_act(p_take uuid, p_action text) returns void
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); t crosstabs.takes;
begin
  if me is null or not crosstabs_host.can_vote(me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  select * into t from crosstabs.takes where id = p_take;
  if not found then raise exception 'ct_take' using errcode = 'P0001'; end if;
  if p_action = 'like' then
    if t.user_id = me then raise exception 'ct_own_take' using errcode = 'P0001'; end if;
    insert into crosstabs.take_likes (take_id, user_id) values (t.id, me) on conflict do nothing;
  elsif p_action = 'unlike' then delete from crosstabs.take_likes where take_id = t.id and user_id = me;
  elsif p_action = 'report' then
    if t.user_id = me then raise exception 'ct_own_take' using errcode = 'P0001'; end if;
    insert into crosstabs.take_reports (take_id, user_id) values (t.id, me) on conflict do nothing;
  elsif p_action in ('hide', 'show') then
    if not crosstabs_host.is_moderator(me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
    update crosstabs.takes set hidden = (p_action = 'hide') where id = t.id;
    if p_action = 'show' then delete from crosstabs.take_reports where take_id = t.id; end if;   -- an editor cleared it
  else raise exception 'ct_action' using errcode = 'P0001';
  end if;
end $$;
revoke execute on function public.ct_take_act(uuid, text) from public, anon;
grant execute on function public.ct_take_act(uuid, text) to authenticated;

-- a poll's managers or editors switch takes off (or on again)
create or replace function public.ct_takes_set(p_short text, p_on boolean) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls;
begin
  select * into p from crosstabs.polls where short = lower(btrim(p_short));
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if not crosstabs.can_edit(p, me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  update crosstabs.polls set takes_off = not coalesce(p_on, true) where id = p.id;
  select * into p from crosstabs.polls where id = p.id;
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_takes_set(text, boolean) from public, anon;
grant execute on function public.ct_takes_set(text, boolean) to authenticated;
