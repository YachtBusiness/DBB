-- The Dark Blue Book: Notes and actions (0.3.49; spec agreed with D 30 Nov 2026, claude/notes-feature.md)
-- Private notes for accepted members: an idea, or an action with an optional due date and a Done tick, attached to
-- what was open when it was made (an entry, which includes events, or a job ad) or to nothing.
-- Private to the author: nobody else reads them, editors included, enforced here. Deleted with the account.
--
-- Offline (D, 30 Nov 2026): the app keeps notes on the device and sends them when back online. So:
-- - the id is made on the device (a retry never makes a duplicate) and writes are upserts on id;
-- - updated_at comes from the device: the latest edit wins (an older copy arriving late is ignored);
-- - deleting is a soft delete (deleted_at) so it syncs, and a deletion always beats an edit;
-- - user_id and created_at can't be changed once set.

create table public.notes (
  id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  entity_id text references public.entities(id) on delete set null,
  job_id uuid references public.jobs(id) on delete set null,
  ref_label text not null default '' check (char_length(ref_label) <= 200),
  title text not null default '' check (char_length(title) <= 200),
  body text not null default '' check (char_length(body) <= 5000),
  is_action boolean not null default false,
  due_date date,
  done_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  check (deleted_at is not null or btrim(title) <> '' or btrim(body) <> '')
);
create index notes_user on public.notes(user_id, updated_at desc);

-- accepted members only (applicants and visitors can't write notes)
create or replace function public.is_member() returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.members m where m.user_id = (select auth.uid()) and m.status = 'member')
$$;
revoke all on function public.is_member() from public, anon;
grant execute on function public.is_member() to authenticated;

create or replace function public.notes_guard() returns trigger
language plpgsql security definer set search_path to '' as $$
declare lim timestamptz := now() + interval '5 minutes';
begin
  if new.updated_at is null or new.updated_at > lim then new.updated_at := now(); end if;
  if tg_op = 'INSERT' then
    new.user_id := auth.uid();
    if new.created_at is null or new.created_at > lim then new.created_at := now(); end if;
    if (select count(*) from public.notes where user_id = new.user_id and deleted_at is null) >= 5000 then
      raise exception 'too_many_notes'; end if;
    return new;
  end if;
  -- an update: who and when-made never change; a deleted note stays deleted; an older copy doesn't overwrite a newer one
  if old.deleted_at is not null then return old; end if;
  if new.deleted_at is null and new.updated_at < old.updated_at then return old; end if;
  new.user_id := old.user_id; new.created_at := old.created_at;
  if new.deleted_at is not null then
    -- what was written goes when the note is deleted; only the tombstone stays, for other devices to pick up
    new.title := ''; new.body := ''; new.ref_label := ''; new.entity_id := null; new.job_id := null;
  end if;
  return new;
end $$;
revoke all on function public.notes_guard() from public, anon, authenticated;
create trigger notes_guard before insert or update on public.notes for each row execute function public.notes_guard();

alter table public.notes enable row level security;
create policy "own notes read" on public.notes for select to authenticated using (user_id = (select auth.uid()));
create policy "members write own notes" on public.notes for insert to authenticated
  with check (user_id = (select auth.uid()) and (select public.is_member()));
create policy "members update own notes" on public.notes for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()) and (select public.is_member()));
revoke all on public.notes from anon;
grant select, insert, update on public.notes to authenticated;

-- tombstones are only needed until every device has caught up: cleared after 90 days (monthly, with the other jobs)
create or replace function public.notes_purge() returns int
language sql security definer set search_path to '' as $$
  with gone as (delete from public.notes where deleted_at < now() - interval '90 days' returning 1) select count(*)::int from gone
$$;
revoke all on function public.notes_purge() from public, anon, authenticated;
select cron.schedule('notes-purge', '29 3 1 * *', 'select public.notes_purge()');
