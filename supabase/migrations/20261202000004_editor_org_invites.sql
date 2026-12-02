-- 0.3.57 (D, 2 Dec 2026): editors invite people to manage an organisation and the role is granted outright: no claim
-- and no Accept step. A member gets the role at once; anyone else gets it when their application has been accepted
-- and they sign in (they then land on the organisation). Owners' invitations work as before.
-- Additive apart from replacing the two functions added earlier today (invite_manager_any, take_email_invites), which
-- only preview calls.

alter table public.org_email_invites add column grant_role text check (grant_role in ('owner', 'manager'));

drop function public.invite_manager_any(text, text, uuid);
create function public.invite_manager_any(p_entity text, p_email text, p_by uuid, p_role text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare em text := lower(btrim(p_email)); r jsonb; c text; tries int := 0; target uuid; nm text;
  is_ed boolean; grant_r text; lim int;
begin
  is_ed := exists (select 1 from public.editors where user_id = p_by);
  if is_ed and p_role in ('owner', 'manager') then grant_r := p_role; end if;
  lim := 10; if is_ed then lim := 50; end if;
  if not (is_ed or exists (select 1 from public.org_roles where entity_id = p_entity and user_id = p_by and role = 'owner')) then
    raise exception 'not_owner' using errcode = '42501';
  end if;
  if (select count(*) from public.org_invites where invited_by = p_by and created_at > now() - interval '1 day')
   + (select count(*) from public.org_email_invites where invited_by = p_by and created_at > now() - interval '1 day')
   >= lim then
    raise exception 'invite_rate_limit' using errcode = 'P0001';
  end if;
  delete from public.org_email_invites where expires_at < now();
  select m.user_id, m.name into target, nm from public.members m join auth.users u on u.id = m.user_id
   where lower(u.email) = em and m.status = 'member';
  if target is not null then
    if grant_r is null then
      r := public.invite_manager(p_entity, p_email, p_by);
      return case when r is null then null else r || jsonb_build_object('kind', 'member') end;
    end if;
    -- an editor's invitation to a member: the role straight away
    if exists (select 1 from public.org_roles where entity_id = p_entity and user_id = target) then return null; end if;
    insert into public.org_roles (entity_id, user_id, role, added_by) values (p_entity, target, grant_r, p_by);
    delete from public.org_invites where entity_id = p_entity and user_id = target;
    return jsonb_build_object('kind', 'member_role', 'email', em, 'name', nm, 'role', grant_r,
      'org', (select name from public.entities where id = p_entity));
  end if;
  if exists (select 1 from public.org_email_invites where entity_id = p_entity and lower(email) = em) then return null; end if;
  insert into public.org_email_invites (entity_id, email, invited_by, grant_role) values (p_entity, em, p_by, grant_r);
  select ref_code into c from public.members where user_id = p_by;
  while c is null and tries < 10 and exists (select 1 from public.members where user_id = p_by and status = 'member') loop
    tries := tries + 1;
    c := lower(substr(translate(encode(extensions.gen_random_bytes(10), 'base64'), '+/=OoIl01', ''), 1, 8));
    if c !~ '^[a-z0-9]{8}$' or exists (select 1 from public.members where ref_code = c) then c := null; continue; end if;
    update public.members set ref_code = c where user_id = p_by;
  end loop;
  return jsonb_build_object('kind', 'email', 'email', em, 'ref', c, 'role', grant_r,
    'org', (select name from public.entities where id = p_entity),
    'by', coalesce((select name from public.members where user_id = p_by), 'The Dark Blue Book'));
end $$;
revoke execute on function public.invite_manager_any(text, text, uuid, text) from public, anon, authenticated;
grant execute on function public.invite_manager_any(text, text, uuid, text) to service_role;

drop function public.take_email_invites();
create function public.take_email_invites() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); em text; n int := 0; granted text[] := '{}'; x record;
begin
  select lower(u.email) into em from public.members m join auth.users u on u.id = m.user_id
   where m.user_id = me and m.status = 'member';
  if em is null then return jsonb_build_object('invites', 0, 'roles', '[]'::jsonb); end if;
  for x in select * from public.org_email_invites where lower(email) = em and expires_at >= now() order by created_at loop
    if exists (select 1 from public.org_roles where entity_id = x.entity_id and user_id = me) then continue; end if;
    if x.grant_role is not null then
      insert into public.org_roles (entity_id, user_id, role, added_by) values (x.entity_id, me, x.grant_role, x.invited_by);
      delete from public.org_invites where entity_id = x.entity_id and user_id = me;
      granted := granted || x.entity_id;
    elsif not exists (select 1 from public.org_invites where entity_id = x.entity_id and user_id = me) then
      insert into public.org_invites (entity_id, user_id, invited_by) values (x.entity_id, me, x.invited_by);
      n := n + 1;
    end if;
  end loop;
  delete from public.org_email_invites where lower(email) = em;
  return jsonb_build_object('invites', n, 'roles', to_jsonb(granted));
end $$;
revoke execute on function public.take_email_invites() from public, anon;
grant execute on function public.take_email_invites() to authenticated;

create or replace function public.org_email_invites_for(p_entity text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.can_run_org(p_entity) then raise exception 'not_owner' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'email', i.email, 'created_at', i.created_at, 'expires_at', i.expires_at, 'role', i.grant_role) order by i.created_at)
                     from public.org_email_invites i where i.entity_id = p_entity and i.expires_at >= now()), '[]');
end $$;

create or replace function public.email_invites_for_applicant(p_user uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_editor() then raise exception 'not_editor' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('entity_id', i.entity_id, 'role', i.grant_role,
             'by', coalesce((select name from public.members where user_id = i.invited_by), 'an editor')))
           from public.org_email_invites i join auth.users u on lower(u.email) = lower(i.email)
          where u.id = p_user and i.expires_at >= now()), '[]');
end $$;
