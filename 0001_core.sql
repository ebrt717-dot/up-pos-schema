-- UP POS BackOffice - 0001 core schema
-- Multi-tenant: one Supabase project, every tenant-owned row carries tenant_id.
-- Authorization data lives in app_users (server-owned), never in user_metadata.

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to authenticated;

-- ---------------------------------------------------------------- tenants
create table if not exists public.tenants (
  id uuid primary key default gen_random_uuid(),
  store_name text not null check (char_length(btrim(store_name)) > 0),
  owner_id uuid not null unique references auth.users(id) on delete restrict,
  status text not null default 'active' check (status in ('active','suspended')),
  version int not null default 1,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.app_users (
  id uuid primary key references auth.users(id) on delete cascade,
  tenant_id uuid not null references public.tenants(id) on delete restrict,
  role text not null default 'owner' check (role in ('owner','admin')),
  full_name text,
  email text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ------------------------------------------------------------- private auth helpers
create or replace function private.current_tenant_id()
returns uuid language sql stable security definer set search_path = public, private
as $$
  select tenant_id from public.app_users where id = auth.uid() limit 1
$$;

create or replace function private.current_role()
returns text language sql stable security definer set search_path = public, private
as $$
  select role from public.app_users where id = auth.uid() limit 1
$$;

create or replace function private.is_tenant_admin()
returns boolean language sql stable security definer set search_path = public, private
as $$
  select coalesce((select role in ('owner','admin') from public.app_users where id = auth.uid() limit 1), false)
$$;

revoke all on function private.current_tenant_id() from public;
revoke all on function private.current_role() from public;
revoke all on function private.is_tenant_admin() from public;
grant execute on function private.current_tenant_id() to authenticated;
grant execute on function private.current_role() to authenticated;
grant execute on function private.is_tenant_admin() to authenticated;

-- Signup trigger: store_name/full_name arrive in user_metadata at signUp time.
-- They are profile data only; authorization is the app_users row created here.
create or replace function private.handle_new_user()
returns trigger language plpgsql security definer set search_path = public, private
as $$
declare
  v_store text;
  v_name text;
  v_tenant uuid;
begin
  v_store := nullif(btrim(new.raw_user_meta_data ->> 'store_name'), '');
  v_name  := nullif(btrim(new.raw_user_meta_data ->> 'full_name'), '');
  if v_store is null then
    v_store := coalesce(nullif(split_part(new.email, '@', 1), ''), 'My Store');
  end if;
  insert into public.tenants (store_name, owner_id)
  values (v_store, new.id)
  returning id into v_tenant;
  insert into public.app_users (id, tenant_id, role, full_name, email)
  values (new.id, v_tenant, 'owner', v_name, new.email)
  on conflict (id) do nothing;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function private.handle_new_user();

-- Safety net: creates tenant/app_user for an authenticated user that has none
-- (e.g. email-confirmation flow races). Idempotent.
create or replace function public.ensure_my_tenant(p_store_name text default null, p_full_name text default null)
returns table (tenant_id uuid, store_name text, role text)
language plpgsql security definer set search_path = public, private
as $$
declare
  v_uid uuid := auth.uid();
  v_tenant uuid;
  v_store text;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  select au.tenant_id into v_tenant from public.app_users au where au.id = v_uid;
  if v_tenant is null then
    v_store := coalesce(nullif(btrim(p_store_name), ''),
                        nullif(btrim((select raw_user_meta_data ->> 'store_name' from auth.users where id = v_uid)), ''),
                        'My Store');
    insert into public.tenants (store_name, owner_id) values (v_store, v_uid) returning id into v_tenant;
    insert into public.app_users (id, tenant_id, role, full_name, email)
    values (v_uid, v_tenant, 'owner',
            coalesce(nullif(btrim(p_full_name), ''), nullif(btrim((select raw_user_meta_data ->> 'full_name' from auth.users where id = v_uid)), '')),
            (select email from auth.users where id = v_uid))
    on conflict (id) do nothing;
  end if;
  return query select t.id, t.store_name, au.role from public.tenants t join public.app_users au on au.tenant_id = t.id where au.id = v_uid;
end $$;
revoke all on function public.ensure_my_tenant(text, text) from public, anon;
grant execute on function public.ensure_my_tenant(text, text) to authenticated;

-- ---------------------------------------------------------------- devices
create table if not exists public.devices (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  installation_id uuid not null,
  device_name text,
  app_version text,
  last_seen_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, installation_id)
);

-- ---------------------------------------------------------------- company
create table if not exists public.company_settings (
  tenant_id uuid primary key references public.tenants(id) on delete cascade,
  name text not null default '',
  street_name text, additional_street_name text, building_number text,
  plot_identification text, city_subdivision_name text, country_subentity text,
  postal_code text, city text,
  country_code text, country_name text,
  tax_number text, email text, phone_number text,
  bank_account_number text, bank_details text,
  logo_path text, logo_sha256 text,
  version int not null default 1,
  updated_at timestamptz not null default now(),
  updated_by_device uuid,
  updated_by_user uuid
);

-- ---------------------------------------------------------------- employees & security
create table if not exists public.employees (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  pos_user_id bigint not null,
  first_name text not null default '',
  last_name text not null default '',
  email text,
  access_level int not null default 0,
  is_enabled boolean not null default true,
  pos_password_hash text,
  version int not null default 1,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (tenant_id, pos_user_id)
);
create unique index if not exists employees_pin_unique_idx
  on public.employees (tenant_id, pos_password_hash)
  where pos_password_hash is not null and deleted_at is null;

create table if not exists public.security_key_catalog (
  key_name text primary key,
  sort_index int not null default 0
);

create table if not exists public.security_key_levels (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  key_name text not null,
  level int not null default 0,
  version int not null default 1,
  updated_at timestamptz not null default now(),
  primary key (tenant_id, key_name)
);

-- ---------------------------------------------------------------- dimensions used by reports
create table if not exists public.document_types (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  pos_id bigint not null,
  code text, name text,
  document_category_id int not null,
  stock_direction int not null,
  primary key (tenant_id, pos_id)
);

create table if not exists public.payment_types (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  pos_id bigint not null,
  name text,
  mark_as_paid boolean not null default false,
  primary key (tenant_id, pos_id)
);

create table if not exists public.taxes (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  pos_id bigint not null,
  code text, name text,
  rate numeric(19,6) not null default 0,
  is_fixed boolean not null default false,
  is_enabled boolean not null default true,
  primary key (tenant_id, pos_id)
);

create table if not exists public.product_groups (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  pos_id bigint not null,
  parent_pos_id bigint,
  name text,
  primary key (tenant_id, pos_id)
);

create table if not exists public.cash_registers (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  pos_id bigint not null,
  name text,
  primary key (tenant_id, pos_id)
);

create table if not exists public.warehouses (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  pos_id bigint not null,
  name text,
  primary key (tenant_id, pos_id)
);

create table if not exists public.customers (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  pos_id bigint not null,
  code text, name text, tax_number text, email text, phone_number text,
  is_customer boolean not null default true,
  is_supplier boolean not null default true,
  is_enabled boolean not null default true,
  updated_at timestamptz not null default now(),
  primary key (tenant_id, pos_id)
);

create table if not exists public.products (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  pos_id bigint not null,
  code text, name text,
  plu bigint,
  price numeric(19,4) not null default 0,
  cost numeric(19,4) not null default 0,
  last_purchase_price numeric(19,4) not null default 0,
  markup numeric(19,6) not null default 0,
  measurement_unit_name text,
  product_group_pos_id bigint,
  is_enabled boolean not null default true,
  is_service boolean not null default false,
  taxes_snapshot jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now(),
  primary key (tenant_id, pos_id)
);

create table if not exists public.stock_levels (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  product_pos_id bigint not null,
  warehouse_pos_id bigint,
  quantity numeric(19,4) not null default 0,
  updated_at timestamptz not null default now(),
  primary key (tenant_id, product_pos_id, warehouse_pos_id)
);

create table if not exists public.stock_controls (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  product_pos_id bigint not null,
  supplier_customer_pos_id bigint,
  preferred_quantity numeric(19,4) not null default 0,
  low_stock_warning_quantity numeric(19,4) not null default 0,
  reorder_point numeric(19,4) not null default 0,
  is_low_stock_warning_enabled boolean not null default false,
  primary key (tenant_id, product_pos_id)
);
