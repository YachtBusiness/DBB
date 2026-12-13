-- Crosstabs (D, 13 Dec 2026):
-- 1) Duplicates: "It would be better if we only had one for things like 'who will win x'". ct_similar(question) returns
--    open polls whose question shares most of its words (common words like who / will / win / the left out), so the
--    create form can say "this may already exist: vote there instead". A warning, not a block.
-- 2) Embeds: "paid members can embed any poll", so they can embed the 'who will win x' polls without making their own.
--    Any paid member (or editor) can switch embedding on for any poll; once on, only editors switch it off (others may
--    already have it on their sites). The view and click counts stay with the poll's managers and the editors.

create or replace function crosstabs.words(t text) returns text[]
language sql immutable set search_path to '' as $$
  select coalesce(array_agg(distinct w), '{}') from regexp_split_to_table(lower(coalesce(t, '')), '[^[:alnum:]]+') w
   where char_length(w) >= 2 and w not in ('who', 'will', 'win', 'wins', 'won', 'the', 'what', 'which', 'how', 'you', 'your', 'do', 'does',
     'is', 'are', 'was', 'were', 'be', 'of', 'in', 'on', 'at', 'to', 'for', 'and', 'or', 'an', 'it', 'its', 'this', 'that', 'by', 'with',
     'rate', 'best', 'think', 'should', 'would', 'could', 'next', 'new', 'most', 'more', 'than', 'from', 'as', 'about', 'if', 'yes', 'no')
$$;

create or replace function public.ct_similar(p_question text) returns jsonb
language sql stable security definer set search_path to '' as $$
  with q as (select crosstabs.words(p_question) w),
  m as (select p.short, p.question, p.created_at, cardinality(q.w) qn,
               (select count(*) from unnest(crosstabs.words(p.question)) x where x = any(q.w)) shared,
               cardinality(crosstabs.words(p.question)) pn
          from crosstabs.polls p cross join q
         where not p.hidden and p.correct is null and cardinality(q.w) > 0),
  s as (select *, (shared::numeric / greatest(qn, 1) + shared::numeric / greatest(pn, 1)) / 2 score from m where shared >= least(2, qn))
  select coalesce(jsonb_agg(jsonb_build_object('short', short, 'question', question, 'created_at', created_at) order by score desc, created_at desc), '[]')
    from (select * from s where score >= 0.6 order by score desc, created_at desc limit 5) t
$$;
revoke execute on function public.ct_similar(text) from public, anon;
grant execute on function public.ct_similar(text) to authenticated;

create or replace function crosstabs.poll_json(p crosstabs.polls, me uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object(
    'short', p.short, 'question', p.question, 'note', p.note, 'has_answer', p.has_answer,
    'kind', p.kind, 'low_label', p.low_label, 'high_label', p.high_label,
    'correct', p.correct, 'resolved_at', p.resolved_at, 'featured', p.featured_at is not null, 'hidden', p.hidden,
    'created_at', p.created_at, 'author', crosstabs.author_json(p), 'as_ref', p.as_ref, 'embed_on', p.embed_on,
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
                              'embed', crosstabs_host.can_embed(me) and not p.hidden,
                              'embed_off', crosstabs_host.is_moderator(me),
                              'embed_stats', crosstabs.can_manage(p, me) or crosstabs_host.is_moderator(me)))
$$;

create or replace function public.ct_embed_set(p_short text, p_on boolean) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); p crosstabs.polls;
begin
  select * into p from crosstabs.polls where short = lower(btrim(p_short)) and not hidden;
  if not found then raise exception 'ct_poll' using errcode = 'P0001'; end if;
  if coalesce(p_on, false) then
    if not crosstabs_host.can_embed(me) then raise exception 'ct_not_allowed' using errcode = '42501'; end if;
  elsif not crosstabs_host.is_moderator(me) then raise exception 'ct_not_allowed' using errcode = '42501';
  end if;
  update crosstabs.polls set embed_on = coalesce(p_on, false) where id = p.id;
  select * into p from crosstabs.polls where id = p.id;
  return crosstabs.poll_json(p, me);
end $$;
revoke execute on function public.ct_embed_set(text, boolean) from public, anon;
grant execute on function public.ct_embed_set(text, boolean) to authenticated;
