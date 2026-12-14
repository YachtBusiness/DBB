-- Web push notifications (D, 14 Dec 2026): editors only for now, when something needs their approval:
--   * an application is waiting (the applicant has confirmed their email: members.status unconfirmed -> pending)
--   * a claim on an organisation is waiting (new row in claims)
-- Editors turn notifications on per device from the Editor dashboard. The browser gives a push subscription
-- (endpoint + keys), kept in push_subs. A trigger calls the `push` Edge Function through pg_net with Vault's
-- push_secret; the function sends to every editor's devices (Web Push, VAPID).
-- The VAPID key pair is made by the push function itself on first use and kept in Vault (push_vapid_public,
-- push_vapid_private), so the private key never leaves the project. Built so members can be added later
-- (e.g. message alerts): push_subs isn't editor-specific, only push_subscribe and push_targets are.
-- Additive only.

create table if not exists public.push_subs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  endpoint text not null unique check (endpoint ~ '^https://' and length(endpoint) <= 1000),
  p256dh text not null check (length(p256dh) between 20 and 200),
  auth text not null check (length(auth) between 8 and 100),
  device text not null default '' check (length(device) <= 120),
  created_at timestamptz not null default now(),
  last_sent_at timestamptz,
  fails int not null default 0
);
create index if not exists push_subs_user_idx on public.push_subs(user_id);
alter table public.push_subs enable row level security;
drop policy if exists "own rows" on public.push_subs;
create policy "own rows" on public.push_subs for select to authenticated using (user_id = (select auth.uid()));

-- Turn on for this device (editors only for now). Re-subscribing the same endpoint moves it to whoever is signed in.
create or replace function public.push_subscribe(p_endpoint text, p_p256dh text, p_auth text, p_device text default '')
returns boolean language plpgsql security definer set search_path = '' as $$
declare u uuid := (select auth.uid());
begin
  if u is null or not public.is_editor() then raise exception 'Notifications are for editors only for now'; end if;
  if (select count(*) from public.push_subs where user_id = u and endpoint <> p_endpoint) >= 10 then
    raise exception 'Too many devices: turn notifications off on one first';
  end if;
  insert into public.push_subs (user_id, endpoint, p256dh, auth, device)
  values (u, p_endpoint, p_p256dh, p_auth, left(coalesce(p_device, ''), 120))
  on conflict (endpoint) do update set user_id = excluded.user_id, p256dh = excluded.p256dh, auth = excluded.auth,
    device = excluded.device, created_at = now(), fails = 0;
  return true;
end $$;

create or replace function public.push_unsubscribe(p_endpoint text) returns boolean
language sql security definer set search_path = '' as $$
  delete from public.push_subs where endpoint = p_endpoint and user_id = (select auth.uid()) returning true;
$$;

-- ---- for the push function only (service role) ----
create or replace function public.push_key_ok(p_key text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(length(p_key) >= 32 and p_key = (select decrypted_secret from vault.decrypted_secrets where name = 'push_secret'), false);
$$;

create or replace function public.push_vapid() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'public', (select decrypted_secret from vault.decrypted_secrets where name = 'push_vapid_public'),
    'private', (select decrypted_secret from vault.decrypted_secrets where name = 'push_vapid_private'));
$$;

-- Stores the key pair once; never replaces an existing one (that would cut off every subscribed device).
create or replace function public.push_vapid_init(p_public text, p_private text) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from vault.secrets where name = 'push_vapid_public') then return false; end if;
  perform vault.create_secret(p_public, 'push_vapid_public', 'Web push: VAPID public key');
  perform vault.create_secret(p_private, 'push_vapid_private', 'Web push: VAPID private key');
  return true;
end $$;

-- Who gets an approval notification: every editor's devices. p_user narrows to one person (Send a test).
create or replace function public.push_targets(p_user uuid default null)
returns table (endpoint text, p256dh text, auth text)
language sql stable security definer set search_path = '' as $$
  select s.endpoint, s.p256dh, s.auth from public.push_subs s
   join public.editors e on e.user_id = s.user_id
   where p_user is null or s.user_id = p_user;
$$;

-- After sending: gone (404/410) deletes the subscription; other failures count, and 5 in a row delete it.
create or replace function public.push_result(p_endpoint text, p_ok boolean, p_gone boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_gone then delete from public.push_subs where endpoint = p_endpoint;
  elsif p_ok then update public.push_subs set last_sent_at = now(), fails = 0 where endpoint = p_endpoint;
  else
    update public.push_subs set fails = fails + 1 where endpoint = p_endpoint;
    delete from public.push_subs where endpoint = p_endpoint and fails >= 5;
  end if;
end $$;

-- ---- the triggers ----
-- Calls the push function. Never lets a failure here stop the application or claim being saved.
create or replace function public.push_send(p_title text, p_body text, p_url text, p_tag text) returns void
language plpgsql security definer set search_path = '' as $$
declare sec text; fn text;
begin
  if not exists (select 1 from public.push_subs s join public.editors e on e.user_id = s.user_id) then return; end if;
  select decrypted_secret into sec from vault.decrypted_secrets where name = 'push_secret';
  select decrypted_secret into fn from vault.decrypted_secrets where name = 'push_url';
  if sec is null or fn is null then return; end if;
  perform net.http_post(url := fn,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', sec),
    body := jsonb_build_object('title', p_title, 'body', p_body, 'url', p_url, 'tag', p_tag),
    timeout_milliseconds := 30000);
exception when others then
  raise warning 'push_send: %', sqlerrm;
end $$;

create or replace function public.push_on_application() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform public.push_send('Application waiting',
    coalesce(nullif(btrim(new.name), ''), 'Someone') || ' has applied to join. Review it on the Editor dashboard.',
    '/#dashboard', 'application');
  return null;
end $$;

create or replace function public.push_on_claim() returns trigger
language plpgsql security definer set search_path = '' as $$
declare who text; what text;
begin
  select name into who from public.members where user_id = new.user_id;
  select name into what from public.entities where id = new.entity_id;
  perform public.push_send('Claim waiting',
    coalesce(nullif(btrim(who), ''), 'A member') || ' has claimed ' || coalesce(what, new.entity_id) || '. Review it on the Editor dashboard.',
    '/#dashboard', 'claim');
  return null;
end $$;

drop trigger if exists push_application on public.members;
create trigger push_application after update of status on public.members
  for each row when (old.status = 'unconfirmed' and new.status = 'pending')
  execute function public.push_on_application();

drop trigger if exists push_claim on public.claims;
create trigger push_claim after insert on public.claims
  for each row execute function public.push_on_claim();

-- ---- Vault: the caller key and the function's address (next to the remind function's) ----
do $$
declare r text;
begin
  if not exists (select 1 from vault.secrets where name = 'push_secret') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'push_secret', 'Web push: key the database sends to the push function');
  end if;
  if not exists (select 1 from vault.secrets where name = 'push_url') then
    select decrypted_secret into r from vault.decrypted_secrets where name = 'remind_url';
    if r is not null then
      perform vault.create_secret(regexp_replace(r, '/remind$', '/push'), 'push_url', 'Web push: address of the push function');
    end if;
  end if;
end $$;

revoke execute on function public.push_subscribe(text, text, text, text) from public, anon;
grant execute on function public.push_subscribe(text, text, text, text) to authenticated;
revoke execute on function public.push_unsubscribe(text) from public, anon;
grant execute on function public.push_unsubscribe(text) to authenticated;
revoke execute on function public.push_key_ok(text) from public, anon, authenticated;
revoke execute on function public.push_vapid() from public, anon, authenticated;
revoke execute on function public.push_vapid_init(text, text) from public, anon, authenticated;
revoke execute on function public.push_targets(uuid) from public, anon, authenticated;
revoke execute on function public.push_result(text, boolean, boolean) from public, anon, authenticated;
revoke execute on function public.push_send(text, text, text, text) from public, anon, authenticated;
revoke execute on function public.push_on_application() from public, anon, authenticated;
revoke execute on function public.push_on_claim() from public, anon, authenticated;
grant execute on function public.push_key_ok(text) to service_role;
grant execute on function public.push_vapid() to service_role;
grant execute on function public.push_vapid_init(text, text) to service_role;
grant execute on function public.push_targets(uuid) to service_role;
grant execute on function public.push_result(text, boolean, boolean) to service_role;
