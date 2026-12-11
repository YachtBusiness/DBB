-- D, 11 Dec 2026: feedback and error reports only from signed-in accounts (every account has confirmed its email
-- through the sign-in link), so the editors' queue can't be spammed by anonymous visitors.
-- The report carries the account's own email (not whatever was typed) and its user id; 10 an hour per account,
-- on top of the existing 60 an hour overall. Messages' reports (msg_report, security definer) are unaffected.
drop policy if exists "anyone sends a report" on public.reports;
drop policy if exists "signed-in accounts send a report" on public.reports;
create policy "signed-in accounts send a report" on public.reports for insert to authenticated
  with check (status = 'open' and editor_note = '' and resolved_at is null and resolved_by is null
    and user_id = (select auth.uid()));
revoke insert on public.reports from anon;

create or replace function public.reports_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := (select auth.uid()); v_email text;
begin
  if (select count(*) from public.reports where created_at > now() - interval '1 hour') >= 60 then
    raise exception 'reports_rate_limit' using errcode = 'P0001';
  end if;
  if v_uid is not null then
    -- reports sent by the app as a signed-in account: its confirmed email, its id, and a per-account brake
    select u.email into v_email from auth.users u where u.id = v_uid;
    if v_email is not null then new.email := v_email; end if;
    new.user_id := coalesce(new.user_id, v_uid);
    if new.kind in ('feedback', 'error')
       and (select count(*) from public.reports where user_id = v_uid and created_at > now() - interval '1 hour') >= 10 then
      raise exception 'reports_rate_limit' using errcode = 'P0001';
    end if;
  end if;
  return new;
end $$;
