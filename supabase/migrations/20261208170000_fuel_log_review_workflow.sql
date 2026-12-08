alter table public.fuel_logs
  add column if not exists status text not null default 'pending'
    check (status in ('pending','approved','rejected')),
  add column if not exists reviewed_by uuid references auth.users(id),
  add column if not exists reviewed_at timestamptz;
create index if not exists fuel_logs_review_status_idx on public.fuel_logs(status,recorded_at desc);
