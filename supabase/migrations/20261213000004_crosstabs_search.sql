-- Crosstabs: search (D, 13 Dec 2026). ct_list gets the kind 'search': p_person is the search text (2+ characters),
-- matched against questions and answers, open and closed polls, newest first.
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
