-- BOWT partner/vendor onboarding, marketplace dispatch and in-app notifications.
-- Existing admin/driver records remain approved and unchanged.
alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles add constraint profiles_role_check check (role in ('admin','driver','vendor'));
alter table public.profiles
  add column if not exists registration_status text not null default 'approved'
    check (registration_status in ('pending','approved','rejected','suspended')),
  add column if not exists vendor_id uuid references public.vendors(id);

alter table public.vendors
  add column if not exists user_id uuid unique references auth.users(id) on delete set null,
  add column if not exists verification_status text not null default 'approved'
    check (verification_status in ('pending','approved','rejected','suspended')),
  add column if not exists email text,
  add column if not exists address text,
  add column if not exists business_name text;

alter table public.vehicles
  add column if not exists vendor_id uuid references public.vendors(id) on delete set null,
  add column if not exists approval_status text not null default 'approved'
    check (approval_status in ('pending','approved','rejected','suspended')),
  add column if not exists rc_number text,
  add column if not exists insurance_expiry date,
  add column if not exists permit_expiry date,
  add column if not exists model_year integer;

alter table public.bookings
  add column if not exists assigned_vendor_id uuid references public.vendors(id),
  add column if not exists assigned_vendor_vehicle_id uuid references public.vehicles(id),
  add column if not exists vendor_acceptance_status text not null default 'not_offered'
    check (vendor_acceptance_status in ('not_offered','pending','accepted','rejected'));

create index if not exists profiles_vendor_id_idx on public.profiles(vendor_id);
create index if not exists vehicles_vendor_id_idx on public.vehicles(vendor_id);
create index if not exists bookings_assigned_vendor_idx on public.bookings(assigned_vendor_id);
create index if not exists bookings_vendor_status_idx on public.bookings(vendor_acceptance_status);

create table if not exists public.user_notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_user_id uuid not null references auth.users(id) on delete cascade,
  notification_type text not null,
  title text not null,
  body text not null,
  booking_id uuid references public.bookings(id) on delete cascade,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists user_notifications_inbox_idx
  on public.user_notifications(recipient_user_id, created_at desc);

create table if not exists public.partner_documents (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null references auth.users(id) on delete cascade,
  vendor_id uuid references public.vendors(id) on delete cascade,
  vehicle_id uuid references public.vehicles(id) on delete cascade,
  document_type text not null,
  file_path text not null,
  document_number text,
  expires_on date,
  review_status text not null default 'pending'
    check (review_status in ('pending','approved','rejected','expired')),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  review_note text,
  created_at timestamptz not null default now(),
  check (vendor_id is not null or vehicle_id is not null)
);
create index if not exists partner_documents_owner_idx on public.partner_documents(owner_user_id, created_at desc);

create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  endpoint text not null unique,
  p256dh text not null,
  auth_secret text not null,
  user_agent text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists push_subscriptions_user_idx on public.push_subscriptions(user_id);

alter table public.user_notifications enable row level security;
alter table public.partner_documents enable row level security;
alter table public.push_subscriptions enable row level security;

grant select, update on public.user_notifications to authenticated;
grant select, insert on public.partner_documents to authenticated;
grant select, insert, update, delete on public.push_subscriptions to authenticated;
grant select, insert, update on public.vehicles to authenticated;
grant select, update on public.bookings to authenticated;
grant select on public.vendors to authenticated;
grant select on public.profiles to authenticated;

create policy "users read own notifications" on public.user_notifications
  for select to authenticated using (recipient_user_id = (select auth.uid()));
create policy "users mark own notifications read" on public.user_notifications
  for update to authenticated using (recipient_user_id = (select auth.uid()))
  with check (recipient_user_id = (select auth.uid()));

create policy "partners read own documents" on public.partner_documents
  for select to authenticated using (
    owner_user_id = (select auth.uid())
    or (select auth.jwt()->'app_metadata'->>'role') = 'admin'
  );
create policy "partners upload own documents" on public.partner_documents
  for insert to authenticated with check (owner_user_id = (select auth.uid()));
create policy "admin manage partner documents" on public.partner_documents
  for all to authenticated
  using ((select auth.jwt()->'app_metadata'->>'role') = 'admin')
  with check ((select auth.jwt()->'app_metadata'->>'role') = 'admin');

create policy "users manage own push subscriptions" on public.push_subscriptions
  for all to authenticated using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy "vendor reads own vendor profile" on public.vendors
  for select to authenticated using (user_id = (select auth.uid()));
create policy "vendor reads own driver profiles" on public.profiles
  for select to authenticated using (
    vendor_id in (select v.id from public.vendors v where v.user_id = (select auth.uid()))
  );
create policy "vendor reads own vehicles" on public.vehicles
  for select to authenticated using (
    vendor_id in (select v.id from public.vendors v where v.user_id = (select auth.uid()))
  );
create policy "vendor registers own vehicles" on public.vehicles
  for insert to authenticated with check (
    vendor_id in (select v.id from public.vendors v where v.user_id = (select auth.uid()))
    and approval_status = 'pending' and is_active = false
  );
create policy "vendor reads assigned bookings" on public.bookings
  for select to authenticated using (
    coalesce(assigned_vendor_id, vendor_id) in
      (select v.id from public.vendors v where v.user_id = (select auth.uid()))
  );
create policy "vendor updates assigned bookings" on public.bookings
  for update to authenticated
  using (
    coalesce(assigned_vendor_id, vendor_id) in
      (select v.id from public.vendors v where v.user_id = (select auth.uid()))
  )
  with check (
    coalesce(assigned_vendor_id, vendor_id) in
      (select v.id from public.vendors v where v.user_id = (select auth.uid()))
  );

create or replace function private.guard_vendor_booking_update()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if (select auth.jwt()->'app_metadata'->>'role') = 'vendor' then
    if (to_jsonb(new) - array['assigned_driver_id','assigned_vendor_vehicle_id','vendor_acceptance_status','status'])
       is distinct from
       (to_jsonb(old) - array['assigned_driver_id','assigned_vendor_vehicle_id','vendor_acceptance_status','status']) then
      raise exception 'Vendor can only accept and assign their own booking.';
    end if;
    if new.vendor_acceptance_status not in ('accepted','rejected')
       or new.status not in ('assigned','booked') then
      raise exception 'Invalid vendor booking decision.';
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists guard_vendor_booking_update on public.bookings;
create trigger guard_vendor_booking_update before update on public.bookings
for each row execute function private.guard_vendor_booking_update();

create or replace function public.vendor_assign_booking(
  p_booking_id uuid,
  p_driver_id uuid,
  p_vehicle_id uuid
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_vendor_id uuid;
  v_booking public.bookings%rowtype;
  v_driver_ok boolean;
  v_vehicle_ok boolean;
begin
  if v_uid is null or (select auth.jwt()->'app_metadata'->>'role') <> 'vendor' then
    raise exception 'Approved vendor login required.';
  end if;
  select v.id into v_vendor_id
  from public.vendors v
  where v.user_id = v_uid and v.is_active = true and v.verification_status = 'approved';
  if v_vendor_id is null then raise exception 'Vendor account is not approved.'; end if;

  select b.* into v_booking
  from public.bookings b
  where b.id = p_booking_id
    and coalesce(b.assigned_vendor_id,b.vendor_id) = v_vendor_id
  for update;
  if v_booking.id is null then raise exception 'This booking is not assigned to your vendor account.'; end if;
  if v_booking.status in ('completed','cancelled','started') then
    raise exception 'This booking can no longer be assigned.';
  end if;

  select exists(
    select 1 from public.profiles p
    where p.user_id = p_driver_id and p.vendor_id = v_vendor_id
      and p.role = 'driver' and p.is_active = true and p.registration_status = 'approved'
  ) into v_driver_ok;
  if not v_driver_ok then raise exception 'Select an approved driver registered under your vendor account.'; end if;

  select exists(
    select 1 from public.vehicles v
    where v.id = p_vehicle_id and v.vendor_id = v_vendor_id
      and v.is_active = true and v.approval_status = 'approved'
  ) into v_vehicle_ok;
  if not v_vehicle_ok then raise exception 'Select an approved vehicle registered under your vendor account.'; end if;

  update public.bookings
  set assigned_vendor_id = v_vendor_id,
      assigned_driver_id = p_driver_id,
      assigned_vendor_vehicle_id = p_vehicle_id,
      vendor_acceptance_status = 'accepted',
      status = 'assigned'
  where id = p_booking_id;

  return jsonb_build_object('success', true, 'booking_id', p_booking_id, 'booking_code', v_booking.booking_code);
end;
$$;
grant execute on function public.vendor_assign_booking(uuid,uuid,uuid) to authenticated;

create or replace function private.create_booking_assignment_notifications()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_vendor_id uuid;
  v_vendor_user uuid;
begin
  if tg_op = 'INSERT' or new.assigned_driver_id is distinct from old.assigned_driver_id then
    if new.assigned_driver_id is not null then
      insert into public.user_notifications(recipient_user_id, notification_type, title, body, booking_id)
      values (new.assigned_driver_id, 'booking_assigned', 'New BOWT booking assigned',
        'Booking ' || coalesce(new.booking_code,'') || ' has been assigned to you. Open BOWT to review trip details.',
        new.id);
    end if;
  end if;

  v_vendor_id := coalesce(new.assigned_vendor_id,new.vendor_id);
  if v_vendor_id is not null and (
    tg_op = 'INSERT' or new.assigned_vendor_id is distinct from old.assigned_vendor_id
    or (new.assigned_vendor_id is null and new.vendor_id is distinct from old.vendor_id)
  ) then
    select v.user_id into v_vendor_user from public.vendors v where v.id = v_vendor_id;
    if v_vendor_user is not null then
      insert into public.user_notifications(recipient_user_id, notification_type, title, body, booking_id)
      values (v_vendor_user, 'booking_offer', 'New BOWT vendor booking',
        'Booking ' || coalesce(new.booking_code,'') || ' is available in your vendor app.',
        new.id);
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.create_booking_assignment_notifications() from public, anon, authenticated;
drop trigger if exists create_booking_assignment_notifications on public.bookings;
create trigger create_booking_assignment_notifications
after insert or update of assigned_driver_id, assigned_vendor_id, vendor_id on public.bookings
for each row execute function private.create_booking_assignment_notifications();

-- The trigger function is intentionally private and SECURITY DEFINER so a driver/vendor action
-- can create only the corresponding recipient's notification without granting client INSERT.
create schema if not exists private;
revoke all on function private.guard_vendor_booking_update() from public, anon;
