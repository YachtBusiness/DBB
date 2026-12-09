-- LIVE PROJECT. D, 9 Dec 2026: the sandbox copies the public book from live. Since 5 Dec anonymous visitors can't read a
-- link's role, note or source, so the sandbox's refresh gets its links here instead, with a shared key held in both
-- projects' vaults (sandbox_export_key; the key itself is not in the repo). Read-only; curated links only (what any
-- signed-in reader sees); nothing about members.
select vault.create_secret(replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''), 'sandbox_export_key',
  'Shared with the dbb-sandbox project; lets its refresh read the public book''s links (public.sandbox_links_export)')
where not exists (select 1 from vault.secrets where name = 'sandbox_export_key');

create or replace function public.sandbox_links_export(p_key text, p_offset int default 0)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare k text;
begin
  select decrypted_secret into k from vault.decrypted_secrets where name = 'sandbox_export_key';
  if k is null or p_key is null or p_key <> k then raise exception 'not_allowed' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(l) order by l.id) from (
    select * from public.links where status = 'curated' order by id limit 1000 offset greatest(coalesce(p_offset, 0), 0)) l), '[]');
end $$;
revoke all on function public.sandbox_links_export(text, int) from public;
grant execute on function public.sandbox_links_export(text, int) to anon, authenticated;
