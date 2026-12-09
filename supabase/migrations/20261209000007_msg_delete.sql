-- D, 9 Dec 2026: members can delete a conversation. Delete is for you only: it leaves your Messages, the other member
-- keeps their copy. If they write again it comes back for you, with only the new messages. Once both have deleted it,
-- it's erased. Backstop: conversations with no new message for 24 months are erased (daily job msg-purge).
alter table public.msg_threads add column if not exists starter_deleted_at timestamptz;
alter table public.msg_threads add column if not exists recipient_deleted_at timestamptz;

-- what "my" side of a thread is: deleted up to when
create or replace function public.msg_my_cut(t public.msg_threads, u uuid)
returns timestamptz language sql immutable set search_path to '' as $$
  select coalesce(case when t.starter = u then t.starter_deleted_at else t.recipient_deleted_at end, '-infinity'::timestamptz)
$$;
revoke all on function public.msg_my_cut(public.msg_threads, uuid) from public, anon, authenticated;

create or replace function public.msg_delete(p_thread uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); t public.msg_threads;
begin
  select * into t from public.msg_threads where id = p_thread for update;
  if t.id is null or me not in (t.starter, t.recipient) then raise exception 'msg_not_yours' using errcode = '42501'; end if;
  update public.msg_threads set starter_deleted_at = case when me = starter then now() else starter_deleted_at end,
    recipient_deleted_at = case when me = recipient then now() else recipient_deleted_at end where id = p_thread
  returning * into t;
  -- both sides have deleted everything there is: erase it
  if t.starter_deleted_at >= t.last_at and t.recipient_deleted_at >= t.last_at then delete from public.msg_threads where id = p_thread; end if;
end $$;
revoke all on function public.msg_delete(uuid) from public, anon;
grant execute on function public.msg_delete(uuid) to authenticated;

create or replace function public.msg_list()
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(x order by x->>'last_at' desc), '[]'::jsonb) from (
    select jsonb_build_object('id', t.id, 'offer_id', t.offer_id, 'about', t.about, 'last_at', t.last_at,
      'i_started', t.starter = me.u, 'with', public.msg_who(case when t.starter = me.u then t.recipient else t.starter end),
      'unread', exists (select 1 from public.msg_messages m where m.thread_id = t.id and m.sender <> me.u
        and m.created_at > public.msg_my_cut(t, me.u)
        and m.created_at > coalesce(case when t.starter = me.u then t.starter_read_at else t.recipient_read_at end, '-infinity')),
      'last', (select jsonb_build_object('mine', m.sender = me.u, 'body', left(m.body, 140), 'at', m.created_at)
        from public.msg_messages m where m.thread_id = t.id and m.created_at > public.msg_my_cut(t, me.u) order by m.id desc limit 1),
      'blocked', public.msg_blocked(t.starter, t.recipient),
      'i_blocked', exists (select 1 from public.msg_blocks b where b.blocker = me.u and b.blocked = case when t.starter = me.u then t.recipient else t.starter end)) x
    from public.msg_threads t, (select (select auth.uid()) u) me
    where me.u in (t.starter, t.recipient) and t.last_at > public.msg_my_cut(t, me.u)) s
$$;

create or replace function public.msg_unread()
returns int language sql stable security definer set search_path to '' as $$
  select count(*)::int from public.msg_threads t, (select (select auth.uid()) u) me
  where me.u in (t.starter, t.recipient) and exists (select 1 from public.msg_messages m where m.thread_id = t.id and m.sender <> me.u
    and m.created_at > public.msg_my_cut(t, me.u)
    and m.created_at > coalesce(case when t.starter = me.u then t.starter_read_at else t.recipient_read_at end, '-infinity'))
$$;

create or replace function public.msg_thread(p_thread uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); t public.msg_threads;
begin
  select * into t from public.msg_threads where id = p_thread;
  if t.id is null or me not in (t.starter, t.recipient) then raise exception 'msg_not_yours' using errcode = '42501'; end if;
  update public.msg_threads set starter_read_at = case when me = starter then now() else starter_read_at end,
    recipient_read_at = case when me = recipient then now() else recipient_read_at end where id = p_thread;
  return jsonb_build_object('id', t.id, 'offer_id', t.offer_id, 'about', t.about, 'i_started', t.starter = me,
    'with', public.msg_who(case when t.starter = me then t.recipient else t.starter end),
    'blocked', public.msg_blocked(t.starter, t.recipient),
    'i_blocked', exists (select 1 from public.msg_blocks b where b.blocker = me and b.blocked = case when t.starter = me then t.recipient else t.starter end),
    'messages', coalesce((select jsonb_agg(jsonb_build_object('mine', m.sender = me, 'body', m.body, 'at', m.created_at) order by m.id)
      from public.msg_messages m where m.thread_id = t.id and m.created_at > public.msg_my_cut(t, me)), '[]'::jsonb));
end $$;

-- reports copy only what the reporter can still see
create or replace function public.msg_report(p_thread uuid, p_note text default '')
returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); t public.msg_threads; other uuid; ex text; em text;
begin
  select * into t from public.msg_threads where id = p_thread;
  if t.id is null or me not in (t.starter, t.recipient) then raise exception 'msg_not_yours' using errcode = '42501'; end if;
  other := case when t.starter = me then t.recipient else t.starter end;
  select string_agg(to_char(m.created_at, 'DD Mon YYYY HH24:MI') || ': ' || m.body, E'\n' order by m.id) into ex from (
    select * from public.msg_messages where thread_id = p_thread and sender = other and created_at > public.msg_my_cut(t, me)
    order by id desc limit 3) m;
  select email into em from public.members where user_id = me;
  insert into public.reports (kind, message, name, email, user_id, page)
  values ('feedback', left('Message reported. From: ' || (public.msg_who(other)->>'name') || ' (member ' || coalesce(public.msg_who(other)->>'entity_id', '?')
    || '). Reporter''s note: ' || coalesce(nullif(btrim(p_note), ''), 'none') || E'\nTheir latest messages:\n' || coalesce(ex, '(none)'), 2000),
    left(coalesce(public.msg_who(me)->>'name', ''), 120), em, me, '#messages');
end $$;

-- backstop: erase conversations with no new message for 24 months
create or replace function public.msg_purge()
returns int language sql security definer set search_path to '' as $$
  with gone as (delete from public.msg_threads where last_at < now() - interval '24 months' returning 1) select count(*)::int from gone
$$;
revoke all on function public.msg_purge() from public, anon, authenticated;
select cron.unschedule('msg-purge') where exists (select 1 from cron.job where jobname = 'msg-purge');
select cron.schedule('msg-purge', '17 3 * * *', 'select public.msg_purge()');
