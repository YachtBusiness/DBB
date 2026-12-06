-- 0.5.1 (D, 6 Dec 2026): paying members see other members' contact details.
-- A member's contact email and WhatsApp/mobile, each only if that member ticked "show to paid members", are returned by
-- member_contacts() to callers who are paid (members.tier = 'paid', i.e. paying or given free access) or editors.
-- Everyone else gets nothing. The members table itself stays closed; this function is the only way in.
-- public_profiles() gains has_contact (a yes/no, no details), so others can see that a member is reachable by paid members.
create or replace function public.member_contacts() returns table (entity_id text, contact_email text, phone text)
language sql stable security definer set search_path = '' as $$
  select m.entity_id,
         case when m.show_email and coalesce(m.contact_email, '') <> '' then m.contact_email end,
         case when m.show_phone and coalesce(m.phone, '') <> '' then m.phone end
    from public.members m
    join public.entities e on e.id = m.entity_id and e.status = 'curated'
   where m.status = 'member'
     and ((m.show_email and coalesce(m.contact_email, '') <> '') or (m.show_phone and coalesce(m.phone, '') <> ''))
     and (public.is_editor()
          or exists (select 1 from public.members me where me.user_id = (select auth.uid()) and me.status = 'member' and me.tier = 'paid'));
$$;
revoke execute on function public.member_contacts() from public, anon;
grant execute on function public.member_contacts() to authenticated;

drop function if exists public.public_profiles();
create function public.public_profiles()
returns table (entity_id text, name text, nationality text, member_since timestamptz, photo_path text, bio text,
               linkedin text, instagram text, other_social text, founding boolean, has_contact boolean)
language sql stable security definer set search_path = '' as $$
  select m.entity_id, m.name, m.nationality, m.accepted_at,
         case when m.show_photo then m.photo_path end,
         m.bio,
         case when m.show_linkedin then m.linkedin else '' end,
         case when m.show_social then m.instagram else '' end,
         case when m.show_social then m.other_social else '' end,
         exists (select 1 from public.billing b where b.user_id = m.user_id and b.plan = 'founding' and b.status = 'paid'),
         (m.show_email and coalesce(m.contact_email, '') <> '') or (m.show_phone and coalesce(m.phone, '') <> '')
  from public.members m
  join public.entities e on e.id = m.entity_id and e.status = 'curated'
  where m.status = 'member';
$$;
grant execute on function public.public_profiles() to anon, authenticated;
