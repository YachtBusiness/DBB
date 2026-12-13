-- Crosstabs: the host adapter for The Dark Blue Book (D, 13 Dec 2026). Spec: claude.ai project doc
-- claude/fans-profiles-crosstabs.md, section "Crosstabs: built as a module".
--
-- Crosstabs (polls with visible voters and results cut by group) is built as a module so it can be cloned for other
-- sites: its tables and logic live in schema `crosstabs` (migration ..._crosstabs_core.sql) and know nothing about the
-- book. Everything site-specific is in this schema, `crosstabs_host`: who may vote, create, see results and cut them,
-- who moderates, how a person is named and linked, which groups a person belongs to, what a poll option can link to,
-- and the settings. To clone: copy the core migration and app/crosstabs/, then write this file for the other site.
--
-- The book's rules (D, 13 Dec 2026): anyone signed in (confirmed readers and accepted members) votes and creates polls;
-- everyone sees the overall results (D, 13 Dec: visitors and embeds too); signed-in readers and members see who voted; the crosstab cuts are
-- for paying "superfans" (for now: paid members and editors; a Superfan product comes later); editors moderate, feature
-- polls and mark the right answer.

create schema if not exists crosstabs_host;
revoke all on schema crosstabs_host from public, anon, authenticated;

create table crosstabs_host.settings (key text primary key, value text not null);
insert into crosstabs_host.settings values
  ('min_group', '5'),          -- groups smaller than this are hidden when the cut uses a private answer
  ('max_options', '20'),        -- D, 13 Dec: 14 SailGP teams; the app's maxOptions matches
  ('create_per_day', '5'),
  ('fan_groups', '12'),        -- the cut "Fan of" shows the biggest N fan groups
  ('teaser_dim', 'role'),      -- the one cut everyone (visitors too) sees on featured polls, as a taste of crosstabs
  ('index_min_votes', '5'),    -- a poll's public page may be indexed by search engines once featured or with this many votes
  ('public_totals', 'true');   -- overall results (bars, averages) for everyone, visitors and embeds included; who voted and the cuts stay signed-in / paid
revoke all on crosstabs_host.settings from public, anon, authenticated;

create or replace function crosstabs_host.setting(p_key text) returns text
language sql stable security definer set search_path to '' as $$ select value from crosstabs_host.settings where key = p_key $$;

-- who may do what
create or replace function crosstabs_host.can_vote(p_user uuid) returns boolean   -- editors too, even without a member or reader record
language sql stable security definer set search_path to '' as $$
  select p_user is not null and (public.fan_ok(p_user) or exists (select 1 from public.editors e where e.user_id = p_user)) $$;
create or replace function crosstabs_host.can_create(p_user uuid) returns boolean   -- editors too, even without a member or reader record
language sql stable security definer set search_path to '' as $$
  select p_user is not null and (public.fan_ok(p_user) or exists (select 1 from public.editors e where e.user_id = p_user)) $$;
create or replace function crosstabs_host.is_moderator(p_user uuid) returns boolean
language sql stable security definer set search_path to '' as $$ select exists (select 1 from public.editors e where e.user_id = p_user) $$;
create or replace function crosstabs_host.can_see_results(p_user uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select p_user is not null and (public.fan_ok(p_user) or crosstabs_host.is_moderator(p_user)) $$;
create or replace function crosstabs_host.can_crosstab(p_user uuid) returns boolean   -- the paid "superfan" part
language sql stable security definer set search_path to '' as $$
  select crosstabs_host.is_moderator(p_user)
      or exists (select 1 from public.members m where m.user_id = p_user and m.status = 'member' and m.tier = 'paid') $$;

-- text people type (questions, notes, options): no web addresses, email addresses or HTML
create or replace function crosstabs_host.text_ok(t text) returns boolean
language sql immutable set search_path to '' as $$ select public.profile_text_ok(coalesce(t, '')) $$;

-- how a person shows: name, photo and where their name links (e:<entry id> for members, p:<code> for readers)
create or replace function crosstabs_host.person(p_user uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  select coalesce(
    (select jsonb_build_object('name', m.name, 'photo', case when m.show_photo then m.photo_path end, 'link', case when e.id is not null then 'e:' || e.id end)
       from public.members m left join public.entities e on e.id = m.entity_id and e.status = 'curated'
      where m.user_id = p_user and m.status = 'member'),
    (select jsonb_build_object('name', r.name, 'photo', r.photo_path, 'link', case when r.page_on and r.page_code is not null then 'p:' || r.page_code end)
       from public.readers r where r.user_id = p_user and r.status = 'reader'),
    case when exists (select 1 from public.editors ed where ed.user_id = p_user) then jsonb_build_object('name', 'Editor', 'photo', null, 'link', null) end, -- D, 13 Dec: editor-only accounts
    jsonb_build_object('name', 'Former account', 'photo', null, 'link', null))
$$;

-- the other way round: a person's link (e:<entry id> or p:<code>) to their account, for "polls on their profile"
create or replace function crosstabs_host.person_user(p_link text) returns uuid
language sql stable security definer set search_path to '' as $$
  select case
    when p_link like 'e:%' then (select m.user_id from public.members m where m.entity_id = substr(p_link, 3) and m.status = 'member' limit 1)
    when p_link like 'p:%' then (select r.user_id from public.readers r where r.page_code = substr(p_link, 3) and r.status = 'reader' and r.page_on)
  end
$$;

-- what an option can link to: an entry in the book
create or replace function crosstabs_host.ref_label(p_ref text) returns text
language sql stable security definer set search_path to '' as $$ select name from public.entities where id = p_ref and status = 'curated' $$;

-- the groups results can be cut by. private = built from answers people keep private (only shown as totals, and only
-- for groups of at least min_group people)
create or replace function crosstabs_host.dims() returns table (dim text, label text, private boolean, sort int)
language sql immutable set search_path to '' as $$
  values ('role', 'Members and fans', false, 10), ('fan', 'Fan of', false, 20), ('nationality', 'Nationality', false, 30),
         ('age', 'Age', true, 40), ('gender', 'Gender', true, 50), ('club', 'Home club', false, 60)
$$;

-- which groups a person is in (one row per group; a fan of three entries is in three "fan" groups)
create or replace function crosstabs_host.groups(p_user uuid) returns table (dim text, val text, label text)
language sql stable security definer set search_path to '' as $$
  select 'role', case when exists (select 1 from public.editors e where e.user_id = p_user) then 'editor'
                      when exists (select 1 from public.members m where m.user_id = p_user and m.status = 'member') then 'member'
                      else 'fan' end,
         case when exists (select 1 from public.editors e where e.user_id = p_user) then 'Editors'
              when exists (select 1 from public.members m where m.user_id = p_user and m.status = 'member') then 'Members (in the book)'
              else 'Fans (readers)' end
  union all
  select 'fan', f.entity_id, e.name from public.fans f join public.entities e on e.id = f.entity_id and e.status = 'curated' where f.user_id = p_user
  union all
  select 'nationality', n.v, n.v from (
    select coalesce((select m.nationality from public.members m where m.user_id = p_user and m.status = 'member'),
                    (select a.value from public.profile_answers a where a.user_id = p_user and a.question = 'nationality')) v) n
   where n.v is not null and n.v <> ''
  union all
  select 'age', b.band, b.band from (
    select case when y.age < 30 then '18–29' when y.age < 40 then '30–39' when y.age < 50 then '40–49'
                when y.age < 60 then '50–59' else '60+' end band
      from (select extract(year from now())::int - a.value::int age from public.profile_answers a
             where a.user_id = p_user and a.question = 'birth_year' and a.value ~ '^\d{4}$') y) b
  union all
  select 'gender', a.value, a.value from public.profile_answers a where a.user_id = p_user and a.question = 'gender'
  union all
  select 'club', coalesce(a.entity_id, lower(btrim(a.value))), coalesce((select e.name from public.entities e where e.id = a.entity_id), a.value)
    from public.profile_answers a where a.user_id = p_user and a.question = 'home_club'
$$;

revoke all on all functions in schema crosstabs_host from public, anon, authenticated;

-- polls posted as a page of the host site (D, 13 Dec 2026): owners and managers of an entry in the book (an
-- organisation, team, club, event...) can post a poll as that entry, free. The person who posted it is recorded.
create or replace function crosstabs_host.can_post_as(p_user uuid, p_ref text) returns boolean
language sql stable security definer set search_path to '' as $$
  select p_user is not null and p_ref is not null and exists (select 1 from public.org_roles r join public.members m on m.user_id = r.user_id and m.status = 'member'
                                                               where r.entity_id = p_ref and r.user_id = p_user) $$;
create or replace function crosstabs_host.pages_for(p_user uuid) returns table (ref text, name text)
language sql stable security definer set search_path to '' as $$
  select e.id, e.name from public.org_roles r join public.entities e on e.id = r.entity_id and e.status = 'curated'
   join public.members m on m.user_id = r.user_id and m.status = 'member'
   where r.user_id = p_user order by e.name $$;
create or replace function crosstabs_host.page(p_ref text) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('name', e.name, 'photo', null, 'link', 'e:' || e.id, 'page', true) from public.entities e where e.id = p_ref $$;
-- embedding a poll on another website is for paying members (and editors), for polls they made or manage
create or replace function crosstabs_host.can_embed(p_user uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select crosstabs_host.is_moderator(p_user)
      or exists (select 1 from public.members m where m.user_id = p_user and m.status = 'member' and m.tier = 'paid') $$;

revoke all on all functions in schema crosstabs_host from public, anon, authenticated;

-- pages a moderator can show a poll on: any entry but a person (D: polls about Ben Ainslie don't go on his profile)
create or replace function crosstabs_host.page_ok(p_ref text) returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.entities e where e.id = p_ref and e.type not in ('person', 'group')) $$;
revoke all on function crosstabs_host.page_ok(text) from public, anon, authenticated;
