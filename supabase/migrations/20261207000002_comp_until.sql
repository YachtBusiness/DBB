-- Free paid access for 12 months (D, 7 Dec 2026), like a yearly subscription instead of for life.
-- Give free access sets members.comp_until to 12 months from the day it's given. Until then it counts as paid; after
-- it, a daily job switches it off (comp false; comp_until kept as the date it ended) and paid features switch off,
-- the same as a yearly subscription that isn't renewed. An editor can give it again for another 12 months.
-- What else happens when it ends (a reminder, lapsed-member treatment) is to be decided later (D, 7 Dec 2026).
-- Free access already given before this change runs 12 months from today.

alter table public.members add column comp_until date;
update public.members set comp_until = (current_date + interval '12 months')::date where comp and comp_until is null;

create or replace function public.sync_member_tier(p_user uuid) returns text
language plpgsql security definer set search_path to '' as $$
declare t text;
begin
  select case when (m.comp and (m.comp_until is null or m.comp_until >= current_date))
              or (b.plan = 'founding' and b.status = 'paid')
              or (b.plan = 'yearly' and b.status in ('active', 'trialing', 'past_due'))
         then 'paid' else 'free' end
    into t
    from public.members m left join public.billing b on b.user_id = m.user_id
   where m.user_id = p_user;
  if t is null then return null; end if;
  update public.members set tier = t, updated_at = now() where user_id = p_user and tier is distinct from t;
  return t;
end $$;

create or replace function public.set_member_tier(p_user uuid, p_tier text) returns text
language plpgsql security definer set search_path to '' as $$
begin
  if not public.is_editor() then raise exception 'not_editor' using errcode = '42501'; end if;
  if p_tier not in ('free', 'paid') then raise exception 'bad_tier' using errcode = 'P0001'; end if;
  update public.members
     set comp = (p_tier = 'paid'),
         comp_until = case when p_tier = 'paid' then (current_date + interval '12 months')::date end,
         updated_at = now()
   where user_id = p_user and status = 'member';
  if not found then raise exception 'not_member' using errcode = 'P0001'; end if;
  return public.sync_member_tier(p_user);
end $$;

-- daily: free access whose 12 months are up is switched off
create or replace function public.comp_expire() returns int
language plpgsql security definer set search_path to '' as $$
declare u uuid; n int := 0;
begin
  for u in select user_id from public.members where comp and comp_until < current_date loop
    update public.members set comp = false, updated_at = now() where user_id = u;
    perform public.sync_member_tier(u);
    n := n + 1;
  end loop;
  return n;
end $$;
revoke execute on function public.comp_expire() from public, anon, authenticated;
select cron.schedule('comp-expire', '41 0 * * *', 'select public.comp_expire()');
