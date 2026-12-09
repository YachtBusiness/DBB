-- Community editors (D, 9 Dec 2026). Spec: project doc claude/community-editors.md.
-- Trusted members, appointed by the owner, who add historical context to the book wiki-style.
-- They can edit entries and links and add links between existing entries. They can't create entries or delete
-- anything (deletions go through Report an error), and can't touch anything owned or managed: a member's own entry,
-- an organisation someone has claimed, or links involving either (or links a member added themselves).
-- No source needed: a change made without one is sourced "Community editor".
-- Being made a community editor gives 12 months of free paid access. No points.
-- They are NOT editors: is_editor() stays false for them, so no Editor dashboard and no editor RLS.
-- All their writes go through the security-definer functions below; the audit log records who changed what.

create table if not exists public.community_editors (
  user_id uuid primary key references auth.users(id) on delete cascade,
  added_by uuid,
  added_at timestamptz not null default now()
);
alter table public.community_editors enable row level security;
create policy "own row, or editors read all" on public.community_editors for select to authenticated
  using (user_id = (select auth.uid()) or (select public.is_editor()));

create or replace function public.is_community_editor() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.community_editors c
                 join public.members m on m.user_id = c.user_id and m.status = 'member'
                 where c.user_id = (select auth.uid()));
$$;

-- owned or managed: a member's own entry, or an organisation with owners or managers
create or replace function public.ce_locked(p_entity text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.members where entity_id = p_entity and status = 'member')
      or exists (select 1 from public.org_roles where entity_id = p_entity);
$$;

create or replace function public.ce_locked_ids() returns setof text
language sql stable security definer set search_path = '' as $$
  select entity_id from public.members where status = 'member' and entity_id is not null
     and (public.is_community_editor() or public.is_editor())
  union
  select entity_id from public.org_roles where (public.is_community_editor() or public.is_editor());
$$;

create or replace function public.ce_guard() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_community_editor() then raise exception 'not_community_editor' using errcode = '42501'; end if;
  -- flood brake: 300 changes a day
  if (select count(*) from public.audit_log where changed_by = (select auth.uid())
        and changed_at > now() - interval '24 hours' and table_name in ('entities','links')) >= 300 then
    raise exception 'ce_daily_limit' using errcode = 'P0001';
  end if;
end $$;

create or replace function public.ce_update_entity(p_id text, p_name text, p_note text, p_country text,
  p_sectors text[], p_media_tags text[], p_start date, p_end date, p_provisional boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare e public.entities;
begin
  perform public.ce_guard();
  select * into e from public.entities where id = p_id and status = 'curated';
  if not found then raise exception 'ce_not_found' using errcode = 'P0001'; end if;
  if public.ce_locked(p_id) then raise exception 'ce_locked' using errcode = 'P0001'; end if;
  if coalesce(btrim(p_name), '') = '' then raise exception 'ce_no_name' using errcode = 'P0001'; end if;
  update public.entities set
    name = btrim(p_name),
    note = coalesce(p_note, ''),
    country = upper(coalesce(p_country, '')),
    sectors = case when e.type in ('org','person') then coalesce(p_sectors, '{}') else e.sectors end,
    media_tags = case when e.type in ('org','person') then coalesce(p_media_tags, '{}') else e.media_tags end,
    start_date = case when e.type = 'event' then p_start else e.start_date end,
    end_date = case when e.type = 'event' then (case when p_start is null then null else p_end end) else e.end_date end,
    dates_provisional = case when e.type = 'event' then (p_start is not null and coalesce(p_provisional, false)) else e.dates_provisional end
  where id = p_id;
end $$;

-- add (p_id null) or edit a link; returns the link id
create or replace function public.ce_save_link(p_id text, p_from text, p_to text, p_role text, p_cat text,
  p_context text, p_start text, p_end text, p_source text, p_note text) returns text
language plpgsql security definer set search_path = '' as $$
declare l public.links; src text; nid text;
begin
  perform public.ce_guard();
  if coalesce(btrim(p_role), '') = '' then raise exception 'ce_no_role' using errcode = 'P0001'; end if;
  if (select count(*) from public.entities where id in (p_from, p_to) and status = 'curated') < 2 then
    raise exception 'ce_not_found' using errcode = 'P0001'; end if;
  if nullif(p_context, '') is not null and not exists (select 1 from public.entities where id = p_context and status = 'curated') then
    raise exception 'ce_not_found' using errcode = 'P0001'; end if;
  if public.ce_locked(p_from) or public.ce_locked(p_to) then raise exception 'ce_locked' using errcode = 'P0001'; end if;
  src := coalesce(nullif(btrim(p_source), ''), 'Community editor');
  if p_id is not null then
    select * into l from public.links where id = p_id and status = 'curated';
    if not found then raise exception 'ce_not_found' using errcode = 'P0001'; end if;
    if l.origin = 'member' or public.ce_locked(l.from_id) or public.ce_locked(l.to_id) then
      raise exception 'ce_locked' using errcode = 'P0001'; end if;
    update public.links set from_id = p_from, to_id = p_to, role = btrim(p_role), cat = p_cat,
      context_id = nullif(p_context, ''), start_date = coalesce(p_start, ''), end_date = coalesce(p_end, ''),
      source = src, note = coalesce(p_note, '')
    where id = p_id;
    return p_id;
  end if;
  insert into public.links (from_id, to_id, role, cat, context_id, start_date, end_date, source, note, origin, created_by)
  values (p_from, p_to, btrim(p_role), p_cat, nullif(p_context, ''), coalesce(p_start, ''), coalesce(p_end, ''),
          src, coalesce(p_note, ''), 'editorial', (select auth.uid()))
  returning id into nid;
  return nid;
end $$;

-- the owner makes a member a community editor (or not); being made one gives 12 months' free paid access
create or replace function public.set_community_editor(p_user uuid, p_on boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_owner() then raise exception 'not_owner' using errcode = '42501'; end if;
  if p_on then
    if not exists (select 1 from public.members where user_id = p_user and status = 'member') then
      raise exception 'ce_not_member' using errcode = 'P0001'; end if;
    if exists (select 1 from public.editors where user_id = p_user) then
      raise exception 'ce_is_editor' using errcode = 'P0001'; end if;
    insert into public.community_editors (user_id, added_by) values (p_user, (select auth.uid()))
      on conflict (user_id) do nothing;
    update public.members set comp = true, comp_until = (current_date + interval '12 months')::date, updated_at = now()
      where user_id = p_user and not (comp and coalesce(comp_until, current_date) >= current_date);
    perform public.sync_member_tier(p_user);
  else
    delete from public.community_editors where user_id = p_user;
  end if;
end $$;

-- editors: who the community editors are and how much each has done (entries and links touched, each counted once)
create or replace function public.community_editor_board() returns table (user_id uuid, name text, entity_id text,
  added_at timestamptz, entries bigint, links bigint, last_change timestamptz)
language sql stable security definer set search_path = '' as $$
  select c.user_id, m.name, m.entity_id, c.added_at,
         count(distinct a.row_id) filter (where a.table_name = 'entities'),
         count(distinct a.row_id) filter (where a.table_name = 'links'),
         max(a.changed_at)
  from public.community_editors c
  join public.members m on m.user_id = c.user_id
  left join public.audit_log a on a.changed_by = c.user_id and a.changed_at >= c.added_at
       and a.table_name in ('entities','links') and a.action in ('INSERT','UPDATE')
  where public.is_editor()
  group by c.user_id, m.name, m.entity_id, c.added_at
  order by count(distinct a.row_id) desc, c.added_at;
$$;

revoke execute on function public.is_community_editor() from public, anon;
revoke execute on function public.ce_locked(text) from public, anon, authenticated;
revoke execute on function public.ce_guard() from public, anon, authenticated;
revoke execute on function public.ce_locked_ids() from public, anon;
revoke execute on function public.ce_update_entity(text,text,text,text,text[],text[],date,date,boolean) from public, anon;
revoke execute on function public.ce_save_link(text,text,text,text,text,text,text,text,text,text) from public, anon;
revoke execute on function public.set_community_editor(uuid,boolean) from public, anon;
revoke execute on function public.community_editor_board() from public, anon;
grant execute on function public.is_community_editor() to authenticated;
grant execute on function public.ce_locked_ids() to authenticated;
grant execute on function public.ce_update_entity(text,text,text,text,text[],text[],date,date,boolean) to authenticated;
grant execute on function public.ce_save_link(text,text,text,text,text,text,text,text,text,text) to authenticated;
grant execute on function public.set_community_editor(uuid,boolean) to authenticated;
grant execute on function public.community_editor_board() to authenticated;
