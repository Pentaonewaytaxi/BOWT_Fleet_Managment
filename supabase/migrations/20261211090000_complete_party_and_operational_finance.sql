-- BOWT: operational finance foundation (additive, preserves historical ledger rows).
-- Vendor and Supplier are roles on one party record; the ledger account is canonical per party_id.

alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles add constraint profiles_role_check
  check (role = any (array['admin','driver','vendor','supplier']::text[]));

-- Normalize Indian partner phone numbers to +91XXXXXXXXXX so one mobile maps to one party.
update public.vendors
set mobile='+91'||right(regexp_replace(mobile,'[^0-9]','','g'),10)
where mobile is not null and length(regexp_replace(mobile,'[^0-9]','','g'))>=10;
create unique index if not exists vendors_mobile_normalized_uidx
  on public.vendors(right(regexp_replace(mobile,'[^0-9]','','g'),10))
  where mobile is not null and length(regexp_replace(mobile,'[^0-9]','','g'))>=10;

-- The same registered party may act as vendor, supplier, or both. Never create a second ledger
-- account just because the operational role differs.
create unique index if not exists ledger_accounts_one_party_uidx
  on public.ledger_accounts(party_id) where party_id is not null;

create or replace function private.ensure_ledger_account(
  p_party_type text,p_party_id uuid,p_display_name text,p_mobile text default null
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_id uuid; v_type text:=p_party_type;
begin
  if p_party_id is not null and p_party_type in ('vendor','supplier') then
    v_type:='vendor';
    select id into v_id from public.ledger_accounts where party_id=p_party_id for update;
    if v_id is not null then
      update public.ledger_accounts
         set party_type='vendor',display_name=p_display_name,
             mobile=coalesce(p_mobile,mobile)
       where id=v_id;
      return v_id;
    end if;
    insert into public.ledger_accounts(party_type,party_id,display_name,mobile)
    values('vendor',p_party_id,p_display_name,p_mobile)
    on conflict(party_id) where party_id is not null
    do update set party_type='vendor',display_name=excluded.display_name,
                  mobile=coalesce(excluded.mobile,public.ledger_accounts.mobile)
    returning id into v_id;
    return v_id;
  elsif p_party_id is null then
    insert into public.ledger_accounts(party_type,party_id,display_name,mobile)
    values(v_type,null,p_display_name,p_mobile)
    on conflict(party_type,display_name) where party_id is null
    do update set mobile=coalesce(excluded.mobile,public.ledger_accounts.mobile)
    returning id into v_id;
    return v_id;
  else
    select id into v_id from public.ledger_accounts
     where party_type=v_type and party_id=p_party_id for update;
    if v_id is not null then
      update public.ledger_accounts set display_name=p_display_name,
        mobile=coalesce(p_mobile,mobile) where id=v_id;
      return v_id;
    end if;
    insert into public.ledger_accounts(party_type,party_id,display_name,mobile)
    values(v_type,p_party_id,p_display_name,p_mobile)
    on conflict(party_type,party_id) where party_id is not null
    do update set display_name=excluded.display_name,
      mobile=coalesce(excluded.mobile,public.ledger_accounts.mobile)
    returning id into v_id;
    return v_id;
  end if;
end;
$$;

-- Every party master row gets exactly one unified ledger account, including legacy parties.
insert into public.ledger_accounts(party_type,party_id,display_name,mobile)
select 'vendor',v.id,v.name,v.mobile from public.vendors v
where not exists(select 1 from public.ledger_accounts a where a.party_id=v.id)
on conflict(party_id) where party_id is not null do nothing;

create or replace function private.ensure_vendor_party_ledger()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  perform private.ensure_ledger_account('vendor',new.id,new.name,new.mobile);
  return new;
end;
$$;
drop trigger if exists vendors_auto_create_party_ledger on public.vendors;
create trigger vendors_auto_create_party_ledger
after insert or update of name,mobile,party_roles on public.vendors
for each row execute function private.ensure_vendor_party_ledger();

-- Separate booking legs allow a vendor booking and a market supplier to settle independently.
create table if not exists public.booking_settlement_legs (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bookings(id) on delete cascade,
  party_id uuid not null references public.vendors(id),
  party_role text not null check (party_role in ('vendor','supplier')),
  direction text not null check (direction in ('payable_to_party','receivable_from_party')),
  amount numeric(12,2) not null check (amount > 0),
  description text not null,
  status text not null default 'pending' check (status in ('pending','posted','reversed')),
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  source_key text not null unique
);
create index if not exists booking_settlement_legs_booking_idx
  on public.booking_settlement_legs(booking_id,created_at);
create index if not exists booking_settlement_legs_party_idx
  on public.booking_settlement_legs(party_id,created_at desc);

-- Manual debit/credit notes and adjustments are immutable business documents.
create table if not exists public.party_adjustments (
  id uuid primary key default gen_random_uuid(),
  party_id uuid not null references public.vendors(id),
  adjustment_type text not null check (adjustment_type in ('debit_note','credit_note','adjustment')),
  amount numeric(12,2) not null check (amount > 0),
  direction text not null check (direction in ('debit_party','credit_party')),
  booking_id uuid references public.bookings(id),
  note_number text not null unique,
  description text not null,
  reference text,
  entry_date date not null default current_date,
  status text not null default 'posted' check (status in ('posted','reversed')),
  recorded_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists party_adjustments_party_date_idx
  on public.party_adjustments(party_id,entry_date desc);

-- Allocation rows preserve which partial receipt/payment settled which document.
create table if not exists public.payment_allocations (
  id uuid primary key default gen_random_uuid(),
  payment_id uuid not null references public.payments(id) on delete cascade,
  booking_id uuid references public.bookings(id),
  adjustment_id uuid references public.party_adjustments(id),
  amount numeric(12,2) not null check (amount > 0),
  created_at timestamptz not null default now(),
  check (booking_id is not null or adjustment_id is not null)
);
create index if not exists payment_allocations_payment_idx on public.payment_allocations(payment_id);

-- Pricing is data-driven per vehicle class; default 300 km/day, but editable by Admin.
create table if not exists public.round_trip_pricing (
  id uuid primary key default gen_random_uuid(),
  vehicle_type text not null,
  minimum_km_per_day numeric(10,2) not null default 300 check (minimum_km_per_day > 0),
  rate_per_km numeric(10,2) not null check (rate_per_km >= 0),
  driver_food_per_day numeric(10,2) not null default 300 check (driver_food_per_day >= 0),
  night_allowance numeric(10,2) not null default 300 check (night_allowance >= 0),
  toll_extra boolean not null default true,
  parking_extra boolean not null default true,
  permit_extra boolean not null default true,
  effective_from date not null default current_date,
  effective_to date,
  is_active boolean not null default true,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  check (effective_to is null or effective_to >= effective_from)
);
create index if not exists round_trip_pricing_active_idx
  on public.round_trip_pricing(vehicle_type,effective_from desc) where is_active;
create unique index if not exists round_trip_pricing_vehicle_effective_uidx
  on public.round_trip_pricing(vehicle_type,effective_from);
insert into public.round_trip_pricing(vehicle_type,minimum_km_per_day,rate_per_km,driver_food_per_day,night_allowance)
select 'Sedan',300,10,300,300 where not exists(select 1 from public.round_trip_pricing where vehicle_type='Sedan');
insert into public.round_trip_pricing(vehicle_type,minimum_km_per_day,rate_per_km,driver_food_per_day,night_allowance)
select 'SUV',300,11,300,300 where not exists(select 1 from public.round_trip_pricing where vehicle_type='SUV');

-- Driver expenses/fuel are recorded and posted at insert; no Admin approval gate.
alter table public.expenses drop constraint if exists expenses_status_check;
alter table public.expenses add constraint expenses_status_check
  check (status in ('submitted','recorded','approved','rejected'));
alter table public.expenses alter column status set default 'recorded';

alter table public.fuel_logs drop constraint if exists fuel_logs_status_check;
alter table public.fuel_logs add constraint fuel_logs_status_check
  check (status in ('pending','recorded','approved','rejected'));
alter table public.fuel_logs alter column status set default 'recorded';

create or replace function private.set_driver_expense_recorded()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if coalesce(auth.jwt()->'app_metadata'->>'role','')='driver' then
    if new.driver_id is distinct from auth.uid() then
      raise exception 'Drivers may record expenses only for their own account.';
    end if;
    new.status:='recorded';
  end if;
  return new;
end;
$$;

create or replace function private.post_recorded_expense_to_ledger()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_expense_account uuid; v_party_account uuid; v_cash_account uuid;
  v_driver_name text; v_mobile text; v_cash_type text; v_cash_name text;
begin
  if new.status not in ('recorded','approved') then return new; end if;
  v_expense_account:=private.ensure_ledger_account('other',null,'Expense · '||coalesce(new.category,'Other'),null);
  perform private.post_ledger_line(v_expense_account,new.booking_id,'Driver expense · '||new.id,
    new.amount,0,'posted',new.driver_id,'expense:'||new.id||':expense');
  if new.paid_by='driver' then
    select full_name,mobile into v_driver_name,v_mobile from public.profiles where user_id=new.driver_id;
    v_party_account:=private.ensure_ledger_account('driver',new.driver_id,coalesce(v_driver_name,'Driver'),v_mobile);
    perform private.post_ledger_line(v_party_account,new.booking_id,'Driver expense reimbursement payable · '||new.id,
      0,new.amount,'posted',new.driver_id,'expense:'||new.id||':driver');
  else
    v_cash_type:=case when new.payment_method in ('online','bank_transfer','card') then 'bank' else 'cash' end;
    v_cash_name:=case when v_cash_type='bank' then 'Office Bank' else 'Office Cash' end;
    v_cash_account:=private.ensure_ledger_account(v_cash_type,null,v_cash_name,null);
    perform private.post_ledger_line(v_cash_account,new.booking_id,'Company-paid expense · '||new.id,
      0,new.amount,'posted',new.driver_id,'expense:'||new.id||':cash');
  end if;
  return new;
end;
$$;

create or replace function private.set_driver_fuel_recorded()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if coalesce(auth.jwt()->'app_metadata'->>'role','')='driver' then
    if new.driver_id is distinct from auth.uid() then
      raise exception 'Drivers may record fuel logs only for their own account.';
    end if;
    new.status:='recorded';
  end if;
  return new;
end;
$$;

create or replace function private.post_recorded_fuel_to_ledger()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_expense_account uuid; v_party_account uuid; v_cash_account uuid;
  v_driver_name text; v_mobile text; v_cash_type text; v_cash_name text;
begin
  if new.status not in ('recorded','approved') then return new; end if;
  v_expense_account:=private.ensure_ledger_account('other',null,'Fuel / '||upper(coalesce(new.fuel_type,'OTHER'))||' Expense',null);
  perform private.post_ledger_line(v_expense_account,new.booking_id,'Fuel expense · '||new.id,
    new.amount,0,'posted',new.driver_id,'fuel_log:'||new.id||':expense');
  if new.paid_by='driver' then
    select full_name,mobile into v_driver_name,v_mobile from public.profiles where user_id=new.driver_id;
    v_party_account:=private.ensure_ledger_account('driver',new.driver_id,coalesce(v_driver_name,'Driver'),v_mobile);
    perform private.post_ledger_line(v_party_account,new.booking_id,'Driver fuel reimbursement payable · '||new.id,
      0,new.amount,'posted',new.driver_id,'fuel_log:'||new.id||':driver');
  else
    v_cash_type:=case when new.paid_by='company_card' then 'bank' else 'cash' end;
    v_cash_name:=case when v_cash_type='bank' then 'Office Bank' else 'Office Cash' end;
    v_cash_account:=private.ensure_ledger_account(v_cash_type,null,v_cash_name,null);
    perform private.post_ledger_line(v_cash_account,new.booking_id,'Company-paid fuel expense · '||new.id,
      0,new.amount,'posted',new.driver_id,'fuel_log:'||new.id||':cash');
  end if;
  return new;
end;
$$;

drop trigger if exists expenses_set_driver_recorded on public.expenses;
create trigger expenses_set_driver_recorded before insert on public.expenses
for each row execute function private.set_driver_expense_recorded();
drop trigger if exists expenses_post_recorded_insert on public.expenses;
create trigger expenses_post_recorded_insert after insert on public.expenses
for each row execute function private.post_recorded_expense_to_ledger();

drop trigger if exists fuel_logs_set_driver_recorded on public.fuel_logs;
create trigger fuel_logs_set_driver_recorded before insert on public.fuel_logs
for each row execute function private.set_driver_fuel_recorded();
drop trigger if exists fuel_logs_post_recorded_insert on public.fuel_logs;
create trigger fuel_logs_post_recorded_insert after insert on public.fuel_logs
for each row execute function private.post_recorded_fuel_to_ledger();

-- Supplier/vendor users can read their own unified party account and ledger.
drop policy if exists "read ledger accounts by admin or owner" on public.ledger_accounts;
create policy "read ledger accounts by admin or owner"
on public.ledger_accounts for select to authenticated
using (
  (select private.is_admin())
  or (party_type='driver' and party_id=(select auth.uid()))
  or (party_type in ('vendor','supplier') and party_id in
      (select v.id from public.vendors v where v.user_id=(select auth.uid())))
);
drop policy if exists "read ledger entries by admin or owner" on public.ledger_entries;
create policy "read ledger entries by admin or owner"
on public.ledger_entries for select to authenticated
using (
  (select private.is_admin())
  or exists (
    select 1 from public.ledger_accounts a
    where a.id=ledger_entries.account_id and (
      (a.party_type='driver' and a.party_id=(select auth.uid()))
      or (a.party_type in ('vendor','supplier') and a.party_id in
          (select v.id from public.vendors v where v.user_id=(select auth.uid())))
    )
  )
);

-- A booking may have a source Vendor and a different assigned Supplier. Both parties must
-- be able to see their own side of the same booking; COALESCE would hide one of them.
drop policy if exists "read bookings by authorized role" on public.bookings;
create policy "read bookings by authorized role" on public.bookings
for select to authenticated using (
  (select private.is_admin())
  or assigned_driver_id=(select auth.uid())
  or vendor_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
  or assigned_vendor_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
);
drop policy if exists "update bookings by admin or assigned vendor" on public.bookings;
create policy "update bookings by admin or assigned vendor" on public.bookings
for update to authenticated
using (
  (select private.is_admin())
  or vendor_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
  or assigned_vendor_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
)
with check (
  (select private.is_admin())
  or vendor_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
  or assigned_vendor_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
);

drop policy if exists "read booking financials by authorized role" on public.booking_financials;
create policy "read booking financials by authorized role" on public.booking_financials
for select to authenticated using (
  (select private.is_admin())
  or exists(select 1 from public.bookings b where b.id=booking_financials.booking_id and b.assigned_driver_id=(select auth.uid()))
  or vendor_settlement_party_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
  or exists(select 1 from public.bookings b where b.id=booking_financials.booking_id and (
    b.vendor_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
    or b.assigned_vendor_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
  ))
);

drop policy if exists "read admin or assigned driver payments" on public.payments;
create policy "read admin or party payments" on public.payments
for select to authenticated using (
  (((select auth.jwt())->'app_metadata'->>'role')='admin')
  or exists(select 1 from public.bookings b where b.id=payments.booking_id and b.assigned_driver_id=(select auth.uid()))
  or (party_type in ('vendor','supplier') and party_id in
      (select v.id from public.vendors v where v.user_id=(select auth.uid())))
);

-- New workflow tables are private by default; all mutations go through authenticated,
-- role-checked RPCs in the next application migration.
alter table public.booking_settlement_legs enable row level security;
alter table public.party_adjustments enable row level security;
alter table public.payment_allocations enable row level security;
alter table public.round_trip_pricing enable row level security;

create policy "admin reads booking settlement legs" on public.booking_settlement_legs
for select to authenticated using ((select private.is_admin()));
create policy "admin reads party adjustments" on public.party_adjustments
for select to authenticated using ((select private.is_admin()));
create policy "admin manages payment allocations" on public.payment_allocations
for all to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "authenticated reads round trip pricing" on public.round_trip_pricing
for select to authenticated using (true);
create policy "admin manages round trip pricing" on public.round_trip_pricing
for all to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));

comment on table public.booking_settlement_legs is 'Independent vendor and supplier settlement legs per booking; ledger postings are idempotent by source_key.';
comment on table public.party_adjustments is 'Immutable debit notes, credit notes and manual party adjustments.';
comment on table public.payment_allocations is 'Allocates partial payments to booking or adjustment documents.';
comment on table public.round_trip_pricing is 'Configurable round-trip per-km, minimum-km, food and night allowance rates.';
