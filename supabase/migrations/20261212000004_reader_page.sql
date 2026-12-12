-- The Dark Blue Book: a profile link for readers (D, 12 Dec 2026). Members stay on their entry for now.
-- Each reader gets a short code and a page at <app>#p=<code> showing their photo, name, bio, public About you answers
-- and what they're a fan of. Anyone with the link can view it, logged out included (they chose to share it, like the
-- member's card page); a switch on their profile turns the page off. Private answers never appear. Not listed in
-- search or on the map. Their name in an entry's Fans list links to the page while it's on. The first piece of the
-- crosstabs person page.

alter table public.readers
  add column if not exists page_code text unique check (page_code is null or page_code ~ '^[a-z0-9]{8}$'),
  add column if not exists page_on boolean not null default true;

-- the signed-in reader's own code, made the first time it's asked for
create or replace function public.reader_page_code() returns text
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); c text;
begin
  select page_code into c from public.readers where user_id = me and status = 'reader';
  if not found then raise exception 'reader_only' using errcode = '42501'; end if;
  if c is not null then return c; end if;
  loop
    c := lower(substr(translate(encode(extensions.gen_random_bytes(10), 'base64'), '+/=OoIl01', ''), 1, 8));
    exit when length(c) = 8 and not exists (select 1 from public.readers where page_code = c);
  end loop;
  update public.readers set page_code = c where user_id = me;
  return c;
end $$;
revoke execute on function public.reader_page_code() from public, anon;
grant execute on function public.reader_page_code() to authenticated;

create or replace function public.reader_page_set(p_on boolean) returns void
language sql security definer set search_path to '' as $$
  update public.readers set page_on = coalesce(p_on, true), updated_at = now() where user_id = (select auth.uid()) and status = 'reader'
$$;
revoke execute on function public.reader_page_set(boolean) from public, anon;
grant execute on function public.reader_page_set(boolean) to authenticated;

-- the page: anyone with the code, while the reader has it on
create or replace function public.reader_page(p_code text) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object(
    'name', r.name, 'photo_path', r.photo_path, 'bio', r.bio, 'since', coalesce(r.confirmed_at, r.signed_up_at),
    'answers', coalesce((select jsonb_agg(jsonb_build_object('question', a.question, 'label', q.label, 'value', a.value, 'entity_id', a.entity_id) order by q.sort)
                         from public.profile_answers a join public.profile_questions q on q.key = a.question and q.active
                        where a.user_id = r.user_id and not a.private), '[]'),
    'fan_of', coalesce((select jsonb_agg(jsonb_build_object('entity_id', f.entity_id, 'since', f.created_at) order by f.created_at)
                        from public.fans f join public.entities e on e.id = f.entity_id and e.status = 'curated'
                       where f.user_id = r.user_id), '[]'))
    from public.readers r
   where r.page_code = lower(btrim(p_code)) and r.status = 'reader' and r.page_on
$$;
grant execute on function public.reader_page(text) to anon, authenticated;

-- an entry's fans now also carry a reader's page code (while their page is on), so their name can link to it
drop function if exists public.fans_of(text);
create function public.fans_of(p_entity text)
returns table (entity_id text, name text, kind text, since timestamptz, page_code text)
language sql stable security definer set search_path to '' as $$
  select pe.id, coalesce(m.name, r.name), case when m.user_id is not null then 'member' else 'reader' end, f.created_at,
         case when m.user_id is null and r.page_on then r.page_code end
    from public.fans f
    left join public.members m on m.user_id = f.user_id and m.status = 'member'
    left join public.entities pe on pe.id = m.entity_id and pe.status = 'curated'
    left join public.readers r on r.user_id = f.user_id and r.status = 'reader'
   where f.entity_id = p_entity and (m.user_id is not null or r.user_id is not null)
     and (public.fan_ok((select auth.uid())) or public.is_editor())
   order by f.created_at desc
$$;
revoke execute on function public.fans_of(text) from public, anon;
grant execute on function public.fans_of(text) to authenticated;

-- every confirmed reader has a code (made when they're confirmed; existing readers now), so fans lists can link to them
create or replace function public.reader_code_fill() returns trigger
language plpgsql security definer set search_path to '' as $$
declare c text;
begin
  if new.status = 'reader' and new.page_code is null then
    loop c := lower(substr(translate(encode(extensions.gen_random_bytes(10), 'base64'), '+/=OoIl01', ''), 1, 8));
      exit when length(c) = 8 and not exists (select 1 from public.readers where page_code = c); end loop;
    new.page_code := c;
  end if;
  return new;
end $$;
revoke all on function public.reader_code_fill() from public, anon, authenticated;
create trigger reader_code_fill before insert or update of status on public.readers for each row execute function public.reader_code_fill();
update public.readers set status = status where status = 'reader' and page_code is null;
