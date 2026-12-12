-- The Dark Blue Book: enhanced profiles (D, 12 Dec 2026). Spec: claude.ai project doc claude/fans-profiles-crosstabs.md.
-- Optional profile questions for readers (confirmed) and members, 5 points per answer, once per question ever.
-- Questions live in profile_questions so more can be added without changing the app's mechanics (D: "start with that and
-- add more once the mechanics are set up"). First set (D, 12 Dec 2026):
--   year of birth (year only; private toggle, private by default), gender (Male / Female; private toggle, private by
--   default), nationality (not where you live: sailors move around; members already gave it on their application, so
--   it's read from members.nationality and only readers answer it here), home club (your current club; pick it from the
--   book or write it in: writing it in never creates an entry, but editors see which clubs come up most), first boat you
--   raced on (free text, e.g. 'Jackie' my Mirror dinghy; a top list may come later from the answers), personal racing
--   highlight (free text).
-- Every answer is optional; clearing one deletes it (the points stay). Public answers are shown to signed-in readers,
-- members and editors on a member's entry; private ones never next to a name (crosstabs will use them in totals only).

create table public.profile_questions (
  key text primary key check (key ~ '^[a-z0-9_]+$'),
  label text not null check (char_length(label) <= 120),
  kind text not null check (kind in ('year', 'choice', 'nationality', 'club', 'text')),
  options text[] not null default '{}',
  max_len int not null default 280 check (max_len between 1 and 1000),
  can_private boolean not null default false,
  private_default boolean not null default false,
  sort int not null default 100,
  active boolean not null default true
);
alter table public.profile_questions enable row level security;
revoke all on public.profile_questions from anon, authenticated;
grant select on public.profile_questions to anon, authenticated;
create policy "anyone reads profile questions" on public.profile_questions for select to anon, authenticated using (true);

insert into public.profile_questions (key, label, kind, options, max_len, can_private, private_default, sort) values
  ('birth_year', 'Year of birth', 'year', '{}', 4, true, true, 10),
  ('gender', 'Gender', 'choice', '{Male,Female}', 10, true, true, 20),
  ('nationality', 'Nationality', 'nationality', '{}', 3, false, false, 30),
  ('home_club', 'Home club', 'club', '{}', 120, false, false, 40),
  ('first_boat', 'First boat you raced on', 'text', '{}', 120, false, false, 50),
  ('racing_highlight', 'Personal racing highlight', 'text', '{}', 280, false, false, 60);

create table public.profile_answers (
  user_id uuid not null references auth.users(id) on delete cascade,
  question text not null references public.profile_questions(key) on delete cascade,
  value text not null default '',
  entity_id text references public.entities(id) on delete set null,
  private boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, question)
);
create index profile_answers_q on public.profile_answers(question);
alter table public.profile_answers enable row level security;
create policy "own answers read" on public.profile_answers for select to authenticated using (user_id = (select auth.uid()));
revoke all on public.profile_answers from anon, authenticated;
grant select on public.profile_answers to authenticated;

-- points: 5 per answer, once per question ever (ref 'profile:<question>'); readers earn too
insert into public.points_rules (key, points, label) values ('profile_answer', 5, 'Answered a profile question')
on conflict (key) do nothing;

create or replace function public.points_reward_ref(p_user uuid, p_key text, p_ref text, p_note text) returns integer
language plpgsql security definer set search_path = '' as $$
declare r public.points_rules; n integer;
begin
  select * into r from public.points_rules where key = p_key and active;
  if not found then return 0; end if;
  if not public.fan_ok(p_user) then return 0; end if;  -- accepted member or confirmed reader
  insert into public.points_ledger (user_id, delta, reason, note, ref, created_by)
  values (p_user, r.points, 'reward', left(coalesce(p_note, r.label), 200), left(p_ref, 120), null)
  on conflict (user_id, ref) where reason = 'reward' do nothing;
  get diagnostics n = row_count;
  return case when n > 0 then r.points else 0 end;
end $$;
revoke all on function public.points_reward_ref(uuid, text, text, text) from public, anon, authenticated;

-- text in answers: no links (the members' rule, plus any word.word web address) and no HTML (D, 12 Dec 2026)
create or replace function public.profile_text_ok(t text) returns boolean
language sql immutable set search_path = '' as $$
  select public.member_text_ok(t) and t !~ '[<>]' and t !~* '\m[a-z0-9-]+\.[a-z]{2,24}\M'
$$;

-- answer (or change) a question; an empty value clears it. Returns points given (0 if none).
create or replace function public.profile_answer_set(p_question text, p_value text, p_entity text default null,
                                                     p_private boolean default null)
returns integer language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); q public.profile_questions; v text := btrim(coalesce(p_value, '')); ent text := nullif(btrim(coalesce(p_entity, '')), '');
        priv boolean; y int;
begin
  if not public.fan_ok(me) then raise exception 'profile_not_allowed' using errcode = '42501'; end if;
  select * into q from public.profile_questions where key = p_question and active;
  if not found then raise exception 'profile_question' using errcode = 'P0001'; end if;
  if q.kind = 'nationality' and exists (select 1 from public.members where user_id = me and status = 'member') then
    raise exception 'profile_nationality_member' using errcode = 'P0001'; end if;  -- members change it on their profile
  if v = '' and ent is null then
    delete from public.profile_answers where user_id = me and question = q.key; return 0;
  end if;
  if q.kind = 'year' then
    if v !~ '^\d{4}$' then raise exception 'profile_year' using errcode = 'P0001'; end if;
    y := v::int;
    if y < 1910 or y > extract(year from now())::int - 18 then raise exception 'profile_year' using errcode = 'P0001'; end if;
  elsif q.kind = 'choice' then
    if not v = any(q.options) then raise exception 'profile_choice' using errcode = 'P0001'; end if;
  elsif q.kind = 'nationality' then
    if v !~ '^[A-Z]{3}$' then raise exception 'profile_nationality' using errcode = 'P0001'; end if;
  elsif q.kind = 'club' then
    if ent is not null then
      select name into v from public.entities where id = ent and status = 'curated';
      if not found then raise exception 'profile_club' using errcode = 'P0001'; end if;
    end if;
  end if;
  if q.kind <> 'club' then ent := null; end if;
  if char_length(v) > q.max_len then raise exception 'profile_too_long' using errcode = 'P0001'; end if;
  if q.kind in ('text', 'club') and ent is null and not public.profile_text_ok(v) then raise exception 'profile_text' using errcode = 'P0001'; end if;
  priv := case when q.can_private then coalesce(p_private, (select a.private from public.profile_answers a where a.user_id = me and a.question = q.key), q.private_default) else false end;
  insert into public.profile_answers (user_id, question, value, entity_id, private)
  values (me, q.key, v, ent, priv)
  on conflict (user_id, question) do update set value = excluded.value, entity_id = excluded.entity_id,
    private = excluded.private, updated_at = now();
  return public.points_reward_ref(me, 'profile_answer', 'profile:' || q.key, 'Answered: ' || q.label);
end $$;
revoke execute on function public.profile_answer_set(text, text, text, boolean) from public, anon;
grant execute on function public.profile_answer_set(text, text, text, boolean) to authenticated;

-- a member's public answers, for their entry: signed-in readers, members and editors only
create or replace function public.profile_answers_of(p_person text)
returns table (question text, label text, value text, entity_id text, sort int)
language sql stable security definer set search_path to '' as $$
  select a.question, q.label, a.value, a.entity_id, q.sort
    from public.profile_answers a
    join public.profile_questions q on q.key = a.question and q.active
    join public.members m on m.user_id = a.user_id and m.status = 'member' and m.entity_id = p_person
   where not a.private and (public.fan_ok((select auth.uid())) or public.is_editor())
   order by q.sort
$$;
revoke execute on function public.profile_answers_of(text) from public, anon;
grant execute on function public.profile_answers_of(text) to authenticated;

-- for editors: home clubs written in that aren't picked from the book, most mentioned first
create or replace function public.profile_clubs_missing(p_limit int default 20)
returns table (club text, n int)
language sql stable security definer set search_path to '' as $$
  select min(a.value), count(*)::int
    from public.profile_answers a
   where a.question = 'home_club' and a.entity_id is null and public.is_editor()
   group by lower(btrim(a.value))
   order by count(*) desc, min(a.value)
   limit greatest(1, least(coalesce(p_limit, 20), 100))
$$;
revoke execute on function public.profile_clubs_missing(int) from public, anon;
grant execute on function public.profile_clubs_missing(int) to authenticated;

-- members gave their nationality on their application: that counts as an answer (5 points, once)
select public.points_reward_ref(user_id, 'profile_answer', 'profile:nationality', 'Answered: Nationality')
  from public.members where status = 'member' and coalesce(nationality, '') <> '';
