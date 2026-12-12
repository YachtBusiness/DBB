-- The Dark Blue Book: I'm a fan (D, 12 Dec 2026). Spec: claude.ai project doc claude/fans-profiles-crosstabs.md.
-- Feature 3 of three (I'm a fan, enhanced profiles, crosstabs), built first: it gives crosstabs its fan groups.
-- - Readers (confirmed) and accepted members tick "I'm a fan" on any curated entry: athletes, teams, events, sponsors,
--   media outlets... Fan of more than one thing is fine. Not on your own entry.
-- - Always public (D: "If you aren't willing to say you're a fan in public, you're not a fan"). Signed-in readers,
--   members and editors see who the fans are; logged-out visitors see the count only, like link details.
-- - One row per account and entry; unticking deletes the row. created_at is "fan since".
-- - Deleted with the account or the entry. Never changes entries or links. No points (for now).

create table public.fans (
  user_id uuid not null references auth.users(id) on delete cascade,
  entity_id text not null references public.entities(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, entity_id)
);
create index fans_entity on public.fans(entity_id, created_at desc);

alter table public.fans enable row level security;
-- your own rows; every write goes through the functions below
create policy "own fans read" on public.fans for select to authenticated using (user_id = (select auth.uid()));
revoke all on public.fans from anon, authenticated;
grant select on public.fans to authenticated;

-- who counts as a fan: an accepted member or a confirmed reader (a row of someone in neither state is kept but not shown)
create or replace function public.fan_ok(p_user uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.members m where m.user_id = p_user and m.status = 'member')
      or exists (select 1 from public.readers r where r.user_id = p_user and r.status = 'reader')
$$;
revoke execute on function public.fan_ok(uuid) from public, anon, authenticated;

-- tick or untick
create or replace function public.fan_set(p_entity text, p_on boolean default true) returns void
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid());
begin
  if not coalesce(p_on, true) then
    delete from public.fans where user_id = me and entity_id = p_entity; return;
  end if;
  if not public.fan_ok(me) then raise exception 'fan_not_allowed' using errcode = '42501'; end if;
  if not exists (select 1 from public.entities where id = p_entity and status = 'curated') then
    raise exception 'fan_entity' using errcode = 'P0001'; end if;
  if p_entity is not distinct from public.my_member_entity() then raise exception 'fan_self' using errcode = 'P0001'; end if;
  if not exists (select 1 from public.fans where user_id = me and entity_id = p_entity)
     and (select count(*) from public.fans where user_id = me) >= 500 then
    raise exception 'too_many_fans' using errcode = 'P0001'; end if;
  insert into public.fans (user_id, entity_id) values (me, p_entity) on conflict do nothing;
end $$;
revoke execute on function public.fan_set(text, boolean) from public, anon;
grant execute on function public.fan_set(text, boolean) to authenticated;

-- counts for everyone, logged out included, so the count always matches the list
create or replace function public.fan_counts() returns table (entity_id text, n int)
language sql stable security definer set search_path to '' as $$
  select f.entity_id, count(*)::int from public.fans f where public.fan_ok(f.user_id) group by f.entity_id
$$;
grant execute on function public.fan_counts() to anon, authenticated;

-- an entry's fans, newest first, for signed-in readers, members and editors. Members link to their entry; readers
-- have no entry, so just their name. (Crosstabs will give everyone a page of their own.)
create or replace function public.fans_of(p_entity text)
returns table (entity_id text, name text, kind text, since timestamptz)
language sql stable security definer set search_path to '' as $$
  select pe.id, coalesce(m.name, r.name), case when m.user_id is not null then 'member' else 'reader' end, f.created_at
    from public.fans f
    left join public.members m on m.user_id = f.user_id and m.status = 'member'
    left join public.entities pe on pe.id = m.entity_id and pe.status = 'curated'
    left join public.readers r on r.user_id = f.user_id and r.status = 'reader'
   where f.entity_id = p_entity and (m.user_id is not null or r.user_id is not null)
     and (public.fan_ok((select auth.uid())) or public.is_editor())
   order by f.created_at desc
$$;
revoke execute on function public.fans_of(text) from public, anon;
grant execute on function public.fans_of(text) to authenticated;

-- what a member is a fan of, for their entry ("Fan of"), for signed-in readers, members and editors
create or replace function public.fan_of(p_person text)
returns table (entity_id text, since timestamptz)
language sql stable security definer set search_path to '' as $$
  select f.entity_id, f.created_at
    from public.fans f
    join public.members m on m.user_id = f.user_id and m.status = 'member' and m.entity_id = p_person
   where public.fan_ok((select auth.uid())) or public.is_editor()
   order by f.created_at
$$;
revoke execute on function public.fan_of(text) from public, anon;
grant execute on function public.fan_of(text) to authenticated;

-- for the organisation cards on an owner's or manager's Dashboard: total fans and new in the last 30 days
-- (counts are public anyway, so any signed-in account may ask)
create or replace function public.fan_stats(p_entities text[])
returns table (entity_id text, n int, n30 int)
language sql stable security definer set search_path to '' as $$
  select f.entity_id, count(*)::int, count(*) filter (where f.created_at > now() - interval '30 days')::int
    from public.fans f where f.entity_id = any(p_entities) and public.fan_ok(f.user_id)
   group by f.entity_id
$$;
revoke execute on function public.fan_stats(text[]) from public, anon;
grant execute on function public.fan_stats(text[]) to authenticated;
