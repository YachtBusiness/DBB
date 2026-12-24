-- D, 24 Dec 2026: the owner's account (no member or reader record) shows the book's logo instead of a blank photo.
-- A photo starting with "/" is a file of the app itself, not one in the avatars bucket.
create or replace function crosstabs_host.person(p_user uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  select coalesce(
    (select jsonb_build_object('name', m.name, 'photo', case when m.show_photo then m.photo_path end, 'link', case when e.id is not null then 'e:' || e.id end)
       from public.members m left join public.entities e on e.id = m.entity_id and e.status = 'curated'
      where m.user_id = p_user and m.status = 'member'),
    (select jsonb_build_object('name', r.name, 'photo', r.photo_path, 'link', case when r.page_on and r.page_code is not null then 'p:' || r.page_code end)
       from public.readers r where r.user_id = p_user and r.status = 'reader'),
    (select jsonb_build_object('name', 'Editor', 'photo', case when ed.role = 'owner' then '/icons/icon-180.png' end, 'link', null)
       from public.editors ed where ed.user_id = p_user), -- D, 13 Dec: editor-only accounts
    jsonb_build_object('name', 'Former account', 'photo', null, 'link', null))
$$;
