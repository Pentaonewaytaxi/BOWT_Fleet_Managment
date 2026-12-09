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
    select v.id into v_vendor_id from public.vendors v where v.user_id = v_uid and v.is_active = true and v.verification_status = 'approved';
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
      if not exists(
        select 1 from public.profiles p
        where p.user_id = new.assigned_driver_id and p.vendor_id = v_vendor_id
          and p.role = 'driver' and p.is_active = true and p.registration_status = 'approved'
      ) then raise exception 'Driver must be approved and belong to this vendor.'; end if;
      if not exists(
        select 1 from public.vehicles v
        where v.id = new.assigned_vendor_vehicle_id and v.vendor_id = v_vendor_id
          and v.is_active = true and v.approval_status = 'approved'
      ) then raise exception 'Vehicle must be approved and belong to this vendor.'; end if;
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
