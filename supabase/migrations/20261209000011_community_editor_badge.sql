-- Community editors follow-up (D, 9 Dec 2026).
-- 1. Free paid access is given only to members who don't already pay (Founding, or yearly active). D made a Founding
--    member a community editor and the 12 months' free access was pointless.
-- 2. The role is public: a "Community editor" badge on the member's profile, seen by everyone.
-- 3. One-off: C Seaton Bond (Founding member) was given free access by the first version; switched back off.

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
    -- free access only for members who don't already pay
    if not exists (select 1 from public.billing b where b.user_id = p_user
                   and ((b.plan = 'founding' and b.status = 'paid')
                        or (b.plan = 'yearly' and b.status in ('active','trialing','past_due')))) then
      update public.members set comp = true, comp_until = (current_date + interval '12 months')::date, updated_at = now()
        where user_id = p_user and not (comp and coalesce(comp_until, current_date) >= current_date);
      perform public.sync_member_tier(p_user);
    end if;
  else
    delete from public.community_editors where user_id = p_user;
  end if;
end $$;

-- the community editors' entries and since when, for the public badge
create or replace function public.community_editor_badges() returns table (entity_id text, since timestamptz)
language sql stable security definer set search_path = '' as $$
  select m.entity_id, c.added_at from public.community_editors c
  join public.members m on m.user_id = c.user_id and m.status = 'member'
  join public.entities e on e.id = m.entity_id and e.status = 'curated';
$$;
revoke execute on function public.community_editor_badges() from public;
grant execute on function public.community_editor_badges() to anon, authenticated;

-- one-off fix on live: Founding members made community editors before this change lose the pointless free access
update public.members m set comp = false, comp_until = null, updated_at = now()
  from public.community_editors c, public.billing b
  where c.user_id = m.user_id and b.user_id = m.user_id and b.plan = 'founding' and b.status = 'paid'
    and m.comp and m.comp_until = ((c.added_at at time zone 'UTC')::date + interval '12 months')::date;
select public.sync_member_tier(c.user_id) from public.community_editors c;
