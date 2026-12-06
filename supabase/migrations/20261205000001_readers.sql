-- 0.3.59: readers (D, 5 Dec 2026).
-- A reader is an account with access but no place on the map: no entry, no profile, no roles. Super-fans, amateur
-- sailors, industry people who only want a look. Sign-up is name + email; confirming the email makes you a reader at
-- once, with no editor step (D, 5 Dec 2026). Readers see full job ads (and can click Apply, labelled "Reader" for the
-- hirer), and keep bookmarks and private notes. They don't earn points or get invite links. A reader who wants to be
-- listed applies as normal (same account); once accepted the members row takes over.
-- Kept apart from public.members, whose checks (nationality, roles) and status logic belong to listed members.
-- Everything here is additive except: job_events.user_id now points at auth.users (so readers can be tracked),
-- can_see_jobs / job_track / job_applicants and the notes/bookmarks write policies also let readers in.

create table if not exists public.readers (
  user_id uuid primary key references auth.users(id) on delete cascade,
  status text not null default 'unconfirmed' check (status in ('unconfirmed','reader')),
  name text not null check (length(btrim(name)) between 2 and 120),
  email text not null check (length(email) <= 200 and email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  news_ok boolean not null default false,          -- agreed to news emails from the book
  signed_up_at timestamptz not null default now(),
  confirmed_at timestamptz,
  updated_at timestamptz not null default now()
);
create index if not exists readers_status_idx on public.readers (status, signed_up_at desc);
alter table public.readers enable row level security;
revoke all on public.readers from anon, authenticated;
grant select on public.readers to authenticated;
drop policy if exists "readers read own row, editors read all" on public.readers;
create policy "readers read own row, editors read all" on public.readers for select to authenticated
  using (user_id = (select auth.uid()) or (select public.is_editor()));

-- Confirm links: random, stored only as a SHA-256 hash, single use. Opening one confirms the email AND signs the reader
-- in (the reader Edge Function swaps it for a one-time sign-in), so it only lasts while the sign-up is unconfirmed (7 days).
create table if not exists public.reader_tokens (
  token_hash text primary key,
  user_id uuid not null references public.readers (user_id) on delete cascade,
  created_at timestamptz not null default now()
);
create index if not exists reader_tokens_user on public.reader_tokens (user_id);
alter table public.reader_tokens enable row level security;
revoke all on public.reader_tokens from anon, authenticated;

create or replace function public.is_reader() returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.readers r where r.user_id = (select auth.uid()) and r.status = 'reader')
$$;
revoke all on function public.is_reader() from public, anon;
grant execute on function public.is_reader() to authenticated;

-- ---------- sign-up (reader Edge Function, service role) ----------

create or replace function public.reader_signup(p_user uuid, p_name text, p_news boolean) returns text
language plpgsql security definer set search_path = '' as $$
declare em text; nm text := btrim(coalesce(p_name, ''));
begin
  -- tidy up: sign-ups never confirmed within a week go, with their accounts (unless the account is also an applicant or editor)
  delete from auth.users u using public.readers r
   where r.user_id = u.id and r.status = 'unconfirmed' and r.signed_up_at < now() - interval '7 days'
     and not exists (select 1 from public.members m where m.user_id = u.id)
     and not exists (select 1 from public.editors e where e.user_id = u.id);
  delete from public.readers where status = 'unconfirmed' and signed_up_at < now() - interval '7 days';
  -- flood brake
  if (select count(*) from public.readers where signed_up_at > now() - interval '1 hour') >= 60 then
    raise exception 'readers_rate_limit' using errcode = 'P0001';
  end if;
  select email into em from auth.users where id = p_user;
  if em is null then raise exception 'reader_no_account' using errcode = 'P0001'; end if;
  if length(nm) not between 2 and 120 then raise exception 'readers_name_check' using errcode = 'P0001'; end if;
  if exists (select 1 from public.readers where user_id = p_user and status = 'reader') then return 'reader'; end if;
  insert into public.readers as r (user_id, status, name, email, news_ok, signed_up_at)
  values (p_user, 'unconfirmed', nm, lower(em), coalesce(p_news, false), now())
  on conflict (user_id) do update set name = excluded.name, news_ok = excluded.news_ok, signed_up_at = now(), updated_at = now();
  return 'unconfirmed';
end $$;

create or replace function public.reader_token_new(p_user uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare t text;
begin
  if not exists (select 1 from public.readers where user_id = p_user and status = 'unconfirmed') then return null; end if;
  t := translate(encode(extensions.gen_random_bytes(32), 'base64'), '+/=', '-_');
  insert into public.reader_tokens (token_hash, user_id) values (encode(extensions.digest(t, 'sha256'), 'hex'), p_user);
  return t;
end $$;

-- The Edge Function's half of opening the link: confirms, uses the token up, and says whose account to sign in.
create or replace function public.reader_confirm_token(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare u uuid; nm text; em text;
begin
  if p_token is null or length(p_token) < 40 or length(p_token) > 60 then return jsonb_build_object('result', 'invalid'); end if;
  select t.user_id into u from public.reader_tokens t
   where t.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex') and t.created_at > now() - interval '7 days';
  if u is null then return jsonb_build_object('result', 'invalid'); end if;
  update public.readers set status = 'reader', confirmed_at = coalesce(confirmed_at, now()), updated_at = now()
   where user_id = u returning name into nm;
  delete from public.reader_tokens where user_id = u;
  select email into em from auth.users where id = u;
  if em is null then return jsonb_build_object('result', 'invalid'); end if;
  return jsonb_build_object('result', 'confirmed', 'email', em, 'first_name', split_part(btrim(coalesce(nm, '')), ' ', 1));
end $$;

-- Signing in with an ordinary emailed link (the sandbox, or if the confirm email failed) confirms too.
create or replace function public.reader_confirm_self() returns text
language plpgsql security definer set search_path = '' as $$
declare st text;
begin
  update public.readers set status = 'reader', confirmed_at = now(), updated_at = now()
   where user_id = (select auth.uid()) and status = 'unconfirmed';
  delete from public.reader_tokens where user_id = (select auth.uid());
  select status into st from public.readers where user_id = (select auth.uid());
  return st;
end $$;

-- A reader changes their name or news choice.
create or replace function public.reader_update(p_name text, p_news boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare nm text := btrim(coalesce(p_name, ''));
begin
  if length(nm) not between 2 and 120 then raise exception 'readers_name_check' using errcode = 'P0001'; end if;
  update public.readers set name = nm, news_ok = coalesce(p_news, news_ok), updated_at = now() where user_id = (select auth.uid());
end $$;

-- A reader closes their account. The sign-in account goes too, unless it also holds an application/membership or is an editor
-- (then only the reader row goes).
create or replace function public.reader_delete() returns text
language plpgsql security definer set search_path = '' as $$
declare me uuid := (select auth.uid());
begin
  if me is null or not exists (select 1 from public.readers where user_id = me) then raise exception 'reader_missing' using errcode = 'P0001'; end if;
  if exists (select 1 from public.members where user_id = me) or exists (select 1 from public.editors where user_id = me) then
    delete from public.readers where user_id = me;
    return 'reader_removed';
  end if;
  delete from auth.users where id = me;
  return 'account_deleted';
end $$;

revoke execute on function public.reader_signup(uuid, text, boolean) from public, anon, authenticated;
revoke execute on function public.reader_token_new(uuid) from public, anon, authenticated;
revoke execute on function public.reader_confirm_token(text) from public, anon, authenticated;
grant execute on function public.reader_signup(uuid, text, boolean) to service_role;
grant execute on function public.reader_token_new(uuid) to service_role;
grant execute on function public.reader_confirm_token(text) to service_role;
revoke execute on function public.reader_confirm_self() from public, anon;
grant execute on function public.reader_confirm_self() to authenticated;
revoke execute on function public.reader_update(text, boolean) from public, anon;
grant execute on function public.reader_update(text, boolean) to authenticated;
revoke execute on function public.reader_delete() from public, anon;
grant execute on function public.reader_delete() to authenticated;

-- ---------- what readers get ----------

-- Full job ads: accepted members, readers and editors.
create or replace function public.can_see_jobs() returns boolean
language sql stable security definer set search_path = '' as $$
  select public.is_editor()
      or exists (select 1 from public.members where user_id = (select auth.uid()) and status = 'member')
      or exists (select 1 from public.readers where user_id = (select auth.uid()) and status = 'reader');
$$;

-- Views and Apply clicks: readers are counted too.
alter table public.job_events drop constraint if exists job_events_user_id_fkey;
alter table public.job_events add constraint job_events_user_id_fkey foreign key (user_id) references auth.users(id) on delete cascade;

create or replace function public.job_track(p_job uuid, p_kind text) returns void
language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); ent text;
begin
  if me is null or p_kind not in ('view', 'apply') then return; end if;
  if public.is_editor() then return; end if;
  if not exists (select 1 from public.members where user_id = me and status = 'member')
     and not exists (select 1 from public.readers where user_id = me and status = 'reader') then return; end if;
  select entity_id into ent from public.jobs where id = p_job and status = 'live';
  if ent is null or exists (select 1 from public.org_roles where entity_id = ent and user_id = me) then return; end if;
  insert into public.job_events (job_id, user_id, kind) values (p_job, me, p_kind) on conflict do nothing;
end $$;

-- Who clicked Apply, with who = 'member' (listed in the book, entity_id set) or 'reader' (not listed) (D, 5 Dec 2026).
-- The new column is last, so the live app (which reads name, entity_id, clicked_at) is unaffected.
drop function if exists public.job_applicants(uuid);
create function public.job_applicants(p_job uuid) returns table (name text, entity_id text, clicked_at timestamptz, who text)
language plpgsql stable security definer set search_path = '' as $$
declare ent text;
begin
  select j.entity_id into ent from public.jobs j where j.id = p_job;
  if ent is null then raise exception 'job_missing' using errcode = 'P0001'; end if;
  if not (public.is_editor() or exists (select 1 from public.org_roles where org_roles.entity_id = ent and user_id = (select auth.uid()))) then
    raise exception 'not_manager' using errcode = '42501';
  end if;
  return query
  select coalesce(case when m.status = 'member' then m.name end, r.name), case when m.status = 'member' then m.entity_id end, ev.at,
         case when m.status = 'member' then 'member' else 'reader' end
    from public.job_events ev
    left join public.members m on m.user_id = ev.user_id
    left join public.readers r on r.user_id = ev.user_id and r.status = 'reader'
   where ev.job_id = p_job and ev.kind = 'apply' and (m.status = 'member' or r.user_id is not null)
   order by ev.at desc;
end $$;
revoke execute on function public.job_applicants(uuid) from public, anon;
grant execute on function public.job_applicants(uuid) to authenticated;

-- Bookmarks and private notes: readers too.
drop policy if exists "members write own notes" on public.notes;
drop policy if exists "members update own notes" on public.notes;
create policy "members write own notes" on public.notes for insert to authenticated
  with check (user_id = (select auth.uid()) and ((select public.is_member()) or (select public.is_reader())));
create policy "members update own notes" on public.notes for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()) and ((select public.is_member()) or (select public.is_reader())));
drop policy if exists "members write own bookmarks" on public.bookmarks;
drop policy if exists "members update own bookmarks" on public.bookmarks;
create policy "members write own bookmarks" on public.bookmarks for insert to authenticated
  with check (user_id = (select auth.uid()) and ((select public.is_member()) or (select public.is_reader())));
create policy "members update own bookmarks" on public.bookmarks for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()) and ((select public.is_member()) or (select public.is_reader())));
