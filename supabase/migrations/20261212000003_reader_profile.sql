-- The Dark Blue Book: readers get a profile (D, 12 Dec 2026): a photo and a bio if they want, but no node on the map and
-- none of the role stuff. Their profile page will show to others once crosstabs gives everyone a page; until then the
-- photo and bio are only on their own Dashboard and profile page. Same photo rules as members (400px JPEG made in the
-- browser, own folder in the avatars bucket); 10 points for a photo, once (same reward key as members, so a reader who is
-- later listed isn't paid twice). Bio: up to 500 characters, no web addresses, email addresses or HTML.

alter table public.readers
  add column if not exists photo_path text check (photo_path is null or photo_path ~ '^[0-9a-f-]{36}/[0-9]{10,16}\.jpg$'),
  add column if not exists bio text not null default '' check (char_length(bio) <= 500);

create policy "readers add their own photo" on storage.objects for insert to authenticated
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text
              and exists (select 1 from public.readers r where r.user_id = (select auth.uid()) and r.status = 'reader'));

-- a reader saves their bio and/or photo (pass null to leave one as it is; '' clears it). Returns points given.
create or replace function public.reader_profile_save(p_bio text default null, p_photo text default null) returns integer
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); b text := btrim(coalesce(p_bio, '')); ph text := nullif(btrim(coalesce(p_photo, '')), '');
begin
  if not exists (select 1 from public.readers where user_id = me and status = 'reader') then
    raise exception 'reader_only' using errcode = '42501'; end if;
  if p_bio is not null then
    if char_length(b) > 500 then raise exception 'profile_too_long' using errcode = 'P0001'; end if;
    if b <> '' and not public.profile_text_ok(b) then raise exception 'profile_text' using errcode = 'P0001'; end if;
    update public.readers set bio = b, updated_at = now() where user_id = me;
  end if;
  if p_photo is not null then
    if ph is not null and split_part(ph, '/', 1) <> me::text then raise exception 'profile_photo_path' using errcode = 'P0001'; end if;
    update public.readers set photo_path = ph, updated_at = now() where user_id = me;
    if ph is not null then
      return public.points_reward_ref(me, 'profile_photo', 'profile_photo', 'Added a profile photo');
    end if;
  end if;
  return 0;
end $$;
revoke execute on function public.reader_profile_save(text, text) from public, anon;
grant execute on function public.reader_profile_save(text, text) to authenticated;
