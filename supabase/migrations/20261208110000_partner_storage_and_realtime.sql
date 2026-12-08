-- Complete vendor assignment validation and secure private partner document storage.
create or replace function private.guard_vendor_booking_update()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_vendor_id uuid;
begin
  if (select auth.jwt()->'app_metadata'->>'role') = 'vendor' then
    select v.id into v_vendor_id from public.vendors v
    where v.user_id = v_uid and v.is_active = true and v.verification_status = 'approved';
    if v_vendor_id is null then raise exception 'Approved vendor account required.'; end if;
    if (to_jsonb(new) - array['assigned_vendor_id','assigned_driver_id','assigned_vendor_vehicle_id','vendor_acceptance_status','status'])
       is distinct from
       (to_jsonb(old) - array['assigned_vendor_id','assigned_driver_id','assigned_vendor_vehicle_id','vendor_acceptance_status','status']) then
      raise exception 'Vendor can only accept or decline their own booking and assign an approved driver and vehicle.';
    end if;
    if coalesce(new.assigned_vendor_id,new.vendor_id) <> v_vendor_id then
      raise exception 'This booking is not assigned to your vendor account.';
    end if;
    if new.vendor_acceptance_status = 'accepted' then
      if new.status <> 'assigned' or new.assigned_driver_id is null or new.assigned_vendor_vehicle_id is null then
        raise exception 'Accepting a vendor booking requires an approved driver and vehicle.';
      end if;
      if not exists(select 1 from public.profiles p where p.user_id=new.assigned_driver_id and p.vendor_id=v_vendor_id and p.role='driver' and p.is_active=true and p.registration_status='approved') then
        raise exception 'Driver must be approved and belong to this vendor.';
      end if;
      if not exists(select 1 from public.vehicles v where v.id=new.assigned_vendor_vehicle_id and v.vendor_id=v_vendor_id and v.is_active=true and v.approval_status='approved') then
        raise exception 'Vehicle must be approved and belong to this vendor.';
      end if;
    elsif new.vendor_acceptance_status = 'rejected' then
      if new.status <> 'booked' then raise exception 'Declined offers must return to booked status.'; end if;
    else
      raise exception 'Invalid vendor decision.';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.guard_vendor_booking_update() from public, anon;

create or replace function private.create_booking_assignment_notifications()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_vendor_id uuid; v_vendor_user uuid;
begin
  if tg_op='INSERT' or new.assigned_driver_id is distinct from old.assigned_driver_id then
    if new.assigned_driver_id is not null then
      insert into public.user_notifications(recipient_user_id,notification_type,title,body,booking_id)
      values(new.assigned_driver_id,'booking_assigned','New BOWT booking assigned',
        'Booking '||coalesce(new.booking_code,'')||' has been assigned to you. Open BOWT to review trip details.',new.id);
    end if;
  end if;
  v_vendor_id:=coalesce(new.assigned_vendor_id,new.vendor_id);
  if v_vendor_id is not null
    and new.vendor_acceptance_status in ('pending','not_offered')
    and (tg_op='INSERT' or new.assigned_vendor_id is distinct from old.assigned_vendor_id
      or (new.assigned_vendor_id is null and new.vendor_id is distinct from old.vendor_id)) then
    select v.user_id into v_vendor_user from public.vendors v where v.id=v_vendor_id;
    if v_vendor_user is not null then
      insert into public.user_notifications(recipient_user_id,notification_type,title,body,booking_id)
      values(v_vendor_user,'booking_offer','New BOWT vendor booking',
        'Booking '||coalesce(new.booking_code,'')||' is available in your vendor app.',new.id);
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.create_booking_assignment_notifications() from public, anon, authenticated;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('partner-documents','partner-documents',false,10485760,array['image/jpeg','image/png','application/pdf'])
on conflict(id) do nothing;

create policy "partner uploads own private documents" on storage.objects
for insert to authenticated
with check (
  bucket_id='partner-documents'
  and (storage.foldername(name))[1]=(select auth.uid())::text
);
create policy "partner reads own private documents" on storage.objects
for select to authenticated
using (
  bucket_id='partner-documents'
  and ((storage.foldername(name))[1]=(select auth.uid())::text
    or (select auth.jwt()->'app_metadata'->>'role')='admin')
);
create policy "admin manages private partner documents" on storage.objects
for all to authenticated
using (bucket_id='partner-documents' and (select auth.jwt()->'app_metadata'->>'role')='admin')
with check (bucket_id='partner-documents' and (select auth.jwt()->'app_metadata'->>'role')='admin');

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname='supabase_realtime' and schemaname='public' and tablename='user_notifications'
  ) then
    alter publication supabase_realtime add table public.user_notifications;
  end if;
end $$;
