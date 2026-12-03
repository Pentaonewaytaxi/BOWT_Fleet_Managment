create extension if not exists pgcrypto;
create sequence if not exists public.booking_ref_seq;

create table public.profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null, mobile text,
  role text not null check (role in ('admin','driver')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.vendors (
  id uuid primary key default gen_random_uuid(),
  name text not null, mobile text not null unique, notes text,
  is_active boolean not null default true, created_at timestamptz not null default now()
);
create table public.customers (
  id uuid primary key default gen_random_uuid(),
  name text not null, mobile text not null unique, created_at timestamptz not null default now()
);
create table public.vehicles (
  id uuid primary key default gen_random_uuid(),
  vehicle_name text not null, vehicle_number text not null unique,
  vehicle_type text not null, is_active boolean not null default true,
  created_at timestamptz not null default now()
);
create table public.bookings (
  id uuid primary key default gen_random_uuid(),
  booking_code text unique, created_at timestamptz not null default now(),
  created_by uuid references auth.users(id),
  booking_source text not null check (booking_source in ('own','vendor')),
  vehicle_source text not null check (vehicle_source in ('own','market')),
  service_type text not null check (service_type in ('local_pickup_drop','local_rental','one_way_drop','return_trip')),
  pickup_at timestamptz not null, pickup_location text, pickup_map_url text, pickup_city text,
  customer_id uuid references public.customers(id),
  customer_name text not null, customer_mobile text not null,
  drop_location text, drop_city text, visit_locations jsonb not null default '[]'::jsonb,
  rental_hours numeric(8,2), rental_km_limit numeric(10,2),
  vehicle_id uuid references public.vehicles(id), market_vehicle_details text,
  vendor_id uuid references public.vendors(id), vendor_name_snapshot text, vendor_mobile_snapshot text,
  payment_mode text not null check (payment_mode in ('cash','online')),
  customer_cash_to_collect numeric(12,2) not null default 0 check (customer_cash_to_collect >= 0),
  commission_payable numeric(12,2) not null default 0 check (commission_payable >= 0),
  booking_cost_to_us numeric(12,2) not null default 0 check (booking_cost_to_us >= 0),
  vendor_receivable numeric(12,2) not null default 0 check (vendor_receivable >= 0),
  supplier_payable numeric(12,2) not null default 0 check (supplier_payable >= 0),
  estimated_income numeric(12,2) not null default 0 check (estimated_income >= 0),
  collection_holder text not null default 'driver' check (collection_holder in ('driver','admin','vendor','customer_online','other','none')),
  notes text,
  status text not null default 'booked' check (status in ('booked','assigned','accepted','arrived','started','completed','cancelled')),
  assigned_driver_id uuid references public.profiles(user_id),
  created_from_form_version integer not null default 1,
  check ((booking_source='own' and vendor_id is null) or (booking_source='vendor' and vendor_id is not null)),
  check ((vehicle_source='own' and vehicle_id is not null) or (vehicle_source='market' and vehicle_id is null)),
  check (service_type <> 'one_way_drop' or drop_location is not null),
  check (service_type <> 'local_pickup_drop' or drop_location is not null),
  check (service_type <> 'return_trip' or jsonb_array_length(visit_locations) >= 1)
);
create table public.booking_stops (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bookings(id) on delete cascade,
  stop_order integer not null, location text not null, city text, planned_at timestamptz, notes text,
  unique (booking_id, stop_order)
);
create table public.ledger_accounts (
  id uuid primary key default gen_random_uuid(),
  party_type text not null check (party_type in ('customer','vendor','driver','supplier','owner','marketplace','cash','bank','other')),
  party_id uuid, display_name text not null, mobile text, created_at timestamptz not null default now()
);
create table public.ledger_entries (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references public.ledger_accounts(id),
  booking_id uuid references public.bookings(id), entry_at timestamptz not null default now(),
  description text not null, debit numeric(12,2) not null default 0 check (debit >= 0),
  credit numeric(12,2) not null default 0 check (credit >= 0),
  status text not null default 'posted' check (status in ('pending','posted','reversed')),
  created_by uuid references auth.users(id), reversal_of uuid references public.ledger_entries(id),
  check ((debit > 0 and credit = 0) or (credit > 0 and debit = 0))
);
create table public.payments (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bookings(id),
  party_type text not null check (party_type in ('customer','vendor','driver','supplier','marketplace','other')),
  party_id uuid, direction text not null check (direction in ('received_by_us','paid_by_us')),
  mode text not null check (mode in ('cash','online','bank_transfer','other')),
  amount numeric(12,2) not null check (amount > 0),
  status text not null default 'pending' check (status in ('pending','received','paid','failed','reversed')),
  reference_note text, recorded_by uuid references auth.users(id), recorded_at timestamptz not null default now(),
  verified_by uuid references auth.users(id), verified_at timestamptz
);
create table public.expenses (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bookings(id),
  driver_id uuid not null references public.profiles(user_id),
  category text not null, amount numeric(12,2) not null check (amount > 0),
  note text, photo_path text, incurred_at timestamptz not null default now(), submitted_at timestamptz,
  reviewed_by uuid references auth.users(id), reviewed_at timestamptz,
  status text not null default 'submitted' check (status in ('submitted','approved','rejected'))
);
create table public.audit_log (
  id bigint generated always as identity primary key,
  actor_id uuid references auth.users(id), table_name text not null, record_id uuid,
  action text not null, old_data jsonb, new_data jsonb, created_at timestamptz not null default now()
);

create index bookings_pickup_at_idx on public.bookings(pickup_at);
create index bookings_vendor_idx on public.bookings(vendor_id);
create index bookings_driver_idx on public.bookings(assigned_driver_id);
create index bookings_status_idx on public.bookings(status);
create index ledger_entries_account_date_idx on public.ledger_entries(account_id, entry_at desc);
create index payments_booking_status_idx on public.payments(booking_id, status);
create index expenses_booking_idx on public.expenses(booking_id, incurred_at desc);

create or replace function public.assign_booking_code()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.booking_code is null then
    new.booking_code := 'BOWT-' || to_char(now() at time zone 'Asia/Kolkata','YYYYMMDD') || '-' ||
      lpad(nextval('public.booking_ref_seq')::text,5,'0');
  end if;
  return new;
end;
$$;
create trigger bookings_assign_code before insert on public.bookings
for each row execute function public.assign_booking_code();

alter table public.profiles enable row level security;
alter table public.vendors enable row level security;
alter table public.customers enable row level security;
alter table public.vehicles enable row level security;
alter table public.bookings enable row level security;
alter table public.booking_stops enable row level security;
alter table public.ledger_accounts enable row level security;
alter table public.ledger_entries enable row level security;
alter table public.payments enable row level security;
alter table public.expenses enable row level security;
alter table public.audit_log enable row level security;

create policy "profile self read" on public.profiles for select to authenticated using (user_id=(select auth.uid()));
create policy "profile admin read" on public.profiles for select to authenticated using ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "admin manage profiles" on public.profiles for all to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin') with check ((select auth.jwt()->'app_metadata'->>'role')='admin');

create policy "admin manage vendors" on public.vendors for all to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin') with check ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "admin manage customers" on public.customers for all to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin') with check ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "admin manage vehicles" on public.vehicles for all to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin') with check ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "admin all bookings" on public.bookings for all to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin') with check ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "driver read assigned bookings" on public.bookings for select to authenticated
using (assigned_driver_id=(select auth.uid()));
create policy "driver update assigned booking status" on public.bookings for update to authenticated
using (assigned_driver_id=(select auth.uid())) with check (assigned_driver_id=(select auth.uid()));
create policy "admin manage stops" on public.booking_stops for all to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin') with check ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "driver read assigned booking stops" on public.booking_stops for select to authenticated
using (exists(select 1 from public.bookings b where b.id=booking_id and b.assigned_driver_id=(select auth.uid())));
create policy "admin manage ledger accounts" on public.ledger_accounts for all to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin') with check ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "admin manage ledger entries" on public.ledger_entries for all to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin') with check ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "admin manage payments" on public.payments for all to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin') with check ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "driver read own booking payments" on public.payments for select to authenticated
using (exists(select 1 from public.bookings b where b.id=booking_id and b.assigned_driver_id=(select auth.uid())));
create policy "admin manage expenses" on public.expenses for all to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin') with check ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "driver manage own expenses" on public.expenses for all to authenticated
using (driver_id=(select auth.uid()) and exists(select 1 from public.bookings b where b.id=booking_id and b.assigned_driver_id=(select auth.uid())))
with check (driver_id=(select auth.uid()) and exists(select 1 from public.bookings b where b.id=booking_id and b.assigned_driver_id=(select auth.uid())));
create policy "admin read audit" on public.audit_log for select to authenticated
using ((select auth.jwt()->'app_metadata'->>'role')='admin');
create policy "admin insert audit" on public.audit_log for insert to authenticated
with check ((select auth.jwt()->'app_metadata'->>'role')='admin');

grant usage on schema public to authenticated;
grant select,insert,update,delete on public.profiles,public.vendors,public.customers,public.vehicles,public.bookings,public.booking_stops,public.ledger_accounts,public.ledger_entries,public.payments,public.expenses,public.audit_log to authenticated;
grant usage,select on sequence public.booking_ref_seq to authenticated;
