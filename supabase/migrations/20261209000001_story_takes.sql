-- 0.5.7: Editor's take on news stories (D, 9 Dec 2026). A short line in the editor's own words under a story
-- ("one of the best articles about SailGP economics you will read"), signed, e.g. "Dave, Editor". Up to 280
-- characters so it stays a recommendation, never a summary of the original. Stories with a take are the
-- Editor's picks. Additive: the 5-argument save_story stays for the live app until this ships.
alter table public.stories add column if not exists take text not null default '' check (char_length(take) <= 280);
alter table public.stories add column if not exists take_by text not null default '' check (char_length(take_by) <= 60);

create or replace function public.save_story(p_id uuid, p_url text, p_title text, p_published date, p_entities text[], p_take text, p_take_by text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare sid uuid := p_id; u text := btrim(coalesce(p_url, '')); tk text := btrim(coalesce(p_take, ''));
  tb text := case when btrim(coalesce(p_take, '')) = '' then '' else btrim(coalesce(p_take_by, '')) end;
begin
  if not public.is_editor() then raise exception 'editors only'; end if;
  if coalesce(array_length(p_entities, 1), 0) = 0 then raise exception 'Tag at least one entry'; end if;
  if char_length(tk) > 280 then raise exception 'Keep the editor''s take to 280 characters'; end if;
  if sid is null then
    if exists (select 1 from public.stories where url = u) then raise exception 'That story is already in the book'; end if;
    insert into public.stories (url, title, published, take, take_by) values (u, btrim(coalesce(p_title, '')), p_published, tk, left(tb, 60)) returning id into sid;
  else
    update public.stories set url = u, title = btrim(coalesce(p_title, '')), published = p_published, take = tk, take_by = left(tb, 60), updated_at = now() where id = sid;
    if not found then raise exception 'Story not found'; end if;
    delete from public.story_entities where story_id = sid;
  end if;
  insert into public.story_entities (story_id, entity_id)
    select sid, e.id from public.entities e where e.id = any (p_entities) on conflict do nothing;
  return sid;
end $$;
revoke all on function public.save_story(uuid, text, text, date, text[], text, text) from public;
grant execute on function public.save_story(uuid, text, text, date, text[], text, text) to authenticated;
revoke execute on function public.save_story(uuid, text, text, date, text[], text, text) from anon; -- Supabase grants anon by default
