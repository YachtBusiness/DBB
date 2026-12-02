-- 0.3.56 (D, 2 Dec 2026): owners (and editors) can invite someone who isn't a member yet to manage an organisation.
-- Purely additive: a new table and new functions. org_invites, invite_manager and the accept step are unchanged.
--  * invite_manager_any: called only by the notify Edge Function (service role). Email of an accepted member: the
--    normal invitation (invite_manager). Any other email: an emailed invitation kept against the address for 7 days (D, 2 Dec 2026; first 30).
--    The owner gets the same answer either way, so it can't be used to find out who's a member.
--  * take_email_invites: when an accepted member signs in, emailed invitations for their email become normal
--    invitations (on their Dashboard, Accept or Decline). Editors still review every application first.
--  * org_email_invites_for / cancel_email_invite: owners see and cancel pending emailed invitations.
--  * email_invites_for_applicant: editors see "invited to manage X by Y" when reviewing an application.

create table public.org_email_invites (
  id uuid primary key default gen_random_uuid(),
  entity_id text not null references public.entities(id) on delete cascade,
  email text not null check (char_length(email) <= 200 and email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  invited_by uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '7 days'
);
create unique index org_email_invites_once on public.org_email_invites (entity_id, lower(email));
create index org_email_invites_email on public.org_email_invites (lower(email));
alter table public.org_email_invites enable row level security;
-- no policies: read and written only through the functions below
revoke all on public.org_email_invites from anon, authenticated;

create or replace function public.invite_manager_any(p_entity text, p_email text, p_by uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare em text := lower(btrim(p_email)); r jsonb; c text; tries int := 0;
begin
  if not (exists (select 1 from public.editors where user_id = p_by)
          or exists (select 1 from public.org_roles where entity_id = p_entity and user_id = p_by and role = 'owner')) then
    raise exception 'not_owner' using errcode = '42501';
  end if;
  if (select count(*) from public.org_invites where invited_by = p_by and created_at > now() - interval '1 day')
   + (select count(*) from public.org_email_invites where invited_by = p_by and created_at > now() - interval '1 day') >= 10 then
    raise exception 'invite_rate_limit' using errcode = 'P0001';
  end if;
  delete from public.org_email_invites where expires_at < now();
  -- an accepted member: the existing invitation
  if exists (select 1 from public.members m join auth.users u on u.id = m.user_id
              where lower(u.email) = em and m.status = 'member') then
    r := public.invite_manager(p_entity, p_email, p_by);
    return case when r is null then null else r || jsonb_build_object('kind', 'member') end;
  end if;
  -- anyone else: one emailed invitation per organisation and address
  if exists (select 1 from public.org_email_invites where entity_id = p_entity and lower(email) = em) then return null; end if;
  insert into public.org_email_invites (entity_id, email, invited_by) values (p_entity, em, p_by);
  -- the inviter's invite code, so the email doubles as their referral link (made the same way as my_invite)
  select ref_code into c from public.members where user_id = p_by;
  while c is null and tries < 10 and exists (select 1 from public.members where user_id = p_by and status = 'member') loop
    tries := tries + 1;
    c := lower(substr(translate(encode(extensions.gen_random_bytes(10), 'base64'), '+/=OoIl01', ''), 1, 8));
    if c !~ '^[a-z0-9]{8}$' or exists (select 1 from public.members where ref_code = c) then c := null; continue; end if;
    update public.members set ref_code = c where user_id = p_by;
  end loop;
  return jsonb_build_object('kind', 'email', 'email', em, 'ref', c,
    'org', (select name from public.entities where id = p_entity),
    'by', coalesce((select name from public.members where user_id = p_by), 'The Dark Blue Book'));
end $$;
revoke execute on function public.invite_manager_any(text, text, uuid) from public, anon, authenticated;
grant execute on function public.invite_manager_any(text, text, uuid) to service_role;

create or replace function public.take_email_invites() returns int
language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); em text; n int := 0; x record;
begin
  select lower(u.email) into em from public.members m join auth.users u on u.id = m.user_id
   where m.user_id = me and m.status = 'member';
  if em is null then return 0; end if;
  for x in select * from public.org_email_invites where lower(email) = em and expires_at >= now() loop
    if not exists (select 1 from public.org_roles where entity_id = x.entity_id and user_id = me)
       and not exists (select 1 from public.org_invites where entity_id = x.entity_id and user_id = me) then
      insert into public.org_invites (entity_id, user_id, invited_by) values (x.entity_id, me, x.invited_by);
      n := n + 1;
    end if;
  end loop;
  delete from public.org_email_invites where lower(email) = em;
  return n;
end $$;
revoke execute on function public.take_email_invites() from public, anon;
grant execute on function public.take_email_invites() to authenticated;

create or replace function public.org_email_invites_for(p_entity text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.can_run_org(p_entity) then raise exception 'not_owner' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'email', i.email, 'created_at', i.created_at, 'expires_at', i.expires_at) order by i.created_at)
                     from public.org_email_invites i where i.entity_id = p_entity and i.expires_at >= now()), '[]');
end $$;
revoke execute on function public.org_email_invites_for(text) from public, anon;
grant execute on function public.org_email_invites_for(text) to authenticated;

create or replace function public.cancel_email_invite(p_entity text, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.can_run_org(p_entity) then raise exception 'not_owner' using errcode = '42501'; end if;
  delete from public.org_email_invites where entity_id = p_entity and id = p_id;
end $$;
revoke execute on function public.cancel_email_invite(text, uuid) from public, anon;
grant execute on function public.cancel_email_invite(text, uuid) to authenticated;

create or replace function public.email_invites_for_applicant(p_user uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_editor() then raise exception 'not_editor' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('entity_id', i.entity_id,
             'by', coalesce((select name from public.members where user_id = i.invited_by), 'an editor')))
           from public.org_email_invites i join auth.users u on lower(u.email) = lower(i.email)
          where u.id = p_user and i.expires_at >= now()), '[]');
end $$;
revoke execute on function public.email_invites_for_applicant(uuid) from public, anon;
grant execute on function public.email_invites_for_applicant(uuid) to authenticated;
