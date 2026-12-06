-- 0.5 (D, 6 Dec 2026): Founding members get a designation on their public profile.
-- public_profiles() gains a last column, founding (true once Founding has been paid and not refunded). Only that yes/no
-- is public; billing itself stays private. Added last so an app that doesn't know the column is unaffected.
drop function if exists public.public_profiles();
create function public.public_profiles()
returns table (entity_id text, name text, nationality text, member_since timestamptz, photo_path text, bio text,
               linkedin text, instagram text, other_social text, founding boolean)
language sql stable security definer set search_path = '' as $$
  select m.entity_id, m.name, m.nationality, m.accepted_at,
         case when m.show_photo then m.photo_path end,
         m.bio,
         case when m.show_linkedin then m.linkedin else '' end,
         case when m.show_social then m.instagram else '' end,
         case when m.show_social then m.other_social else '' end,
         exists (select 1 from public.billing b where b.user_id = m.user_id and b.plan = 'founding' and b.status = 'paid')
  from public.members m
  join public.entities e on e.id = m.entity_id and e.status = 'curated'
  where m.status = 'member';
$$;
grant execute on function public.public_profiles() to anon, authenticated;
