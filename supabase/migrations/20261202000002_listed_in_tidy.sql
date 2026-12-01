-- The Dark Blue Book: "Listed in" placeholders tidy themselves away (D, 2 Dec 2026)
-- Entries that weren't connected to the main map were linked to The Dark Blue Book as "Listed in" (placeholder links,
-- role 'Listed in', to darkbluebook). Once an entry is connected to the map through real links, its placeholder has done
-- its job: after any link is added or changed, placeholders whose entry is reachable from The Dark Blue Book without
-- going through any placeholder are deleted (the audit log keeps them). Works for editors, the intake skill and
-- members adding roles alike. Remove-only: deleting real links never adds a placeholder back.

create or replace function public.listed_in_tidy() returns int
language plpgsql security definer set search_path to '' as $$
declare n int;
begin
  with recursive real_links as (
    select from_id a, to_id b from public.links where not (role = 'Listed in' and to_id = 'darkbluebook')
    union select to_id, from_id from public.links where not (role = 'Listed in' and to_id = 'darkbluebook')),
  reach(id) as (select 'darkbluebook'::text union select r.b from real_links r join reach on r.a = reach.id)
  delete from public.links l
   where l.role = 'Listed in' and l.to_id = 'darkbluebook' and l.from_id in (select id from reach);
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.listed_in_tidy() from public, anon, authenticated;

create or replace function public.listed_in_tidy_trg() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  if exists (select 1 from public.links where role = 'Listed in' and to_id = 'darkbluebook') then
    perform public.listed_in_tidy();
  end if;
  return null;
end $$;
revoke all on function public.listed_in_tidy_trg() from public, anon, authenticated;

-- statement level, after insert or update only (its own deletes don't fire it again)
create trigger links_listed_in_tidy after insert or update on public.links
  for each statement execute function public.listed_in_tidy_trg();
