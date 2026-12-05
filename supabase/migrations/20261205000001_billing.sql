-- 0.5 (D, 5 Dec 2026): payments through Stripe Managed Payments (Stripe is merchant of record).
-- Two products: The Dark Blue Book Membership (USD 49.99 a year, subscription) and Founding Member (USD 199 once,
-- base membership with no renewals, open until 1.0, no cap).
--
-- members.tier stays the one switch every paid feature checks ('free' or 'paid'). It is now worked out by
-- public.sync_member_tier from two sources:
--   * billing: the member's Stripe record, written only by the stripe-webhook Edge Function (service role);
--   * members.comp: paid features given by an editor (set_member_tier), e.g. founding friends or testing.
-- Paid when comp is on, or Founding has been paid, or the yearly subscription is active, trialing or past_due
-- (past_due keeps access while Stripe retries the card; it lapses when Stripe gives up and cancels).
-- Card details never touch the app or the database.

alter table public.members add column if not exists comp boolean not null default false;
-- anyone an editor switched on before payments keeps it, as comp
update public.members set comp = true where tier = 'paid';

create table if not exists public.billing (
  user_id uuid primary key references public.members(user_id) on delete cascade,
  stripe_customer text unique,
  plan text check (plan in ('yearly', 'founding')),
  status text not null default 'none',   -- Stripe subscription status, or 'paid' / 'refunded' for Founding
  subscription_id text unique,
  current_period_end timestamptz,
  cancel_at_period_end boolean not null default false,
  founding_paid_at timestamptz,
  updated_at timestamptz not null default now()
);
alter table public.billing enable row level security;
create policy "billing read own row, editors read all" on public.billing for select to authenticated
  using (user_id = (select auth.uid()) or (select public.is_editor()));
revoke all on public.billing from anon, authenticated;
grant select on public.billing to authenticated;

-- Stripe events already handled, so a resent webhook does nothing twice.
create table if not exists public.stripe_events (
  id text primary key,
  type text not null,
  received_at timestamptz not null default now()
);
alter table public.stripe_events enable row level security;
revoke all on public.stripe_events from anon, authenticated;

create or replace function public.sync_member_tier(p_user uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare t text;
begin
  select case when m.comp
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
revoke execute on function public.sync_member_tier(uuid) from public, anon, authenticated;
grant execute on function public.sync_member_tier(uuid) to service_role;

-- Editors' switch now sets comp; the tier follows (a paying member stays paid if comp is switched off).
create or replace function public.set_member_tier(p_user uuid, p_tier text) returns text
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_editor() then raise exception 'not_editor' using errcode = '42501'; end if;
  if p_tier not in ('free', 'paid') then raise exception 'bad_tier' using errcode = 'P0001'; end if;
  update public.members set comp = (p_tier = 'paid'), updated_at = now() where user_id = p_user and status = 'member';
  if not found then raise exception 'not_member' using errcode = 'P0001'; end if;
  return public.sync_member_tier(p_user);
end $$;

-- Called only by the stripe-webhook Edge Function. p carries the event id and type, the member, and the
-- fields that changed. Returns false if the event was handled before.
create or replace function public.billing_record(p jsonb) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid := (p->>'user_id')::uuid;
begin
  if p->>'event_id' is not null then
    insert into public.stripe_events (id, type) values (p->>'event_id', coalesce(p->>'event_type', ''))
      on conflict (id) do nothing;
    if not found then return false; end if;
  end if;
  if uid is null or not exists (select 1 from public.members where user_id = uid) then return true; end if;
  insert into public.billing (user_id) values (uid) on conflict (user_id) do nothing;
  update public.billing b set
    stripe_customer = coalesce(p->>'customer', b.stripe_customer),
    -- a Founding member who once had a yearly subscription stays Founding
    plan = case when b.plan = 'founding' and b.status = 'paid' and p->>'plan' = 'yearly' then b.plan
                else coalesce(p->>'plan', b.plan) end,
    status = case when b.plan = 'founding' and b.status = 'paid' and p->>'plan' = 'yearly' then b.status
                  else coalesce(p->>'status', b.status) end,
    subscription_id = coalesce(p->>'subscription_id', b.subscription_id),
    current_period_end = coalesce((p->>'current_period_end')::timestamptz, b.current_period_end),
    cancel_at_period_end = coalesce((p->>'cancel_at_period_end')::boolean, b.cancel_at_period_end),
    founding_paid_at = coalesce((p->>'founding_paid_at')::timestamptz, b.founding_paid_at),
    updated_at = now()
   where b.user_id = uid;
  perform public.sync_member_tier(uid);
  return true;
end $$;
revoke execute on function public.billing_record(jsonb) from public, anon, authenticated;
grant execute on function public.billing_record(jsonb) to service_role;
