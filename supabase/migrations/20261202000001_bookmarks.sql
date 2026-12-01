-- The Dark Blue Book: Bookmarks (0.3.50; D, 2 Dec 2026)
-- Personal shortcuts for accepted members: bookmark an entry (person, team, organisation, club, event...) and open it
-- from My notes in one click, instead of searching for it every time. Lives on My notes for now; moves to the member
-- dashboard when that's built. Private to the member, like notes: nobody else reads them, editors included.
--
-- Offline, like notes: the app keeps bookmarks on the device and sends them when back online. So:
-- - one row per member and entry (the key), and writes are upserts on it: bookmarking twice never duplicates;
-- - removing a bookmark sets deleted_at, so it syncs; bookmarking again clears it;
-- - updated_at comes from the device and the latest change wins either way (an older copy arriving late is ignored);
-- - user_id and created_at can't be changed once set. Deleted with the account, or with the entry.

create table public.bookmarks (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  entity_id text not null references public.entities(id) on delete cascade,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  primary key (user_id, entity_id)
);
create index bookmarks_user on public.bookmarks(user_id, updated_at desc);

create or replace function public.bookmarks_guard() returns trigger
language plpgsql security definer set search_path to '' as $$
declare lim timestamptz := now() + interval '5 minutes';
begin
  if new.updated_at is null or new.updated_at > lim then new.updated_at := now(); end if;
  if tg_op = 'INSERT' then
    new.user_id := auth.uid();
    if new.created_at is null or new.created_at > lim then new.created_at := now(); end if;
    if (select count(*) from public.bookmarks where user_id = new.user_id and deleted_at is null) >= 1000 then
      raise exception 'too_many_bookmarks'; end if;
    return new;
  end if;
  -- an update: an older copy doesn't overwrite a newer one; who and when-first-made never change
  if new.updated_at < old.updated_at then return old; end if;
  new.user_id := old.user_id; new.entity_id := old.entity_id; new.created_at := old.created_at;
  return new;
end $$;
revoke all on function public.bookmarks_guard() from public, anon, authenticated;
create trigger bookmarks_guard before insert or update on public.bookmarks for each row execute function public.bookmarks_guard();

alter table public.bookmarks enable row level security;
create policy "own bookmarks read" on public.bookmarks for select to authenticated using (user_id = (select auth.uid()));
create policy "members write own bookmarks" on public.bookmarks for insert to authenticated
  with check (user_id = (select auth.uid()) and (select public.is_member()));
create policy "members update own bookmarks" on public.bookmarks for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()) and (select public.is_member()));
revoke all on public.bookmarks from anon;
grant select, insert, update on public.bookmarks to authenticated;

-- removed bookmarks are only kept until every device has caught up: cleared after 90 days (monthly, with notes)
create or replace function public.bookmarks_purge() returns int
language sql security definer set search_path to '' as $$
  with gone as (delete from public.bookmarks where deleted_at < now() - interval '90 days' returning 1) select count(*)::int from gone
$$;
revoke all on function public.bookmarks_purge() from public, anon, authenticated;
select cron.schedule('bookmarks-purge', '31 3 1 * *', 'select public.bookmarks_purge()');
