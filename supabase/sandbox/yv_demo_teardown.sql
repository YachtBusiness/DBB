-- SANDBOX ONLY (dbb-sandbox). Archives the Yachting Ventures directory demo (1 Dec 2026): removes its data, its demo
-- accounts and the communities layer, and puts the book's checks and access rules back exactly as they are on live.
--
-- Restore later, in this order:
--   1. supabase/migrations/20261127000001_communities.sql   (the communities layer)
--   2. supabase/sandbox/yv_demo_seed.sql                     (YV startups, founders, fields, demo accounts)
-- The front end lives at app/yv/index.html on the yv-demo branch.

-- demo accounts
delete from auth.identities where user_id in (select id from auth.users where email in ('yv-admin@example.com','yv-investor@example.com','yv-founder@example.com'));
delete from auth.users where email in ('yv-admin@example.com','yv-investor@example.com','yv-founder@example.com');

-- functions and tables
drop function if exists public.community_directory(text);
drop function if exists public.community_book_hats(text, text);
drop function if exists public.community_set_share(text, text, boolean);
drop function if exists public.community_save_value(text, text, text, jsonb);
drop function if exists public.community_me(text);
drop function if exists public.community_vis_rank(text);
drop table if exists public.community_values, public.community_users, public.community_fields, public.community_members, public.communities;

-- community-only entries and links (YV startups and founders not in the book)
delete from public.links where origin = 'community' or status = 'community';
delete from public.entities where origin = 'community';

-- checks back to live
alter table public.entities drop constraint entities_status_check;
alter table public.entities add constraint entities_status_check check (status in ('curated','draft','hidden'));
alter table public.links drop constraint links_status_check;
alter table public.links add constraint links_status_check check (status in ('curated','draft','hidden'));
alter table public.entities drop constraint entities_origin_check;
alter table public.entities add constraint entities_origin_check check (origin in ('editorial','member'));
alter table public.links drop constraint links_origin_check;
alter table public.links add constraint links_origin_check check (origin in ('editorial','member'));

-- access rules back to live
drop policy "public reads curated entities" on public.entities;
create policy "public reads curated entities" on public.entities for select to anon, authenticated
  using (status = 'curated' or (select public.is_editor()));
drop policy "editors write entities" on public.entities;
create policy "editors write entities" on public.entities for all to authenticated
  using ((select public.is_editor())) with check ((select public.is_editor()));
drop policy "public reads curated links" on public.links;
create policy "public reads curated links" on public.links for select to anon, authenticated
  using (status = 'curated' or (select public.is_editor()));
drop policy "editors write links" on public.links;
create policy "editors write links" on public.links for all to authenticated
  using ((select public.is_editor())) with check ((select public.is_editor()));
