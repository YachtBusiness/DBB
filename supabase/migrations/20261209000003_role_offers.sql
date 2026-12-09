-- D, 9 Dec 2026: "Offering" and "Looking for" on a member's roles (Small on the roadmap). Each statement sits on one role
-- link on the member's own entry (editor-added roles too), with a category and a short line. Member content: labelled,
-- never changes the link. Ends with the role (the app hides statements on ended roles). Deals happen off the platform.
-- First build: every accepted member (and editors) can read and write; to be gated for paid members later.
create table if not exists public.role_offers (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  link_id text not null references public.links(id) on delete cascade,
  kind text not null check (kind in ('offer', 'seek')),
  category text not null check (category in ('jobs', 'crew', 'consulting', 'coaching', 'sponsorship', 'sponsor_intros',
    'investment', 'suppliers', 'media', 'events', 'hospitality', 'other')),
  detail text not null default '' check (char_length(detail) <= 160),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists role_offers_link on public.role_offers (link_id);
create index if not exists role_offers_user on public.role_offers (user_id);
alter table public.role_offers enable row level security;
drop policy if exists "members and editors read offers" on public.role_offers;
create policy "members and editors read offers" on public.role_offers for select to authenticated
  using ((select public.is_member()) or (select public.is_editor()));
revoke all on public.role_offers from anon;
grant select on public.role_offers to authenticated;

-- add (p_id null) or change one statement. Own entry's current roles only.
create or replace function public.offer_save(p_id uuid, p_link text, p_kind text, p_category text, p_detail text default '')
returns uuid language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); pid text := public.my_member_entity(); l public.links; d text := btrim(coalesce(p_detail, '')); oid uuid;
begin
  if pid is null then raise exception 'not_member' using errcode = '42501'; end if;
  select * into l from public.links where id = p_link;
  if l.id is null or (l.from_id <> pid and l.to_id <> pid) then raise exception 'offer_not_your_role' using errcode = 'P0001'; end if;
  if coalesce(l.end_date, '') <> '' and coalesce(substring(l.end_date from '^\d{4}')::int, 0) < extract(year from current_date)
    then raise exception 'offer_role_ended' using errcode = 'P0001'; end if;
  if p_kind not in ('offer', 'seek') then raise exception 'offer_kind' using errcode = 'P0001'; end if;
  if p_category not in ('jobs', 'crew', 'consulting', 'coaching', 'sponsorship', 'sponsor_intros', 'investment', 'suppliers',
    'media', 'events', 'hospitality', 'other') then raise exception 'offer_category' using errcode = 'P0001'; end if;
  if char_length(d) > 160 then raise exception 'offer_detail_long' using errcode = 'P0001'; end if;
  if p_category = 'other' and char_length(d) < 3 then raise exception 'offer_detail_needed' using errcode = 'P0001'; end if;
  if not public.member_text_ok(d) then raise exception 'member_text_link' using errcode = 'P0001'; end if;
  if p_id is null then
    if (select count(*) from public.role_offers where user_id = me) >= 30 then raise exception 'offer_limit' using errcode = 'P0001'; end if;
    if exists (select 1 from public.role_offers where user_id = me and link_id = p_link and kind = p_kind and category = p_category)
      then raise exception 'offer_exists' using errcode = 'P0001'; end if;
    insert into public.role_offers (user_id, link_id, kind, category, detail) values (me, p_link, p_kind, p_category, d) returning id into oid;
    return oid;
  end if;
  update public.role_offers set link_id = p_link, kind = p_kind, category = p_category, detail = d, updated_at = now()
   where id = p_id and user_id = me returning id into oid;
  if oid is null then raise exception 'offer_not_yours' using errcode = 'P0001'; end if;
  return oid;
end $$;

-- remove one statement: its owner, or an editor
create or replace function public.offer_remove(p_id uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  delete from public.role_offers where id = p_id and (user_id = (select auth.uid()) or public.is_editor());
  if not found then raise exception 'offer_not_yours' using errcode = 'P0001'; end if;
end $$;

revoke all on function public.offer_save(uuid, text, text, text, text), public.offer_remove(uuid) from public, anon;
grant execute on function public.offer_save(uuid, text, text, text, text), public.offer_remove(uuid) to authenticated;
