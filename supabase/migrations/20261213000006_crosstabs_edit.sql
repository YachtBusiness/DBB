-- Crosstabs: editing a poll after it is up (D, 13 Dec 2026: "Might be useful if there is a mistake. e.g. Emirates Team
-- NZ can't 'win' the Louis Vuitton Cup, but it is in the poll as an answer").
-- Who: the poll's managers (its author, or for a poll posted as an organisation its owners and managers) and editors.
-- What: the question, the note and a score's end labels; for pick-one polls, rename, add or remove answers.
-- Removing an answer deletes the votes for it (and their history), so those voters can vote again; if it was marked
-- as the right answer the poll reopens. At least 2 answers stay. Score polls keep their 1–5 / 1–10 range.
-- Every edit sets polls.edited_at, shown as "Edited" on the poll.

alter table crosstabs.polls add column if not exists edited_at timestamptz;

create or replace function crosstabs.can_edit(p crosstabs.polls, me uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select crosstabs.can_manage(p, me) or crosstabs_host.is_moderator(me) $$;

create or replace function crosstabs.poll_json(p crosstabs.polls, me uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object(
    'short', p.short, 'question', p.question, 'note', p.note, 'has_answer', p.has_answer,
    'kind', p.kind, 'low_label', p.low_label, 'high_label', p.high_label,
    'correct', p.correct, 'resolved_at', p.resolved_at, 'featured', p.featured_at is not null, 'hidden', p.hidden,
    'created_at', p.created_at, 'edited_at', p.edited_at, 'author', crosstabs.author_json(p), 'as_ref', p.as_ref, 'embed_on', p.embed_on,
    'pages', coalesce((select jsonb_agg(crosstabs_host.page(pp.ref) || jsonb_build_object('ref', pp.ref) order by pp.added_at)
                         from crosstabs.poll_pages pp where pp.poll_id = p.id), '[]'),
    'posted_by', case when p.as_ref is not null and p.author is not null and (crosstabs_host.is_moderator(me) or crosstabs.can_manage(p, me)) then crosstabs_host.person(p.author) end,
    'options', (select jsonb_agg(jsonb_build_object('idx', o.idx, 'label', o.label, 'ref', o.ref) order by o.idx) from crosstabs.options o where o.poll_id = p.id),
    'total', case when crosstabs.totals_ok(me) then (select count(*) from crosstabs.votes v where v.poll_id = p.id) end,
    'counts', case when crosstabs.totals_ok(me) then
       (select jsonb_agg(jsonb_build_object('idx', o.idx, 'n', (select count(*) from crosstabs.votes v where v.poll_id = p.id and v.idx = o.idx)) order by o.idx)
          from crosstabs.options o where o.poll_id = p.id) end,
    'my_vote', (select v.idx from crosstabs.votes v where v.poll_id = p.id and v.user_id = me),
    'my_history', (select jsonb_agg(jsonb_build_object('idx', h.idx, 'at', h.at) order by h.at) from crosstabs.vote_history h where h.poll_id = p.id and h.user_id = me),
    'called', case when p.correct is not null and crosstabs_host.can_see_results(me) then (select count(*) from crosstabs.votes v where v.poll_id = p.id and v.idx = p.correct) end,
    'can', jsonb_build_object('vote', crosstabs_host.can_vote(me) and p.correct is null and not p.hidden,
                              'results', crosstabs_host.can_see_results(me), 'crosstab', crosstabs_host.can_crosstab(me),
                              'moderate', crosstabs_host.is_moderator(me), 'own', crosstabs.can_manage(p, me),
                              'edit', crosstabs.can_edit(p, me),
                              'embed', crosstabs_host.can_embed(me) and not p.hidden,
                              'embed_off', crosstabs_host.is_moderator(me),
                              'embed_stats', crosstabs.can_manage(p, me) or crosstabs_host.is_moderator(me)))
$$;

-- question, note and (score polls) end labels
create or replace function public.ct_edit_poll(p_short text, p_question text, p_note text, p_low text default null, p_high text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls; q text := btrim(coalesce(p_question, '')); n text := btrim(coalesce(p_note, ''));
        lo text := btrim(coalesce(p_low, '')); hi text := btrim(coalesce(p_high, ''));
begin
  select * into p from crosstabs.polls where short = lower(btrim(p_short));
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if not crosstabs.can_edit(p, me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  if char_length(q) < 5 or char_length(q) > 200 then raise exception 'ct_question' using errcode = 'P0001'; end if;
  if char_length(n) > 500 then raise exception 'ct_note' using errcode = 'P0001'; end if;
  if char_length(lo) > 40 or char_length(hi) > 40 then raise exception 'ct_text' using errcode = 'P0001'; end if;
  if not crosstabs_host.text_ok(q) or not crosstabs_host.text_ok(n) or not crosstabs_host.text_ok(lo) or not crosstabs_host.text_ok(hi) then
    raise exception 'ct_text' using errcode = 'P0001'; end if;
  update crosstabs.polls set question = q, note = n,
         low_label = case when kind = 'scale' then lo else low_label end, high_label = case when kind = 'scale' then hi else high_label end,
         edited_at = now() where id = p.id;
  select * into p from crosstabs.polls where id = p.id;
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_edit_poll(text, text, text, text, text) from public, anon;
grant execute on function public.ct_edit_poll(text, text, text, text, text) to authenticated;

-- answers of a pick-one poll: p_action 'rename' (p_idx, p_label), 'add' (p_label or p_ref), 'remove' (p_idx)
create or replace function public.ct_edit_option(p_short text, p_action text, p_idx int default null, p_label text default null, p_ref text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls; lbl text := btrim(coalesce(p_label, '')); rf text := nullif(btrim(coalesce(p_ref, '')), '');
        nx int; mx int := crosstabs_host.setting('max_options')::int;
begin
  select * into p from crosstabs.polls where short = lower(btrim(p_short));
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if not crosstabs.can_edit(p, me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  if p.kind <> 'choice' then raise exception 'ct_kind' using errcode = 'P0001'; end if;
  if p_action in ('rename', 'add') then
    if rf is not null then lbl := coalesce(crosstabs_host.ref_label(rf), ''); if lbl = '' then raise exception 'ct_ref' using errcode = 'P0001'; end if; end if;
    if char_length(lbl) < 1 or char_length(lbl) > 80 then raise exception 'ct_option' using errcode = 'P0001'; end if;
    if rf is null and not crosstabs_host.text_ok(lbl) then raise exception 'ct_text' using errcode = 'P0001'; end if;
    if exists (select 1 from crosstabs.options where poll_id = p.id and lower(label) = lower(lbl) and idx is distinct from case when p_action = 'rename' then p_idx end) then
      raise exception 'ct_duplicate' using errcode = 'P0001'; end if;
  end if;
  if p_action = 'rename' then
    if not exists (select 1 from crosstabs.options where poll_id = p.id and idx = p_idx) then raise exception 'ct_option' using errcode = 'P0001'; end if;
    update crosstabs.options set label = lbl, ref = rf where poll_id = p.id and idx = p_idx;
  elsif p_action = 'add' then
    if (select count(*) from crosstabs.options where poll_id = p.id) >= mx then raise exception 'ct_options' using errcode = 'P0001'; end if;
    select coalesce(max(idx), -1) + 1 into nx from crosstabs.options where poll_id = p.id;
    if nx > 49 then raise exception 'ct_options' using errcode = 'P0001'; end if;
    insert into crosstabs.options (poll_id, idx, label, ref) values (p.id, nx, lbl, rf);
  elsif p_action = 'remove' then
    if not exists (select 1 from crosstabs.options where poll_id = p.id and idx = p_idx) then raise exception 'ct_option' using errcode = 'P0001'; end if;
    if (select count(*) from crosstabs.options where poll_id = p.id) <= 2 then raise exception 'ct_options' using errcode = 'P0001'; end if;
    delete from crosstabs.votes where poll_id = p.id and idx = p_idx;
    delete from crosstabs.vote_history where poll_id = p.id and idx = p_idx;
    delete from crosstabs.options where poll_id = p.id and idx = p_idx;
    if p.correct = p_idx then update crosstabs.polls set correct = null, resolved_at = null, resolved_by = null where id = p.id; end if;
  else raise exception 'ct_action' using errcode = 'P0001';
  end if;
  update crosstabs.polls set edited_at = now() where id = p.id;
  select * into p from crosstabs.polls where id = p.id;
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_edit_option(text, text, int, text, text) from public, anon;
grant execute on function public.ct_edit_option(text, text, int, text, text) to authenticated;
