-- D, 9 Dec 2026: email alerts for new messages are opt-in, off by default (Account page), to stay inside the email
-- limits. The per-conversation throttle still applies on top.
alter table public.members add column if not exists msg_alerts boolean not null default false;

create or replace function public.msg_alerts_set(p_on boolean)
returns void language plpgsql security definer set search_path to '' as $$
begin
  update public.members set msg_alerts = coalesce(p_on, false), updated_at = now() where user_id = (select auth.uid()) and status = 'member';
  if not found then raise exception 'not_member' using errcode = '42501'; end if;
end $$;
revoke all on function public.msg_alerts_set(boolean) from public, anon;
grant execute on function public.msg_alerts_set(boolean) to authenticated;

create or replace function public.msg_alert_take(p_thread uuid, p_sender uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare t public.msg_threads; other uuid; last_read timestamptz; alerted timestamptz; m public.members;
begin
  select * into t from public.msg_threads where id = p_thread;
  if t.id is null or p_sender not in (t.starter, t.recipient) then return null; end if;
  if not exists (select 1 from public.msg_messages where thread_id = p_thread and sender = p_sender and created_at > now() - interval '10 minutes') then return null; end if;
  other := case when t.starter = p_sender then t.recipient else t.starter end;
  if public.msg_blocked(t.starter, t.recipient) then return null; end if;
  select * into m from public.members where user_id = other and status = 'member';
  if m.user_id is null or not m.msg_alerts then return null; end if;
  last_read := case when other = t.starter then t.starter_read_at else t.recipient_read_at end;
  alerted := case when other = t.starter then t.starter_alerted_at else t.recipient_alerted_at end;
  if alerted is not null and (alerted > coalesce(last_read, '-infinity') or alerted > now() - interval '6 hours') then return null; end if;
  update public.msg_threads set starter_alerted_at = case when other = starter then now() else starter_alerted_at end,
    recipient_alerted_at = case when other = recipient then now() else recipient_alerted_at end where id = p_thread;
  return jsonb_build_object('email', m.email, 'name', m.name, 'from', public.msg_who(p_sender)->>'name');
end $$;
revoke all on function public.msg_alert_take(uuid, uuid) from public, anon, authenticated;
