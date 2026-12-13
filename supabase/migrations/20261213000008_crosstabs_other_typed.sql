-- Crosstabs (D, 13 Dec 2026): an answer typed as "Other" (when creating a poll, or adding an answer in Edit poll) becomes
-- the real Other answer, with its say-what box and the write-ins list, rather than a plain answer called Other. It is moved
-- to the end when the change is saved. A poll has one Other at most.

create or replace function crosstabs.options_other_typed() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  if not new.is_other and new.ref is null and lower(btrim(new.label)) in ('other', 'other…', 'other...', 'others', 'something else') then
    if exists (select 1 from crosstabs.options where poll_id = new.poll_id and is_other) then raise exception 'ct_duplicate' using errcode = 'P0001'; end if;
    new.is_other := true; new.label := 'Other';
  end if;
  return new;
end $$;
drop trigger if exists options_other_typed on crosstabs.options;
create trigger options_other_typed before insert on crosstabs.options for each row execute function crosstabs.options_other_typed();

create or replace function crosstabs.options_other_last() returns trigger
language plpgsql security definer set search_path to '' as $$
begin perform crosstabs.other_last(new.poll_id); return null; end $$;
drop trigger if exists options_other_last on crosstabs.options;
create constraint trigger options_other_last after insert on crosstabs.options deferrable initially deferred
  for each row when (new.is_other) execute function crosstabs.options_other_last();

-- polls already made with a plain answer called Other
update crosstabs.options o set is_other = true, label = 'Other'
 where not o.is_other and o.ref is null and lower(btrim(o.label)) in ('other', 'other…', 'other...', 'others', 'something else')
   and not exists (select 1 from crosstabs.options x where x.poll_id = o.poll_id and x.is_other)
   and (select kind from crosstabs.polls p where p.id = o.poll_id) = 'choice';
select crosstabs.other_last(poll_id) from crosstabs.options where is_other;
