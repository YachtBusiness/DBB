-- The Dark Blue Book: editors' About entries (0.3.48, D's brief 1 Dec 2026)
-- Short, dated knowledge snippets on any entry (from news, events, conversation), written by editors only.
-- Separate from the Note (entities.note), the organisation profile's About (entities.about), news stories and
-- members' private notes. One entity per entry: a fact about two entities goes in the link's note instead.
--
-- Change log: reuses public.audit_log through the existing touch_and_audit trigger (as entities and links do).
-- audit_log stays editors-only; the public reads the log through about_for(), which hides redacted entries'
-- text: a redacted entry shows only "entry removed, <date>" to non-editors.

create table public.about_entries (
  id bigint generated always as identity primary key,
  entity_id text not null references public.entities(id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 1000),
  fact_date date,
  source text not null default '' check (char_length(source) <= 300),
  redacted boolean not null default false,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz,
  updated_by uuid
);
create index about_entries_entity on public.about_entries(entity_id);
create index audit_log_about on public.audit_log(row_id) where table_name = 'about_entries';

-- who and when are set by the database, never by the page
create or replace function public.about_stamp() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  if tg_op = 'INSERT' then
    new.created_at := now(); new.created_by := auth.uid(); new.updated_at := null; new.updated_by := null;
  else
    new.created_at := old.created_at; new.created_by := old.created_by; new.entity_id := old.entity_id;
    new.updated_by := auth.uid(); new.updated_at := now();
  end if;
  new.body := btrim(new.body); new.source := btrim(coalesce(new.source, ''));
  return new;
end $$;
create trigger about_entries_stamp before insert or update on public.about_entries
  for each row execute function public.about_stamp();
revoke all on function public.about_stamp() from public, anon, authenticated;
create trigger about_entries_audit after insert or update or delete on public.about_entries
  for each row execute function public.touch_and_audit();


alter table public.about_entries enable row level security;
create policy "public reads about" on public.about_entries for select to anon, authenticated using (true);
create policy "editors insert about" on public.about_entries for insert to authenticated with check ((select public.is_editor()));
create policy "editors update about" on public.about_entries for update to authenticated using ((select public.is_editor())) with check ((select public.is_editor()));
-- no direct deletes: editors delete through about_delete(), so the log records who deleted it
revoke all on public.about_entries from anon;
grant select on public.about_entries to anon;
grant select, insert, update on public.about_entries to authenticated;

-- editors delete an entry, optionally redacted (wrong, unfair or legal): the log then hides its text from non-editors
create or replace function public.about_delete(p_id bigint, p_redact boolean default false) returns void
language plpgsql security definer set search_path to '' as $$
begin
  if not public.is_editor() then raise exception 'not_editor'; end if;
  -- stamp who is deleting (and the redact flag) first; the log hides this flag-only update
  update public.about_entries set redacted = coalesce(p_redact, false) where id = p_id;
  if not found then raise exception 'not_found'; end if;
  delete from public.about_entries where id = p_id;
end $$;
revoke all on function public.about_delete(bigint, boolean) from public, anon;
grant execute on function public.about_delete(bigint, boolean) to authenticated;

-- a name for an editor in public: their member name, else "The editors"
create or replace function public.about_who(p uuid) returns text
language sql stable security definer set search_path to '' as $$
  select coalesce((select m.name from public.members m where m.user_id = p and m.status = 'member'), 'The editors')
$$;
revoke all on function public.about_who(uuid) from public, anon, authenticated;

-- everything the entry panel needs: current entries and the change log
create or replace function public.about_for(p_entity text) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare ed boolean := public.is_editor(); ents jsonb; lg jsonb;
begin
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', a.id, 'body', a.body, 'fact_date', a.fact_date, 'source', a.source,
      'added', a.created_at, 'added_by', public.about_who(a.created_by),
      'edited', a.updated_at, 'edited_by', case when a.updated_by is null then null else public.about_who(a.updated_by) end)
    order by coalesce(a.fact_date, a.created_at::date) desc, a.created_at desc), '[]')
  into ents from public.about_entries a where a.entity_id = p_entity;

  with rows as (
    select l.id, l.row_id, l.action, l.changed_at, l.old_row, l.new_row
    from public.audit_log l
    where l.table_name = 'about_entries'
      and coalesce(l.new_row->>'entity_id', l.old_row->>'entity_id') = p_entity
      -- the flag-only update made just before a redacted delete says nothing
      and not (l.action = 'UPDATE' and (l.old_row - 'redacted' - 'updated_at' - 'updated_by') = (l.new_row - 'redacted' - 'updated_at' - 'updated_by'))
  ), gone as (
    select row_id from rows where action = 'DELETE' and coalesce((old_row->>'redacted')::boolean, false)
  )
  select coalesce(jsonb_agg(x order by (x->>'at') desc, (x->>'n')::bigint desc), '[]') into lg from (
    select jsonb_build_object('n', r.id, 'entry', r.row_id, 'at', r.changed_at,
      'action', case when r.action = 'DELETE' and r.row_id in (select row_id from gone) then 'REDACTED' else r.action end,
      'by', public.about_who(case when r.action = 'INSERT' then (r.new_row->>'created_by')::uuid
                                  when r.action = 'UPDATE' then (r.new_row->>'updated_by')::uuid
                                  else coalesce((r.old_row->>'updated_by')::uuid, (r.old_row->>'created_by')::uuid) end),
      -- what the entry said before the change (edits and deletions); hidden for redacted entries unless editor
      'before', case when r.action = 'INSERT' then null
                     when r.row_id in (select row_id from gone) and not ed then null
                     else jsonb_build_object('body', r.old_row->>'body', 'fact_date', r.old_row->>'fact_date', 'source', r.old_row->>'source') end,
      'after', case when r.action = 'DELETE' then null
                    when r.row_id in (select row_id from gone) and not ed then null
                    else jsonb_build_object('body', r.new_row->>'body', 'fact_date', r.new_row->>'fact_date', 'source', r.new_row->>'source') end
    ) x
    from rows r
    -- for non-editors a redacted entry leaves only its removal line
    where ed or r.row_id not in (select row_id from gone) or r.action = 'DELETE'
  ) s;
  return jsonb_build_object('entries', ents, 'log', lg);
end $$;
revoke all on function public.about_for(text) from public;
grant execute on function public.about_for(text) to anon, authenticated;
