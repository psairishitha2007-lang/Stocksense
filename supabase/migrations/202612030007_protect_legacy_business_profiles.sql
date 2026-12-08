alter table public.business_profiles enable row level security;

drop policy if exists business_profiles_owner_access on public.business_profiles;
drop policy if exists business_profiles_owner_read on public.business_profiles;
create policy business_profiles_owner_read
  on public.business_profiles for select to authenticated
  using (owner_id = (select auth.uid()));

revoke all on table public.business_profiles from public, anon, authenticated;
grant select on table public.business_profiles to authenticated;
