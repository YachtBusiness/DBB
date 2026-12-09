-- D, 9 Dec 2026: Offering / Looking for: paid members post (editors too); free members view; readers see a teaser of
-- counts; paid members contact the poster with "Contact about this", in-app messages (not email). A message about an
-- organisation's statement goes to the member who posted it. Email alerts say only that there is a new message.

-- 1. posting is for paid members (and editors)
create or replace function public.offer_check(p_kind text, p_category text, d text, p_country text, p_place text, p_event text)
returns void language plpgsql stable set search_path to '' as $$
begin
  if not (public.is_paid_member() or public.is_editor()) then raise exception 'not_paid' using errcode = '42501'; end if;
  if p_kind not in ('offer', 'seek') then raise exception 'offer_kind' using errcode = 'P0001'; end if;
  if p_category not in ('jobs', 'crew', 'consulting', 'coaching', 'sponsorship', 'sponsor_intros', 'investment', 'suppliers',
    'media', 'events', 'hospitality', 'other') then raise exception 'offer_category' using errcode = 'P0001'; end if;
  if char_length(d) > 160 then raise exception 'offer_detail_long' using errcode = 'P0001'; end if;
  if p_category = 'other' and char_length(d) < 3 then raise exception 'offer_detail_needed' using errcode = 'P0001'; end if;
  if not public.member_text_ok(d) or not public.member_text_ok(p_place) then raise exception 'member_text_link' using errcode = 'P0001'; end if;
  if p_country <> '' and p_country !~ '^[A-Z]{2,3}$' then raise exception 'offer_country' using errcode = 'P0001'; end if;
  if char_length(p_place) > 60 then raise exception 'offer_place_long' using errcode = 'P0001'; end if;
  if p_event is not null and not exists (select 1 from public.entities where id = p_event and type = 'event')
    then raise exception 'offer_event' using errcode = 'P0001'; end if;
end $$;
revoke all on function public.offer_check(text, text, text, text, text, text) from public, anon, authenticated;

-- 2. readers' teaser: how many of each, no names
create or replace function public.offers_counts()
returns jsonb language sql stable security definer set search_path to '' as $$
  select case when (select auth.uid()) is null then '[]'::jsonb else coalesce((
    select jsonb_agg(jsonb_build_object('kind', kind, 'category', category, 'n', n)) from (
      select o.kind, o.category, count(*) n from public.role_offers o left join public.links l on l.id = o.link_id
      where o.entity_id is not null or (l.id is not null and (coalesce(l.end_date, '') = ''
        or coalesce(substring(l.end_date from '^\d{4}')::int, 0) >= extract(year from current_date)))
      group by 1, 2) x), '[]'::jsonb) end
$$;
revoke all on function public.offers_counts() from public, anon;
grant execute on function public.offers_counts() to authenticated;

-- 3. messages: a conversation per statement and sender; everything through the functions below (no direct access)
create table if not exists public.msg_threads (
  id uuid primary key default gen_random_uuid(),
  offer_id uuid references public.role_offers(id) on delete set null,
  about jsonb not null default '{}'::jsonb,           -- what it was about, kept if the statement goes
  starter uuid not null references auth.users(id) on delete cascade,
  recipient uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  last_at timestamptz not null default now(),
  starter_read_at timestamptz, recipient_read_at timestamptz,
  starter_alerted_at timestamptz, recipient_alerted_at timestamptz,
  unique (offer_id, starter)
);
create index if not exists msg_threads_starter on public.msg_threads (starter);
create index if not exists msg_threads_recipient on public.msg_threads (recipient);
create table if not exists public.msg_messages (
  id bigserial primary key,
  thread_id uuid not null references public.msg_threads(id) on delete cascade,
  sender uuid not null references auth.users(id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index if not exists msg_messages_thread on public.msg_messages (thread_id, id);
create table if not exists public.msg_blocks (
  blocker uuid not null references auth.users(id) on delete cascade,
  blocked uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker, blocked)
);
alter table public.msg_threads enable row level security;
alter table public.msg_messages enable row level security;
alter table public.msg_blocks enable row level security;
revoke all on public.msg_threads, public.msg_messages, public.msg_blocks from anon, authenticated;

create or replace function public.msg_who(p_user uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce((select jsonb_build_object('name', m.name, 'entity_id', m.entity_id) from public.members m where m.user_id = p_user),
    jsonb_build_object('name', 'A former member', 'entity_id', null))
$$;
revoke all on function public.msg_who(uuid) from public, anon, authenticated;

create or replace function public.msg_blocked(a uuid, b uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.msg_blocks where (blocker = a and blocked = b) or (blocker = b and blocked = a))
$$;
revoke all on function public.msg_blocked(uuid, uuid) from public, anon, authenticated;

-- start (or carry on) a conversation about a statement: paid members and editors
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
    if (select count(*) from public.msg_threads where starter = me and created_at > now() - interval '1 day') >= 20
      then raise exception 'msg_rate' using errcode = 'P0001'; end if;
    insert into public.msg_threads (offer_id, about, starter, recipient, starter_read_at)
    values (p_offer, jsonb_build_object('kind', o.kind, 'category', o.category, 'detail', o.detail, 'link_id', o.link_id,
      'entity_id', o.entity_id, 'event_id', o.event_id), me, o.user_id, now()) returning id into tid;
  end if;
  perform public.msg_send(tid, b);
  return tid;
end $$;

-- send in a conversation you're part of (either side, paid or not, so the poster can always reply)
create or replace function public.msg_send(p_thread uuid, p_body text)
returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); t public.msg_threads; b text := btrim(coalesce(p_body, ''));
begin
  select * into t from public.msg_threads where id = p_thread;
  if t.id is null or me not in (t.starter, t.recipient) then raise exception 'msg_not_yours' using errcode = '42501'; end if;
  if public.msg_blocked(t.starter, t.recipient) then raise exception 'msg_blocked' using errcode = 'P0001'; end if;
  if char_length(b) < 1 or char_length(b) > 2000 then raise exception 'msg_body' using errcode = 'P0001'; end if;
  if (select count(*) from public.msg_messages where sender = me and created_at > now() - interval '1 day') >= 200
    then raise exception 'msg_rate' using errcode = 'P0001'; end if;
  insert into public.msg_messages (thread_id, sender, body) values (p_thread, me, b);
  update public.msg_threads set last_at = now(),
    starter_read_at = case when me = starter then now() else starter_read_at end,
    recipient_read_at = case when me = recipient then now() else recipient_read_at end
   where id = p_thread;
end $$;

-- my conversations, newest first
create or replace function public.msg_list()
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(x order by x->>'last_at' desc), '[]'::jsonb) from (
    select jsonb_build_object('id', t.id, 'offer_id', t.offer_id, 'about', t.about, 'last_at', t.last_at,
      'i_started', t.starter = me.u, 'with', public.msg_who(case when t.starter = me.u then t.recipient else t.starter end),
      'unread', exists (select 1 from public.msg_messages m where m.thread_id = t.id and m.sender <> me.u
        and m.created_at > coalesce(case when t.starter = me.u then t.starter_read_at else t.recipient_read_at end, '-infinity')),
      'last', (select jsonb_build_object('mine', m.sender = me.u, 'body', left(m.body, 140), 'at', m.created_at)
        from public.msg_messages m where m.thread_id = t.id order by m.id desc limit 1),
      'blocked', public.msg_blocked(t.starter, t.recipient),
      'i_blocked', exists (select 1 from public.msg_blocks b where b.blocker = me.u and b.blocked = case when t.starter = me.u then t.recipient else t.starter end)) x
    from public.msg_threads t, (select (select auth.uid()) u) me
    where me.u in (t.starter, t.recipient)) s
$$;

create or replace function public.msg_unread()
returns int language sql stable security definer set search_path to '' as $$
  select count(*)::int from public.msg_threads t, (select (select auth.uid()) u) me
  where me.u in (t.starter, t.recipient) and exists (select 1 from public.msg_messages m where m.thread_id = t.id and m.sender <> me.u
    and m.created_at > coalesce(case when t.starter = me.u then t.starter_read_at else t.recipient_read_at end, '-infinity'))
$$;

-- one conversation's messages; marks it read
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
      from public.msg_messages m where m.thread_id = t.id), '[]'::jsonb));
end $$;

-- block or unblock the other person (stops messages both ways)
create or replace function public.msg_block(p_thread uuid, p_on boolean)
returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); t public.msg_threads; other uuid;
begin
  select * into t from public.msg_threads where id = p_thread;
  if t.id is null or me not in (t.starter, t.recipient) then raise exception 'msg_not_yours' using errcode = '42501'; end if;
  other := case when t.starter = me then t.recipient else t.starter end;
  if p_on then insert into public.msg_blocks (blocker, blocked) values (me, other) on conflict do nothing;
  else delete from public.msg_blocks where blocker = me and blocked = other; end if;
end $$;

-- report a conversation to the editors: the other person's latest messages go into the editors' queue
create or replace function public.msg_report(p_thread uuid, p_note text default '')
returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); t public.msg_threads; other uuid; ex text; em text;
begin
  select * into t from public.msg_threads where id = p_thread;
  if t.id is null or me not in (t.starter, t.recipient) then raise exception 'msg_not_yours' using errcode = '42501'; end if;
  other := case when t.starter = me then t.recipient else t.starter end;
  select string_agg(to_char(m.created_at, 'DD Mon YYYY HH24:MI') || ': ' || m.body, E'\n' order by m.id) into ex from (
    select * from public.msg_messages where thread_id = p_thread and sender = other order by id desc limit 3) m;
  select email into em from public.members where user_id = me;
  insert into public.reports (kind, message, name, email, user_id, page)
  values ('feedback', left('Message reported. From: ' || (public.msg_who(other)->>'name') || ' (member ' || coalesce(public.msg_who(other)->>'entity_id', '?')
    || '). Reporter''s note: ' || coalesce(nullif(btrim(p_note), ''), 'none') || E'\nTheir latest messages:\n' || coalesce(ex, '(none)'), 2000),
    left(coalesce(public.msg_who(me)->>'name', ''), 120), em, me, '#messages');
end $$;

-- for the notify function (service role only): may the other side be emailed about a new message now? At most one alert
-- per conversation until they've read it, and not more than every 6 hours.
create or replace function public.msg_alert_take(p_thread uuid, p_sender uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare t public.msg_threads; other uuid; last_read timestamptz; alerted timestamptz; m public.members;
begin
  select * into t from public.msg_threads where id = p_thread;
  if t.id is null or p_sender not in (t.starter, t.recipient) then return null; end if;
  if not exists (select 1 from public.msg_messages where thread_id = p_thread and sender = p_sender and created_at > now() - interval '10 minutes') then return null; end if;
  other := case when t.starter = p_sender then t.recipient else t.starter end;
  if public.msg_blocked(t.starter, t.recipient) then return null; end if;
  last_read := case when other = t.starter then t.starter_read_at else t.recipient_read_at end;
  alerted := case when other = t.starter then t.starter_alerted_at else t.recipient_alerted_at end;
  if alerted is not null and (alerted > coalesce(last_read, '-infinity') or alerted > now() - interval '6 hours') then return null; end if;
  select * into m from public.members where user_id = other and status = 'member';
  if m.user_id is null then return null; end if;
  update public.msg_threads set starter_alerted_at = case when other = starter then now() else starter_alerted_at end,
    recipient_alerted_at = case when other = recipient then now() else recipient_alerted_at end where id = p_thread;
  return jsonb_build_object('email', m.email, 'name', m.name, 'from', public.msg_who(p_sender)->>'name');
end $$;
revoke all on function public.msg_alert_take(uuid, uuid) from public, anon, authenticated;

revoke all on function public.msg_start(uuid, text), public.msg_send(uuid, text), public.msg_list(), public.msg_unread(),
  public.msg_thread(uuid), public.msg_block(uuid, boolean), public.msg_report(uuid, text) from public, anon;
grant execute on function public.msg_start(uuid, text), public.msg_send(uuid, text), public.msg_list(), public.msg_unread(),
  public.msg_thread(uuid), public.msg_block(uuid, boolean), public.msg_report(uuid, text) to authenticated;
