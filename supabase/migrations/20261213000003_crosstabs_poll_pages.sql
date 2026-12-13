-- Crosstabs: a poll can show on several pages (D, 13 Dec 2026: "Need the ability for the poll to show on multiple
-- profiles"), e.g. the Hong Kong round, the series and both finalists' teams. Replaces the single polls.page_ref.
-- Editors add and remove pages; the poll keeps its author. Pages are any entry but a person (crosstabs_host.page_ok).

create table if not exists crosstabs.poll_pages (
  poll_id uuid not null references crosstabs.polls(id) on delete cascade,
  ref text not null,
  added_at timestamptz not null default now(),
  added_by uuid references auth.users(id) on delete set null,
  primary key (poll_id, ref)
);
create index if not exists poll_pages_ref on crosstabs.poll_pages(ref);
revoke all on crosstabs.poll_pages from public, anon, authenticated;

insert into crosstabs.poll_pages (poll_id, ref) select id, page_ref from crosstabs.polls where page_ref is not null on conflict do nothing;

-- the poll as the caller sees it: 'pages' replaces 'page' / 'page_ref'
create or replace function crosstabs.poll_json(p crosstabs.polls, me uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object(
    'short', p.short, 'question', p.question, 'note', p.note, 'has_answer', p.has_answer,
    'kind', p.kind, 'low_label', p.low_label, 'high_label', p.high_label,
    'correct', p.correct, 'resolved_at', p.resolved_at, 'featured', p.featured_at is not null, 'hidden', p.hidden,
    'created_at', p.created_at, 'author', crosstabs.author_json(p), 'as_ref', p.as_ref, 'embed_on', p.embed_on,
    'pages', coalesce((select jsonb_agg(crosstabs_host.page(pp.ref) || jsonb_build_object('ref', pp.ref) order by pp.added_at)
                         from crosstabs.poll_pages pp where pp.poll_id = p.id), '[]'),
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
                       when 'by' then (p.as_ref is null and p.author = (select w from who)) or p.as_ref = (select pg from who)
                                   or exists (select 1 from crosstabs.poll_pages pp where pp.poll_id = p.id and pp.ref = (select pg from who))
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

create or replace function public.ct_person(p_person text) returns jsonb
language sql stable security definer set search_path to '' as $$
  with u as (select crosstabs_host.person_user(p_person) uid, case when p_person like 'e:%' then substr(p_person, 3) end pg)
  select jsonb_build_object(
    'made', coalesce((select jsonb_agg(jsonb_build_object('short', p.short, 'question', p.question, 'created_at', p.created_at) order by p.created_at desc)
                        from crosstabs.polls p where ((p.as_ref is null and p.author = (select uid from u)) or p.as_ref = (select pg from u)
                                                       or exists (select 1 from crosstabs.poll_pages pp where pp.poll_id = p.id and pp.ref = (select pg from u))) and not p.hidden), '[]'),
    'votes', case when crosstabs_host.can_see_results((select auth.uid())) then
               coalesce((select jsonb_agg(jsonb_build_object('short', p.short, 'question', p.question, 'answer', o.label, 'at', v.updated_at, 'kind', p.kind,
                                   'of', case when p.kind = 'scale' then (select count(*) from crosstabs.options x where x.poll_id = p.id) end,
                                   'right', case when p.correct is null then null else v.idx = p.correct end) order by v.updated_at desc)
                           from crosstabs.votes v join crosstabs.polls p on p.id = v.poll_id and not p.hidden
                           join crosstabs.options o on o.poll_id = p.id and o.idx = v.idx
                          where v.user_id = (select uid from u)), '[]') end)
$$;
grant execute on function public.ct_person(text) to anon, authenticated;

-- editors: show a poll on a page (p_on true) or take it off (false)
drop function if exists public.ct_assign(text, text);
create or replace function public.ct_assign(p_short text, p_ref text, p_on boolean default true) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls; r text := nullif(btrim(coalesce(p_ref, '')), '');
begin
  if not crosstabs_host.is_moderator(me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  select * into p from crosstabs.polls where short = lower(btrim(p_short));
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if r is null then raise exception 'ct_ref' using errcode = 'P0001'; end if;
  if coalesce(p_on, true) then
    if not crosstabs_host.page_ok(r) then raise exception 'ct_ref' using errcode = 'P0001'; end if;
    insert into crosstabs.poll_pages (poll_id, ref, added_by) values (p.id, r, me) on conflict do nothing;
  else
    delete from crosstabs.poll_pages where poll_id = p.id and ref = r;
  end if;
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_assign(text, text, boolean) from public, anon;
grant execute on function public.ct_assign(text, text, boolean) to authenticated;

drop index if exists crosstabs.polls_page;
alter table crosstabs.polls drop column if exists page_ref;
