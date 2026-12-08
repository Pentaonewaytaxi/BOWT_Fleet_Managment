alter table public.partner_documents
  add column if not exists profile_user_id uuid references auth.users(id) on delete cascade;
alter table public.partner_documents drop constraint if exists partner_documents_check;
alter table public.partner_documents add constraint partner_documents_owner_check
  check (vendor_id is not null or vehicle_id is not null or profile_user_id is not null);
create index if not exists partner_documents_profile_user_idx on public.partner_documents(profile_user_id);
