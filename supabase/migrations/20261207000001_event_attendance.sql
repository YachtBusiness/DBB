-- The Dark Blue Book: event attendance (D, 7 Dec 2026). Spec: claude.ai project doc claude/event-attendance.md.
-- Paid only: paid members (members.tier = 'paid', paying or given free access) say they'll be at an event.
-- - One row per member and event. Unticking deletes the row ("planned to go but didn't").
-- - Attaches to editions, rounds and one-off events; never a series, and never an edition (or event) that has rounds:
--   there it goes on the rounds.
-- - Going or Was there is worked out from the event's dates in the app; nothing to store or schedule.
-- - shared = "Show my attendance to paid members" (off by default). Unshared rows are the member's private log-book:
--   nobody else reads them, editors included, and they aren't counted.
-- - Optional capacity: one of the member's own role links (link_id) or a short line of text. A role at the event itself
--   is added through member_add_role (the member-role flow) and then passed here as link_id.
-- - Kept indefinitely; deleted with the account or the event. Lapsed members: parked (D, 7 Dec 2026); for now their
--   shared rows stay listed and counted as long as they're still an accepted member.
-- Never changes entries or links.

create table public.event_attendance (
  user_id uuid not null references auth.users(id) on delete cascade,
  event_id text not null references public.entities(id) on delete cascade,
  link_id text references public.links(id) on delete set null,
  capacity text not null default '',
  shared boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, event_id)
);
create index event_attendance_event on public.event_attendance(event_id) where shared;

alter table public.event_attendance enable row level security;
-- members read their own rows (the log-book); every write goes through the functions below
create policy "own attendance read" on public.event_attendance for select to authenticated using (user_id = (select auth.uid()));
revoke all on public.event_attendance from anon, authenticated;
grant select on public.event_attendance to authenticated;

-- is the caller a paid member?
create or replace function public.is_paid_member() returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.members m where m.user_id = (select auth.uid()) and m.status = 'member' and m.tier = 'paid')
$$;
revoke execute on function public.is_paid_member() from public, anon;
grant execute on function public.is_paid_member() to authenticated;

-- can this event take attendance? editions, rounds and one-off events, unless they have rounds of their own
create or replace function public.attendance_event_ok(p_event text) returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.entities e where e.id = p_event and e.status = 'curated' and e.type = 'event'
                   and e.level in ('edition', 'round', 'event'))
     and not exists (select 1 from public.links l join public.entities c on c.id = l.from_id
                      where l.to_id = p_event and c.type = 'event' and c.level = 'round'
                        and lower(btrim(l.role)) in ('round of', 'edition of', 'stage of', 'leg of', 'part of'))
$$;
revoke execute on function public.attendance_event_ok(text) from public, anon;
grant execute on function public.attendance_event_ok(text) to authenticated;

-- tick or change attendance
create or replace function public.attendance_set(p_event text, p_shared boolean default false,
                                                 p_link text default null, p_capacity text default '')
returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); pid text := public.my_member_entity(); cap text := btrim(coalesce(p_capacity, ''));
        lnk text := nullif(btrim(coalesce(p_link, '')), '');
begin
  if not public.is_paid_member() then raise exception 'not_paid' using errcode = '42501'; end if;
  if not public.attendance_event_ok(p_event) then raise exception 'attendance_event' using errcode = 'P0001'; end if;
  if lnk is not null and not exists (select 1 from public.links where id = lnk and from_id = pid) then
    raise exception 'attendance_link' using errcode = 'P0001'; end if;
  if lnk is not null then cap := ''; end if;
  if length(cap) > 120 then raise exception 'attendance_capacity' using errcode = 'P0001'; end if;
  if not public.member_text_ok(cap) then raise exception 'member_text_link' using errcode = 'P0001'; end if;
  if not exists (select 1 from public.event_attendance where user_id = me and event_id = p_event)
     and (select count(*) from public.event_attendance where user_id = me) >= 2000 then
    raise exception 'too_many_events' using errcode = 'P0001'; end if;
  insert into public.event_attendance (user_id, event_id, link_id, capacity, shared)
  values (me, p_event, lnk, cap, coalesce(p_shared, false))
  on conflict (user_id, event_id) do update
    set link_id = excluded.link_id, capacity = excluded.capacity, shared = excluded.shared, updated_at = now();
end $$;
revoke execute on function public.attendance_set(text, boolean, text, text) from public, anon;
grant execute on function public.attendance_set(text, boolean, text, text) to authenticated;

-- untick: always allowed for your own row, paid or not
create or replace function public.attendance_remove(p_event text) returns void
language sql security definer set search_path to '' as $$
  delete from public.event_attendance where user_id = (select auth.uid()) and event_id = p_event
$$;
revoke execute on function public.attendance_remove(text) from public, anon;
grant execute on function public.attendance_remove(text) to authenticated;

-- who's going: shared attendance of accepted members, for paid members and editors only (everyone else gets nothing)
-- newest first (the app shows the last 5, with +N more and a search; D, 7 Dec 2026)
create or replace function public.attendance_who(p_event text)
returns table (entity_id text, name text, role text, role_of text, capacity text, created_at timestamptz)
language sql stable security definer set search_path to '' as $$
  select m.entity_id, m.name, l.role, l.to_id, a.capacity, a.created_at
    from public.event_attendance a
    join public.members m on m.user_id = a.user_id and m.status = 'member'
    join public.entities pe on pe.id = m.entity_id and pe.status = 'curated'
    left join public.links l on l.id = a.link_id
   where a.event_id = p_event and a.shared
     and (public.is_paid_member() or public.is_editor())
   order by a.created_at desc
$$;
revoke execute on function public.attendance_who(text) from public, anon;
grant execute on function public.attendance_who(text) to authenticated;

-- counts for everyone, logged out included: shared attendance only, so the count always matches the list
create or replace function public.attendance_counts() returns table (event_id text, n int)
language sql stable security definer set search_path to '' as $$
  select a.event_id, count(*)::int
    from public.event_attendance a
    join public.members m on m.user_id = a.user_id and m.status = 'member'
   where a.shared
   group by a.event_id
$$;
grant execute on function public.attendance_counts() to anon, authenticated;

-- events a member has shared that they're attending, for their profile (D, 7 Dec 2026): paid members and editors only.
-- The app shows the upcoming ones under the person's roles ("Will be attending").
create or replace function public.attendance_of(p_entity text)
returns table (event_id text, role text, role_of text, capacity text)
language sql stable security definer set search_path to '' as $$
  select a.event_id, l.role, l.to_id, a.capacity
    from public.event_attendance a
    join public.members m on m.user_id = a.user_id and m.status = 'member' and m.entity_id = p_entity
    left join public.links l on l.id = a.link_id
   where a.shared and (public.is_paid_member() or public.is_editor())
$$;
revoke execute on function public.attendance_of(text) from public, anon;
grant execute on function public.attendance_of(text) to authenticated;
