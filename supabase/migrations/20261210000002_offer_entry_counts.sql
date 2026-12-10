-- D, 10 Dec 2026: like event attendance, people who don't pay see how many Marketplace posts an entry has, not the posts.
-- Counts per entry and side, for everyone (logged out included). A person's posts count on their own entry
-- (the end of the role that is the poster's member entry); an organisation's, team's, club's or event's on that entry.
-- Ended roles don't count (same rule as offers_counts).
create or replace function public.offers_entry_counts()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('entity_id', entity_id, 'kind', kind, 'n', n)), '[]'::jsonb) from (
    select x.entity_id, x.kind, count(*) n from (
      select o.entity_id, o.kind from public.role_offers o where o.entity_id is not null
      union all
      select m.entity_id, o.kind from public.role_offers o
        join public.links l on l.id = o.link_id
        join public.members m on m.user_id = o.user_id and m.status = 'member' and m.entity_id in (l.from_id, l.to_id)
       where o.link_id is not null and (coalesce(l.end_date, '') = ''
         or coalesce(substring(l.end_date from '^\d{4}')::int, 0) >= extract(year from current_date))
    ) x group by 1, 2) y
$$;
revoke all on function public.offers_entry_counts() from public;
grant execute on function public.offers_entry_counts() to anon, authenticated;
