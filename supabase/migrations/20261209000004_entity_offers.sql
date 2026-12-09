-- D, 9 Dec 2026: organisations (and teams, clubs, events) have their own "Offering" and "Looking for" statements,
-- written by the entry's owners and managers, or editors. A person's statements show on their own entry only, not on
-- the entity their role is with. Same table: a statement is on a role link (a person's) or on an entity (its own).
alter table public.role_offers alter column link_id drop not null;
alter table public.role_offers add column if not exists entity_id text references public.entities(id) on delete cascade;
alter table public.role_offers drop constraint if exists role_offers_on_one;
alter table public.role_offers add constraint role_offers_on_one check ((link_id is null) <> (entity_id is null));
create index if not exists role_offers_entity on public.role_offers (entity_id);

-- a person's own: unchanged, but can't touch an entity's statement
create or replace function public.offer_save(p_id uuid, p_link text, p_kind text, p_category text, p_detail text default '')
returns uuid language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); pid text := public.my_member_entity(); l public.links; d text := btrim(coalesce(p_detail, '')); oid uuid;
begin
  if pid is null then raise exception 'not_member' using errcode = '42501'; end if;
  select * into l from public.links where id = p_link;
  if l.id is null or (l.from_id <> pid and l.to_id <> pid) then raise exception 'offer_not_your_role' using errcode = 'P0001'; end if;
  if coalesce(l.end_date, '') <> '' and coalesce(substring(l.end_date from '^\d{4}')::int, 0) < extract(year from current_date)
    then raise exception 'offer_role_ended' using errcode = 'P0001'; end if;
  perform public.offer_check(p_kind, p_category, d);
  if p_id is null then
    if (select count(*) from public.role_offers where user_id = me and link_id is not null) >= 30 then raise exception 'offer_limit' using errcode = 'P0001'; end if;
    if exists (select 1 from public.role_offers where user_id = me and link_id = p_link and kind = p_kind and category = p_category)
      then raise exception 'offer_exists' using errcode = 'P0001'; end if;
    insert into public.role_offers (user_id, link_id, kind, category, detail) values (me, p_link, p_kind, p_category, d) returning id into oid;
    return oid;
  end if;
  update public.role_offers set link_id = p_link, kind = p_kind, category = p_category, detail = d, updated_at = now()
   where id = p_id and user_id = me and link_id is not null returning id into oid;
  if oid is null then raise exception 'offer_not_yours' using errcode = 'P0001'; end if;
  return oid;
end $$;

create or replace function public.offer_check(p_kind text, p_category text, d text)
returns void language plpgsql immutable set search_path to '' as $$
begin
  if p_kind not in ('offer', 'seek') then raise exception 'offer_kind' using errcode = 'P0001'; end if;
  if p_category not in ('jobs', 'crew', 'consulting', 'coaching', 'sponsorship', 'sponsor_intros', 'investment', 'suppliers',
    'media', 'events', 'hospitality', 'other') then raise exception 'offer_category' using errcode = 'P0001'; end if;
  if char_length(d) > 160 then raise exception 'offer_detail_long' using errcode = 'P0001'; end if;
  if p_category = 'other' and char_length(d) < 3 then raise exception 'offer_detail_needed' using errcode = 'P0001'; end if;
  if not public.member_text_ok(d) then raise exception 'member_text_link' using errcode = 'P0001'; end if;
end $$;

-- an entity's own: its owners and managers (claimed organisations), or editors; not for people
create or replace function public.entity_offer_save(p_id uuid, p_entity text, p_kind text, p_category text, p_detail text default '')
returns uuid language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); d text := btrim(coalesce(p_detail, '')); ent text := p_entity; oid uuid;
begin
  if p_id is not null then select entity_id into ent from public.role_offers where id = p_id; end if;
  if ent is null or not exists (select 1 from public.entities where id = ent and type <> 'person') then raise exception 'offer_entity' using errcode = 'P0001'; end if;
  if not public.can_edit_org(ent) then raise exception 'offer_not_yours' using errcode = '42501'; end if;
  perform public.offer_check(p_kind, p_category, d);
  if p_id is null then
    if (select count(*) from public.role_offers where entity_id = ent) >= 30 then raise exception 'offer_limit' using errcode = 'P0001'; end if;
    if exists (select 1 from public.role_offers where entity_id = ent and kind = p_kind and category = p_category)
      then raise exception 'offer_exists' using errcode = 'P0001'; end if;
    insert into public.role_offers (user_id, entity_id, kind, category, detail) values (me, ent, p_kind, p_category, d) returning id into oid;
    return oid;
  end if;
  update public.role_offers set kind = p_kind, category = p_category, detail = d, updated_at = now() where id = p_id returning id into oid;
  return oid;
end $$;

-- remove: its author, an editor, or (an entity's) its owners and managers
create or replace function public.offer_remove(p_id uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  delete from public.role_offers o where o.id = p_id and (o.user_id = (select auth.uid()) or public.is_editor()
    or (o.entity_id is not null and public.can_edit_org(o.entity_id)));
  if not found then raise exception 'offer_not_yours' using errcode = 'P0001'; end if;
end $$;

revoke all on function public.offer_check(text, text, text), public.entity_offer_save(uuid, text, text, text, text) from public, anon;
grant execute on function public.entity_offer_save(uuid, text, text, text, text) to authenticated;
