-- UP POS BackOffice - 0004 sync RPCs
-- All RPCs derive tenant from the JWT (private.current_tenant_id()); any
-- tenant_id sent by a client is ignored. Batches are idempotent via sync_batches.

alter table public.employees alter column pos_user_id drop not null;

create or replace function private.begin_batch(p_batch uuid, p_device uuid, p_kind text, p_rows int)
returns boolean language plpgsql security definer set search_path = public, private
as $$
declare v_tenant uuid;
begin
  v_tenant := private.current_tenant_id();
  if v_tenant is null then raise exception 'no tenant for current user'; end if;
  if p_device is not null and not exists (select 1 from public.devices d where d.id = p_device and d.tenant_id = v_tenant) then
    raise exception 'device does not belong to tenant';
  end if;
  begin
    insert into public.sync_batches (tenant_id, batch_id, device_id, kind, row_count)
    values (v_tenant, p_batch, p_device, p_kind, p_rows);
    return true;
  exception when unique_violation then
    return false;
  end;
end $$;

create or replace function public.register_device(p_installation_id uuid, p_device_name text, p_app_version text)
returns table (id uuid, tenant_id uuid)
language plpgsql security definer set search_path = public, private
as $$
declare v_tenant uuid; v_id uuid;
begin
  v_tenant := private.current_tenant_id();
  if v_tenant is null then raise exception 'no tenant for current user'; end if;
  insert into public.devices (tenant_id, installation_id, device_name, app_version, last_seen_at)
  values (v_tenant, p_installation_id, p_device_name, p_app_version, now())
  on conflict (tenant_id, installation_id) do update
    set device_name = coalesce(excluded.device_name, public.devices.device_name),
        app_version = coalesce(excluded.app_version, public.devices.app_version),
        last_seen_at = now(), updated_at = now()
  returning public.devices.id into v_id;
  return query select v_id, v_tenant;
end $$;

-- ---------------------------------------------------------------- company
create or replace function public.push_company(
  p_batch uuid, p_device uuid, p_base_version int, p_force boolean, p_data jsonb)
returns jsonb language plpgsql security definer set search_path = public, private
as $$
declare
  v_tenant uuid := private.current_tenant_id();
  v_existing public.company_settings;
  v_new_version int;
begin
  if v_tenant is null then raise exception 'no tenant for current user'; end if;
  if not private.begin_batch(p_batch, p_device, 'company', 1) then
    return jsonb_build_object('applied', false, 'duplicate', true);
  end if;
  select * into v_existing from public.company_settings cs where cs.tenant_id = v_tenant for update;
  if found and not p_force and p_base_version is distinct from v_existing.version then
    return jsonb_build_object('applied', false, 'conflict', true,
      'server', to_jsonb(v_existing));
  end if;
  v_new_version := coalesce(v_existing.version, 0) + 1;
  insert into public.company_settings (
    tenant_id, name, street_name, additional_street_name, building_number, plot_identification,
    city_subdivision_name, country_subentity, postal_code, city, country_code, country_name,
    tax_number, email, phone_number, bank_account_number, bank_details, logo_path, logo_sha256,
    version, updated_at, updated_by_device, updated_by_user)
  values (
    v_tenant,
    coalesce(p_data->>'name',''), p_data->>'street_name', p_data->>'additional_street_name',
    p_data->>'building_number', p_data->>'plot_identification', p_data->>'city_subdivision_name',
    p_data->>'country_subentity', p_data->>'postal_code', p_data->>'city',
    p_data->>'country_code', p_data->>'country_name', p_data->>'tax_number',
    p_data->>'email', p_data->>'phone_number', p_data->>'bank_account_number',
    p_data->>'bank_details', p_data->>'logo_path', p_data->>'logo_sha256',
    v_new_version, now(), p_device, auth.uid())
  on conflict (tenant_id) do update set
    name = excluded.name, street_name = excluded.street_name,
    additional_street_name = excluded.additional_street_name, building_number = excluded.building_number,
    plot_identification = excluded.plot_identification, city_subdivision_name = excluded.city_subdivision_name,
    country_subentity = excluded.country_subentity, postal_code = excluded.postal_code,
    city = excluded.city, country_code = excluded.country_code, country_name = excluded.country_name,
    tax_number = excluded.tax_number, email = excluded.email, phone_number = excluded.phone_number,
    bank_account_number = excluded.bank_account_number, bank_details = excluded.bank_details,
    logo_path = excluded.logo_path, logo_sha256 = excluded.logo_sha256,
    version = excluded.version, updated_at = excluded.updated_at,
    updated_by_device = excluded.updated_by_device, updated_by_user = excluded.updated_by_user;
  return jsonb_build_object('applied', true, 'version', v_new_version);
end $$;

create or replace function public.update_company_web(p_data jsonb)
returns jsonb language plpgsql security definer set search_path = public, private
as $$
declare v_tenant uuid := private.current_tenant_id(); v_version int;
begin
  if v_tenant is null or not private.is_tenant_admin() then raise exception 'admin required'; end if;
  insert into public.company_settings (tenant_id, name, version, updated_at, updated_by_user)
  values (v_tenant, coalesce(p_data->>'name',''), 1, now(), auth.uid())
  on conflict (tenant_id) do nothing;
  update public.company_settings cs set
    name = coalesce(p_data->>'name', cs.name),
    street_name = coalesce(p_data->>'street_name', cs.street_name),
    additional_street_name = coalesce(p_data->>'additional_street_name', cs.additional_street_name),
    building_number = coalesce(p_data->>'building_number', cs.building_number),
    plot_identification = coalesce(p_data->>'plot_identification', cs.plot_identification),
    city_subdivision_name = coalesce(p_data->>'city_subdivision_name', cs.city_subdivision_name),
    country_subentity = coalesce(p_data->>'country_subentity', cs.country_subentity),
    postal_code = coalesce(p_data->>'postal_code', cs.postal_code),
    city = coalesce(p_data->>'city', cs.city),
    country_code = coalesce(p_data->>'country_code', cs.country_code),
    country_name = coalesce(p_data->>'country_name', cs.country_name),
    tax_number = coalesce(p_data->>'tax_number', cs.tax_number),
    email = coalesce(p_data->>'email', cs.email),
    phone_number = coalesce(p_data->>'phone_number', cs.phone_number),
    bank_account_number = coalesce(p_data->>'bank_account_number', cs.bank_account_number),
    bank_details = coalesce(p_data->>'bank_details', cs.bank_details),
    logo_path = coalesce(p_data->>'logo_path', cs.logo_path),
    logo_sha256 = coalesce(p_data->>'logo_sha256', cs.logo_sha256),
    version = cs.version + 1, updated_at = now(), updated_by_device = null, updated_by_user = auth.uid()
  where cs.tenant_id = v_tenant
  returning cs.version into v_version;
  insert into public.audit_log (tenant_id, actor_user_id, action, entity, entity_key, details)
  values (v_tenant, auth.uid(), 'company.update', 'company_settings', v_tenant::text, p_data);
  return jsonb_build_object('applied', true, 'version', v_version);
end $$;

-- ---------------------------------------------------------------- employees
create or replace function public.push_employees(p_batch uuid, p_device uuid, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, private
as $$
declare
  v_tenant uuid := private.current_tenant_id();
  r jsonb; v_errors jsonb := '[]'::jsonb; v_applied int := 0;
  v_existing public.employees;
  v_hash text;
begin
  if v_tenant is null then raise exception 'no tenant for current user'; end if;
  if not private.begin_batch(p_batch, p_device, 'employees', jsonb_array_length(p_rows)) then
    return jsonb_build_object('applied', false, 'duplicate', true, 'count', 0, 'errors', v_errors);
  end if;
  for r in select value from jsonb_array_elements(p_rows) loop
    begin
      if r ? 'cloud_id' and r->>'cloud_id' is not null and r ? 'pos_user_id' and r->>'pos_user_id' is not null then
        update public.employees e set pos_user_id = (r->>'pos_user_id')::bigint, updated_at = now()
        where e.id = (r->>'cloud_id')::uuid and e.tenant_id = v_tenant
          and (e.pos_user_id is null or e.pos_user_id = (r->>'pos_user_id')::bigint);
        v_applied := v_applied + 1;
        continue;
      end if;
      v_hash := nullif(upper(r->>'pos_password_hash'), '');
      select * into v_existing from public.employees e
       where e.tenant_id = v_tenant and e.pos_user_id = (r->>'pos_user_id')::bigint;
      if found then
        if v_existing.first_name is distinct from coalesce(r->>'first_name','')
           or v_existing.last_name is distinct from coalesce(r->>'last_name','')
           or v_existing.email is distinct from nullif(r->>'email','')
           or v_existing.access_level is distinct from coalesce((r->>'access_level')::int, 0)
           or v_existing.is_enabled is distinct from coalesce((r->>'is_enabled')::boolean, true)
           or (v_hash is not null and v_existing.pos_password_hash is distinct from v_hash) then
          update public.employees e set
            first_name = coalesce(r->>'first_name',''), last_name = coalesce(r->>'last_name',''),
            email = nullif(r->>'email',''), access_level = coalesce((r->>'access_level')::int, 0),
            is_enabled = coalesce((r->>'is_enabled')::boolean, true),
            pos_password_hash = coalesce(v_hash, e.pos_password_hash),
            version = e.version + 1, updated_at = now(), deleted_at = null
          where e.id = v_existing.id;
        end if;
      else
        insert into public.employees (tenant_id, pos_user_id, first_name, last_name, email,
          access_level, is_enabled, pos_password_hash)
        values (v_tenant, (r->>'pos_user_id')::bigint, coalesce(r->>'first_name',''),
          coalesce(r->>'last_name',''), nullif(r->>'email',''),
          coalesce((r->>'access_level')::int, 0), coalesce((r->>'is_enabled')::boolean, true), v_hash);
      end if;
      v_applied := v_applied + 1;
    exception when unique_violation then
      v_errors := v_errors || jsonb_build_object('pos_user_id', r->>'pos_user_id', 'error', 'duplicate POS password hash');
    end;
  end loop;
  return jsonb_build_object('applied', true, 'count', v_applied, 'errors', v_errors);
end $$;

create or replace function public.create_web_employee(
  p_first_name text, p_last_name text, p_email text, p_access_level int, p_is_enabled boolean, p_pin text)
returns jsonb language plpgsql security definer set search_path = public, private
as $$
declare v_tenant uuid := private.current_tenant_id(); v_id uuid; v_hash text;
begin
  if v_tenant is null or not private.is_tenant_admin() then raise exception 'admin required'; end if;
  if p_pin is null or char_length(p_pin) = 0 then raise exception 'POS password is required for a new employee'; end if;
  v_hash := upper(encode(sha256(convert_to(p_pin, 'UTF8')), 'hex'));
  begin
    insert into public.employees (tenant_id, pos_user_id, first_name, last_name, email, access_level, is_enabled, pos_password_hash)
    values (v_tenant, null, coalesce(p_first_name,''), coalesce(p_last_name,''), nullif(btrim(p_email),''),
      coalesce(p_access_level,0), coalesce(p_is_enabled,true), v_hash)
    returning id into v_id;
  exception when unique_violation then
    raise exception 'An employee with this POS password already exists';
  end;
  insert into public.audit_log (tenant_id, actor_user_id, action, entity, entity_key, details)
  values (v_tenant, auth.uid(), 'employee.create', 'employees', v_id::text,
    jsonb_build_object('first_name', p_first_name, 'last_name', p_last_name, 'access_level', p_access_level));
  return jsonb_build_object('id', v_id, 'pos_user_id', null);
end $$;

create or replace function public.update_web_employee(
  p_id uuid, p_first_name text, p_last_name text, p_email text, p_access_level int, p_is_enabled boolean, p_pin text default null)
returns jsonb language plpgsql security definer set search_path = public, private
as $$
declare v_tenant uuid := private.current_tenant_id(); v_hash text;
begin
  if v_tenant is null or not private.is_tenant_admin() then raise exception 'admin required'; end if;
  v_hash := case when p_pin is null or char_length(p_pin) = 0 then null
                 else upper(encode(sha256(convert_to(p_pin, 'UTF8')), 'hex')) end;
  begin
    update public.employees e set
      first_name = coalesce(p_first_name, e.first_name),
      last_name = coalesce(p_last_name, e.last_name),
      email = nullif(btrim(coalesce(p_email, '')), ''),
      access_level = coalesce(p_access_level, e.access_level),
      is_enabled = coalesce(p_is_enabled, e.is_enabled),
      pos_password_hash = coalesce(v_hash, e.pos_password_hash),
      version = e.version + 1, updated_at = now()
    where e.tenant_id = v_tenant and e.id = p_id;
  exception when unique_violation then
    raise exception 'An employee with this POS password already exists';
  end;
  if not found then raise exception 'employee not found'; end if;
  insert into public.audit_log (tenant_id, actor_user_id, action, entity, entity_key, details)
  values (v_tenant, auth.uid(), 'employee.update', 'employees', p_id::text,
    jsonb_build_object('first_name', p_first_name, 'access_level', p_access_level, 'pin_changed', v_hash is not null));
  return jsonb_build_object('id', p_id);
end $$;

create or replace function public.pull_employee_pin_hashes()
returns table (cloud_id uuid, pos_user_id bigint, pos_password_hash text, version int)
language sql security definer set search_path = public, private
as $$
  select e.id, e.pos_user_id, e.pos_password_hash, e.version
  from public.employees e
  where e.tenant_id = private.current_tenant_id() and e.pos_password_hash is not null
$$;

create or replace function public.push_security_levels(p_batch uuid, p_device uuid, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, private
as $$
declare v_tenant uuid := private.current_tenant_id(); r jsonb; v_applied int := 0;
begin
  if v_tenant is null then raise exception 'no tenant for current user'; end if;
  if not private.begin_batch(p_batch, p_device, 'security_levels', jsonb_array_length(p_rows)) then
    return jsonb_build_object('applied', false, 'duplicate', true, 'count', 0);
  end if;
  for r in select value from jsonb_array_elements(p_rows) loop
    insert into public.security_key_levels (tenant_id, key_name, level)
    values (v_tenant, r->>'key_name', coalesce((r->>'level')::int, 0))
    on conflict (tenant_id, key_name) do update set
      level = excluded.level,
      version = public.security_key_levels.version + 1,
      updated_at = now()
    where public.security_key_levels.level is distinct from excluded.level;
    v_applied := v_applied + 1;
  end loop;
  return jsonb_build_object('applied', true, 'count', v_applied);
end $$;
