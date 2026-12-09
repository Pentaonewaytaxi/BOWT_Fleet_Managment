alter table public.vendors
  add column if not exists party_roles text[] not null default array['vendor']::text[];
alter table public.vendors drop constraint if exists vendors_party_roles_check;
alter table public.vendors add constraint vendors_party_roles_check
  check (cardinality(party_roles)>0 and party_roles <@ array['vendor','supplier']::text[]);

-- A supplier and a vendor are roles of one contact, never separate ledger identities.
do $$
declare r record; v_target uuid;
begin
  for r in select id,party_id from public.ledger_accounts where party_type='supplier' and party_id is not null loop
    select id into v_target from public.ledger_accounts where party_type='vendor' and party_id=r.party_id limit 1;
    if v_target is not null then
      update public.ledger_entries set account_id=v_target where account_id=r.id;
      delete from public.ledger_accounts where id=r.id;
    else
      update public.ledger_accounts set party_type='vendor' where id=r.id;
    end if;
  end loop;
end $$;

create or replace function private.ensure_ledger_account(
  p_party_type text,p_party_id uuid,p_display_name text,p_mobile text default null
) returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid; v_party_type text:=case when p_party_type in ('vendor','supplier') then 'vendor' else p_party_type end;
begin
  if p_party_id is null then
    insert into public.ledger_accounts(party_type,party_id,display_name,mobile)
    values(v_party_type,null,p_display_name,p_mobile)
    on conflict(party_type,display_name) where party_id is null
    do update set mobile=coalesce(excluded.mobile,public.ledger_accounts.mobile)
    returning id into v_id;
  else
    insert into public.ledger_accounts(party_type,party_id,display_name,mobile)
    values(v_party_type,p_party_id,p_display_name,p_mobile)
    on conflict(party_type,party_id) where party_id is not null
    do update set display_name=excluded.display_name,mobile=coalesce(excluded.mobile,public.ledger_accounts.mobile)
    returning id into v_id;
  end if;
  return v_id;
end $$;

create or replace function private.tag_booking_party_roles()
returns trigger language plpgsql security definer set search_path='' as $$
declare v_roles text[];
begin
  if new.vendor_id is null then return new; end if;
  select party_roles into v_roles from public.vendors where id=new.vendor_id for update;
  v_roles:=coalesce(v_roles,array[]::text[]);
  if new.booking_source='vendor' then v_roles:=array_append(v_roles,'vendor'); end if;
  if new.vehicle_source='market' then v_roles:=array_append(v_roles,'supplier'); end if;
  update public.vendors
    set party_roles=(select array_agg(distinct role order by role) from unnest(v_roles) role)
  where id=new.vendor_id;
  return new;
end $$;
revoke all on function private.tag_booking_party_roles() from public,anon,authenticated;
drop trigger if exists tag_booking_party_roles on public.bookings;
create trigger tag_booking_party_roles after insert on public.bookings
for each row execute function private.tag_booking_party_roles();

CREATE OR REPLACE FUNCTION private.ensure_ledger_account(p_party_type text, p_party_id uuid, p_display_name text, p_mobile text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid; v_party_type text:=case when p_party_type in ('vendor','supplier') then 'vendor' else p_party_type end;
begin
  if p_party_id is null then
    insert into public.ledger_accounts(party_type,party_id,display_name,mobile)
    values(p_party_type,null,p_display_name,p_mobile)
    on conflict(party_type,display_name) where party_id is null
    do update set mobile=coalesce(excluded.mobile,public.ledger_accounts.mobile)
    returning id into v_id;
  else
    insert into public.ledger_accounts(party_type,party_id,display_name,mobile)
    values(v_party_type,p_party_id,p_display_name,p_mobile)
    on conflict(party_type,party_id) where party_id is not null
    do update set display_name=excluded.display_name,mobile=coalesce(excluded.mobile,public.ledger_accounts.mobile)
    returning id into v_id;
  end if;
  return v_id;
end;
$function$

