-- 0.3.59 (apply AT SHIP TIME, together with the app going live; NOT before: the live 0.3.58 app reads these
-- columns as an anonymous visitor and would fail to load the map).
-- D, 5 Dec 2026: logged-out visitors get the map (who is linked to whom), and on an entry only the title, bio and the
-- number of links. A link's role, note and source are for signed-in readers, members, applicants and editors.
-- Anonymous visitors keep row access through the existing policy; this takes away the detail columns.
revoke select on public.links from anon;
grant select (id, from_id, to_id, cat, context_id, start_date, end_date, created_at, origin, status) on public.links to anon;

-- Rollback: grant select on public.links to anon;
