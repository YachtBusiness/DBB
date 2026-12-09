-- D, 9 Dec 2026: a member can start 5 new conversations from the Marketplace in any 24 hours (was 20; a Pro tier will
-- unlock more). Replies don't count. Editors see a flag on the Editor dashboard for anyone who has started 100 or more
-- in the last 30 days.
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
    values (p_offer, jsonb_build_object('kind', o.kind, 'category', o.category, 'detail', o.detail, 'link_id', o.link_id,
      'entity_id', o.entity_id, 'event_id', o.event_id), me, o.user_id, now()) returning id into tid;
  end if;
  perform public.msg_send(tid, b);
  return tid;
end $$;

-- editors: members who started p_min or more conversations in the last 30 days (counts only, no content)
create or replace function public.msg_heavy(p_min int default 100)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  if not public.is_editor() then raise exception 'not_editor' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(x order by (x->>'n')::int desc) from (
    select jsonb_build_object('name', m.name, 'entity_id', m.entity_id, 'n', count(*),
      'last', max(t.created_at)) x
    from public.msg_threads t join public.members m on m.user_id = t.starter
    where t.created_at > now() - interval '30 days'
    group by m.user_id, m.name, m.entity_id having count(*) >= greatest(coalesce(p_min, 100), 1)) s), '[]'::jsonb);
end $$;
revoke all on function public.msg_heavy(int) from public, anon;
grant execute on function public.msg_heavy(int) to authenticated;
