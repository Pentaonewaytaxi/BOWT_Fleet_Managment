alter table public.profiles
  add column if not exists alternate_mobile text,
  add column if not exists address text,
  add column if not exists driving_license_number text,
  add column if not exists driving_license_expiry date,
  add column if not exists joining_date date,
  add column if not exists pay_basis text not null default 'booking' check (pay_basis in ('booking','fixed_salary')),
  add column if not exists monthly_salary numeric(12,2) not null default 0 check (monthly_salary >= 0),
  add column if not exists daily_allowance numeric(12,2) not null default 300 check (daily_allowance >= 0),
  add column if not exists profile_photo_path text,
  add column if not exists notes text;

alter table public.expenses
  add column if not exists paid_by text not null default 'driver' check (paid_by in ('driver','admin','company_card','vendor','other')),
  add column if not exists payment_method text not null default 'cash' check (payment_method in ('cash','online','bank_transfer','card','other')),
  add column if not exists reimbursement_status text not null default 'pending' check (reimbursement_status in ('not_applicable','pending','approved','paid','rejected')),
  add column if not exists receipt_path text,
  add column if not exists odometer_km numeric(12,2) check (odometer_km is null or odometer_km >= 0);

create table if not exists public.driver_attendance (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null references public.profiles(user_id),
  attendance_date date not null,
  status text not null default 'present' check (status in ('present','absent','half_day','leave','weekly_off')),
  check_in_at timestamptz,
  check_out_at timestamptz,
  notes text,
  recorded_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(driver_id, attendance_date),
  check (check_out_at is null or check_in_at is null or check_out_at >= check_in_at)
);

create table if not exists public.driver_duty_sessions (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null references public.profiles(user_id),
  start_booking_id uuid references public.bookings(id),
  end_booking_id uuid references public.bookings(id),
  duty_started_at timestamptz not null,
  duty_ended_at timestamptz,
  is_outstation boolean not null default false,
  allowance_rate numeric(12,2) not null default 300 check (allowance_rate >= 0),
  allowance_units numeric(8,2) not null default 1 check (allowance_units >= 0),
  allowance_amount numeric(12,2) generated always as (allowance_rate * allowance_units) stored,
  settlement_status text not null default 'pending' check (settlement_status in ('pending','approved','paid','rejected')),
  notes text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  check (duty_ended_at is null or duty_ended_at >= duty_started_at)
);

create table if not exists public.driver_booking_rates (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid references public.profiles(user_id),
  service_type text check (service_type is null or service_type in ('local_pickup_drop','local_rental','one_way_drop','return_trip')),
  from_city text not null,
  to_city text not null,
  rate_amount numeric(12,2) not null check (rate_amount >= 0),
  effective_from date not null default current_date,
  effective_to date,
  is_active boolean not null default true,
  notes text,
  created_at timestamptz not null default now(),
  check (effective_to is null or effective_to >= effective_from)
);

create table if not exists public.driver_settlements (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null references public.profiles(user_id),
  booking_id uuid references public.bookings(id),
  settlement_type text not null check (settlement_type in ('booking_pay','salary','allowance','expense_reimbursement','advance','deduction','adjustment')),
  period_start date,
  period_end date,
  amount numeric(12,2) not null check (amount >= 0),
  direction text not null default 'payable_to_driver' check (direction in ('payable_to_driver','recoverable_from_driver')),
  payment_status text not null default 'pending' check (payment_status in ('pending','paid','cancelled')),
  payment_mode text check (payment_mode is null or payment_mode in ('cash','online','bank_transfer','other')),
  paid_at timestamptz,
  reference_note text,
  recorded_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  check (period_end is null or period_start is null or period_end >= period_start)
);

create table if not exists public.driver_location_updates (
  id bigint generated always as identity primary key,
  driver_id uuid not null references public.profiles(user_id),
  booking_id uuid references public.bookings(id),
  latitude double precision not null check (latitude between -90 and 90),
  longitude double precision not null check (longitude between -180 and 180),
  accuracy_m double precision check (accuracy_m is null or accuracy_m >= 0),
  speed_mps double precision check (speed_mps is null or speed_mps >= 0),
  heading_degrees double precision check (heading_degrees is null or heading_degrees between 0 and 360),
  recorded_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

create table if not exists public.fuel_logs (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bookings(id),
  driver_id uuid not null references public.profiles(user_id),
  event_type text not null check (event_type in ('before_pickup_full','after_drop_full','enroute_refuel','emergency_refuel','other')),
  fuel_type text not null default 'cng' check (fuel_type in ('cng','petrol','diesel','ev_charge','other')),
  amount numeric(12,2) not null default 0 check (amount >= 0),
  quantity numeric(12,3) check (quantity is null or quantity >= 0),
  odometer_km numeric(12,2) check (odometer_km is null or odometer_km >= 0),
  paid_by text not null default 'driver' check (paid_by in ('driver','admin','company_card','vendor','other')),
  note text,
  receipt_path text,
  recorded_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

alter table public.driver_attendance enable row level security;
alter table public.driver_duty_sessions enable row level security;
alter table public.driver_booking_rates enable row level security;
alter table public.driver_settlements enable row level security;
alter table public.driver_location_updates enable row level security;
alter table public.fuel_logs enable row level security;

create policy "admin manage driver attendance" on public.driver_attendance for all to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin')
with check ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "driver read own attendance" on public.driver_attendance for select to authenticated
using (driver_id=(select auth.uid()));
create policy "driver record own attendance" on public.driver_attendance for insert to authenticated
with check (driver_id=(select auth.uid()));
create policy "driver update own attendance" on public.driver_attendance for update to authenticated
using (driver_id=(select auth.uid())) with check (driver_id=(select auth.uid()));

create policy "admin manage driver duties" on public.driver_duty_sessions for all to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin')
with check ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "driver read own duty sessions" on public.driver_duty_sessions for select to authenticated
using (driver_id=(select auth.uid()));

create policy "admin manage driver booking rates" on public.driver_booking_rates for all to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin')
with check ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "driver read applicable rates" on public.driver_booking_rates for select to authenticated
using (driver_id is null or driver_id=(select auth.uid()));

create policy "admin manage driver settlements" on public.driver_settlements for all to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin')
with check ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "driver read own settlements" on public.driver_settlements for select to authenticated
using (driver_id=(select auth.uid()));

create policy "admin read driver locations" on public.driver_location_updates for select to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "driver insert own location" on public.driver_location_updates for insert to authenticated
with check (driver_id=(select auth.uid()) and (booking_id is null or exists (
  select 1 from public.bookings b where b.id=booking_id and b.assigned_driver_id=(select auth.uid())
)));

create policy "admin manage fuel logs" on public.fuel_logs for all to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin')
with check ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "driver read own fuel logs" on public.fuel_logs for select to authenticated
using (driver_id=(select auth.uid()) and exists (
  select 1 from public.bookings b where b.id=booking_id and b.assigned_driver_id=(select auth.uid())
));
create policy "driver insert own fuel logs" on public.fuel_logs for insert to authenticated
with check (driver_id=(select auth.uid()) and exists (
  select 1 from public.bookings b where b.id=booking_id and b.assigned_driver_id=(select auth.uid())
));

create index if not exists driver_attendance_date_idx on public.driver_attendance(attendance_date, driver_id);
create index if not exists driver_duty_driver_start_idx on public.driver_duty_sessions(driver_id, duty_started_at desc);
create index if not exists driver_rates_route_idx on public.driver_booking_rates(from_city, to_city, effective_from desc);
create index if not exists driver_settlements_driver_date_idx on public.driver_settlements(driver_id, created_at desc);
create index if not exists driver_locations_latest_idx on public.driver_location_updates(driver_id, recorded_at desc);
create index if not exists fuel_logs_booking_date_idx on public.fuel_logs(booking_id, recorded_at desc);

grant select, insert, update, delete on public.driver_attendance, public.driver_duty_sessions, public.driver_booking_rates, public.driver_settlements, public.driver_location_updates, public.fuel_logs to authenticated;
grant usage, select on sequence public.driver_location_updates_id_seq to authenticated;
