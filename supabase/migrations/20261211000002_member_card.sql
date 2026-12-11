-- 0.6.6: the member's card (D, 11 Dec 2026). Spec: claude/member-card.md in the project.
-- Every listed member gets a card on their Dashboard: a QR code for app.darkbluebook.com/?card=<invite code>.
-- Scanning it opens a card page (photo, name, current roles, bio) with one action: save the person and add a note,
-- filled in with where and when you met. The card code is the member's invite code, so the scan also counts as a referral.
-- Someone with no account can write the note first and join as a reader; the note travels with the sign-up (held here)
-- and lands on their account, with a bookmark, the first time they're signed in, on any device.
-- Additive only: one table, three functions.

-- The card page. Shown because the member shared their card on purpose, so it includes their current roles, which
-- anonymous visitors otherwise can't read (links_public_columns, 5 Dec 2026). Contact details stay paid-only.
-- event: an event the member said they're attending that's on around today (a day either side, for time zones),
-- so the scanner's note can read "Met at <event>". The card owner sees on their Dashboard what scanners will see.
create or replace function public.card_view(p_code text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'entity_id', m.entity_id,
    'name', m.name,
    'photo_path', case when m.show_photo then m.photo_path end,
    'bio', m.bio,
    'founding', exists (select 1 from public.billing b where b.user_id = m.user_id and b.plan = 'founding' and b.status = 'paid'),
    'roles', coalesce((
      select jsonb_agg(jsonb_build_object('role', l.role, 'other_id', o.id, 'other_name', o.name, 'other_type', o.type, 'cat', l.cat)
                       order by l.cat = 'ppl' desc, l.start_date desc)
        from public.links l
        join public.entities o on o.id = case when l.from_id = m.entity_id then l.to_id else l.from_id end and o.status = 'curated'
       where (l.from_id = m.entity_id or l.to_id = m.entity_id) and l.end_date = '' and l.status = 'curated'
         and not (l.role = 'Listed in' and o.id = 'darkbluebook')), '[]'::jsonb),
    'event', (
      select jsonb_build_object('id', e.id, 'name', e.name)
        from public.event_attendance a join public.entities e on e.id = a.event_id and e.status = 'curated'
       where a.user_id = m.user_id and e.start_date is not null
         and current_date between e.start_date - 1 and coalesce(e.end_date, e.start_date) + 1
       order by e.start_date desc limit 1))
  from public.members m
  join public.entities en on en.id = m.entity_id and en.status = 'curated'
  where m.ref_code = lower(btrim(p_code)) and m.status = 'member'
    and lower(btrim(coalesce(p_code, ''))) ~ '^[a-z0-9]{8}$';
$$;
revoke all on function public.card_view(text) from public;
grant execute on function public.card_view(text) to anon, authenticated;

-- Notes written on a card before the scanner had an account. Only for brand-new reader sign-ups (the reader Edge
-- Function holds the note once reader_signup says 'unconfirmed'), so nobody can plant a note on an existing account.
-- Goes with the sign-up if it's never confirmed (7 days, readers' own tidy-up), and once it's been claimed.
create table if not exists public.card_holds (
  id uuid primary key,                                  -- the note's id, made on the scanner's device (no duplicates)
  user_id uuid not null references public.readers (user_id) on delete cascade,
  entity_id text not null references public.entities (id) on delete cascade,
  body text not null default '' check (char_length(body) <= 2000),
  created_at timestamptz not null default now()
);
create index if not exists card_holds_user on public.card_holds (user_id);
alter table public.card_holds enable row level security;
revoke all on public.card_holds from anon, authenticated;

create or replace function public.card_hold(p_user uuid, p_code text, p_id uuid, p_body text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare eid text;
begin
  if not exists (select 1 from public.readers where user_id = p_user and status = 'unconfirmed') then return false; end if;
  select m.entity_id into eid from public.members m
   where m.ref_code = lower(btrim(p_code)) and m.status = 'member' and m.entity_id is not null;
  if eid is null or p_id is null then return false; end if;
  delete from public.card_holds where user_id = p_user;   -- one held card per sign-up
  insert into public.card_holds (id, user_id, entity_id, body)
  values (p_id, p_user, eid, left(btrim(coalesce(p_body, '')), 2000))
  on conflict (id) do nothing;
  return true;
end $$;
revoke all on function public.card_hold(uuid, text, uuid, text) from public, anon, authenticated;

-- The app calls this once signed in: held cards become a private note and a bookmark on the card's entry.
create or replace function public.card_claim() returns int
language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); h record; n int := 0;
begin
  if me is null or not (public.is_member() or public.is_reader()) then return 0; end if;
  for h in select c.*, e.name as ename from public.card_holds c join public.entities e on e.id = c.entity_id where c.user_id = me loop
    if btrim(h.body) <> '' then
      insert into public.notes (id, entity_id, ref_label, body, created_at, updated_at)
      values (h.id, h.entity_id, left(h.ename, 200), h.body, h.created_at, now())
      on conflict (id) do nothing;
    end if;
    insert into public.bookmarks (entity_id) values (h.entity_id)
    on conflict (user_id, entity_id) do update set deleted_at = null, updated_at = now();
    n := n + 1;
  end loop;
  delete from public.card_holds where user_id = me;
  return n;
end $$;
revoke all on function public.card_claim() from public, anon;
grant execute on function public.card_claim() to authenticated;
