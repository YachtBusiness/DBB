-- D, 10 Dec 2026: Marketplace posts are for paid members (and editors). Everyone else sees counts
-- (offers_counts, offers_entry_counts). Members still read their own posts (Dashboard), paid or not.
-- Live: apply at ship time, not before preview, or free members on the live app would see an empty Marketplace.
drop policy if exists "members and editors read offers" on public.role_offers;
create policy "paid members, editors and the poster read offers" on public.role_offers for select to authenticated
  using ((select public.is_paid_member()) or (select public.is_editor()) or user_id = (select auth.uid()));
