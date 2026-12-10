-- D, 10 Dec 2026: Marketplace statements get a short headline (required for new and changed ones, up to 80 characters);
-- the existing line becomes the description (optional, now up to 500). Additive: the 8-argument offer_save and
-- entity_offer_save stay (headline untouched) so the app before this change keeps working; the new 9-argument versions
-- take p_headline (no default, so a call is never ambiguous between the two).
alter table public.role_offers add column if not exists headline text not null default '' check (char_length(headline) <= 80);
alter table public.role_offers drop constraint if exists role_offers_detail_check;
alter table public.role_offers add constraint role_offers_detail_check check (char_length(detail) <= 500);

create or replace function public.offer_check(p_kind text, p_category text, d text, p_country text, p_place text, p_event text)
returns void language plpgsql stable set search_path to '' as $$
begin
  if not (public.is_paid_member() or public.is_editor()) then raise exception 'not_paid' using errcode = '42501'; end if;
  if p_kind not in ('offer', 'seek') then raise exception 'offer_kind' using errcode = 'P0001'; end if;
  if p_category not in ('jobs', 'crew', 'consulting', 'coaching', 'sponsorship', 'sponsor_intros', 'investment', 'suppliers',
    'media', 'events', 'hospitality', 'other') then raise exception 'offer_category' using errcode = 'P0001'; end if;
  if char_length(d) > 500 then raise exception 'offer_detail_long' using errcode = 'P0001'; end if;
  if not public.member_text_ok(d) or not public.member_text_ok(p_place) then raise exception 'member_text_link' using errcode = 'P0001'; end if;
  if p_country <> '' and p_country !~ '^[A-Z]{2,3}$' then raise exception 'offer_country' using errcode = 'P0001'; end if;
  if char_length(p_place) > 60 then raise exception 'offer_place_long' using errcode = 'P0001'; end if;
  if p_event is not null and not exists (select 1 from public.entities where id = p_event and type = 'event')
    then raise exception 'offer_event' using errcode = 'P0001'; end if;
end $$;
revoke all on function public.offer_check(text, text, text, text, text, text) from public, anon, authenticated;

create or replace function public.offer_headline_ok(h text)
returns void language plpgsql immutable set search_path to '' as $$
begin
  if char_length(h) < 3 then raise exception 'offer_headline_needed' using errcode = 'P0001'; end if;
  if char_length(h) > 80 then raise exception 'offer_headline_long' using errcode = 'P0001'; end if;
  if not public.member_text_ok(h) then raise exception 'member_text_link' using errcode = 'P0001'; end if;
end $$;
revoke all on function public.offer_headline_ok(text) from public, anon, authenticated;

create or replace function public.offer_save(p_id uuid, p_link text, p_kind text, p_category text, p_headline text, p_detail text default '',
  p_country text default '', p_place text default '', p_event text default null)
returns uuid language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); pid text := public.my_member_entity(); l public.links; d text := btrim(coalesce(p_detail, ''));
  h text := btrim(coalesce(p_headline, '')); c text := upper(btrim(coalesce(p_country, ''))); pl text := btrim(coalesce(p_place, ''));
  ev text := nullif(btrim(coalesce(p_event, '')), ''); oid uuid;
begin
  if pid is null then raise exception 'not_member' using errcode = '42501'; end if;
  select * into l from public.links where id = p_link;
  if l.id is null or (l.from_id <> pid and l.to_id <> pid) then raise exception 'offer_not_your_role' using errcode = 'P0001'; end if;
  if coalesce(l.end_date, '') <> '' and coalesce(substring(l.end_date from '^\d{4}')::int, 0) < extract(year from current_date)
    then raise exception 'offer_role_ended' using errcode = 'P0001'; end if;
  perform public.offer_check(p_kind, p_category, d, c, pl, ev);
  perform public.offer_headline_ok(h);
  if p_id is null then
    if (select count(*) from public.role_offers where user_id = me and link_id is not null) >= 30 then raise exception 'offer_limit' using errcode = 'P0001'; end if;
    if exists (select 1 from public.role_offers where user_id = me and link_id = p_link and kind = p_kind and category = p_category
      and event_id is not distinct from ev) then raise exception 'offer_exists' using errcode = 'P0001'; end if;
    insert into public.role_offers (user_id, link_id, kind, category, headline, detail, country, place, event_id)
      values (me, p_link, p_kind, p_category, h, d, c, pl, ev) returning id into oid;
    return oid;
  end if;
  update public.role_offers set link_id = p_link, kind = p_kind, category = p_category, headline = h, detail = d, country = c, place = pl,
    event_id = ev, updated_at = now() where id = p_id and user_id = me and link_id is not null returning id into oid;
  if oid is null then raise exception 'offer_not_yours' using errcode = 'P0001'; end if;
  return oid;
end $$;

create or replace function public.entity_offer_save(p_id uuid, p_entity text, p_kind text, p_category text, p_headline text, p_detail text default '',
  p_country text default '', p_place text default '', p_event text default null)
returns uuid language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); d text := btrim(coalesce(p_detail, '')); h text := btrim(coalesce(p_headline, '')); ent text := p_entity;
  c text := upper(btrim(coalesce(p_country, ''))); pl text := btrim(coalesce(p_place, '')); ev text := nullif(btrim(coalesce(p_event, '')), ''); oid uuid;
begin
  if p_id is not null then select entity_id into ent from public.role_offers where id = p_id; end if;
  if ent is null or not exists (select 1 from public.entities where id = ent and type <> 'person') then raise exception 'offer_entity' using errcode = 'P0001'; end if;
  if not public.can_edit_org(ent) then raise exception 'offer_not_yours' using errcode = '42501'; end if;
  perform public.offer_check(p_kind, p_category, d, c, pl, ev);
  perform public.offer_headline_ok(h);
  if p_id is null then
    if (select count(*) from public.role_offers where entity_id = ent) >= 30 then raise exception 'offer_limit' using errcode = 'P0001'; end if;
    if exists (select 1 from public.role_offers where entity_id = ent and kind = p_kind and category = p_category
      and event_id is not distinct from ev) then raise exception 'offer_exists' using errcode = 'P0001'; end if;
    insert into public.role_offers (user_id, entity_id, kind, category, headline, detail, country, place, event_id)
      values (me, ent, p_kind, p_category, h, d, c, pl, ev) returning id into oid;
    return oid;
  end if;
  update public.role_offers set kind = p_kind, category = p_category, headline = h, detail = d, country = c, place = pl, event_id = ev, updated_at = now()
   where id = p_id returning id into oid;
  return oid;
end $$;

revoke all on function public.offer_save(uuid, text, text, text, text, text, text, text, text),
  public.entity_offer_save(uuid, text, text, text, text, text, text, text, text) from public, anon;
grant execute on function public.offer_save(uuid, text, text, text, text, text, text, text, text),
  public.entity_offer_save(uuid, text, text, text, text, text, text, text, text) to authenticated;

-- conversations remember the headline too
create or replace function public.msg_start(p_offer uuid, p_body text)
returns uuid language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); o public.role_offers; tid uuid; b text := btrim(coalesce(p_body, ''));
begin
  if not public.is_member() then raise exception 'not_member' using errcode = '42501'; end if;
  if not (public.is_paid_member() or public.is_editor()) then raise exception 'msg_not_paid' using errcode = '42501'; end if;
  select * into o from public.role_offers where id = p_offer;
  if o.id is null then raise exception 'msg_offer_gone' using errcode = 'P0001'; end if;
  if o.user_id = me then raise exception 'msg_self' using errcode = 'P0001'; end if;
  if public.msg_blocked(me, o.user_id) then raise exception 'msg_blocked' using errcode = 'P0001'; end if;
  if char_length(b) < 1 or char_length(b) > 2000 then raise exception 'msg_body' using errcode = 'P0001'; end if;
  select id into tid from public.msg_threads where offer_id = p_offer and starter = me;
  if tid is null then
    if (select count(*) from public.msg_threads where starter = me and created_at > now() - interval '24 hours') >= 5
      then raise exception 'msg_start_limit' using errcode = 'P0001'; end if;
    insert into public.msg_threads (offer_id, about, starter, recipient, starter_read_at)
    values (p_offer, jsonb_build_object('kind', o.kind, 'category', o.category, 'headline', o.headline, 'detail', o.detail, 'link_id', o.link_id,
      'entity_id', o.entity_id, 'event_id', o.event_id), me, o.user_id, now()) returning id into tid;
  end if;
  perform public.msg_send(tid, b);
  return tid;
end $$;
