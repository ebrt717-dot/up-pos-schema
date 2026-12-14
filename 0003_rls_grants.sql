-- UP POS BackOffice - 0003 RLS, grants, realtime, storage
-- New projects no longer auto-expose tables to the Data API: grants are explicit.
-- Writes go through SECURITY DEFINER RPCs in 0004; the web/desktop roles get
-- read-only table access (employees additionally column-restricted).

do $$
declare t text;
begin
  foreach t in array array[
    'tenants','app_users','devices','company_settings','employees','security_key_levels',
    'security_key_catalog','document_types','payment_types','taxes','product_groups',
    'cash_registers','warehouses','customers','products','stock_levels','stock_controls',
    'documents','document_items','document_item_taxes','document_item_expirations',
    'document_payments','starting_cash_records','pos_voids','sync_batches','audit_log'
  ] loop
    execute format('alter table public.%I enable row level security', t);
  end loop;
end $$;

-- ---------------- grants (read-only for authenticated unless noted)
grant select on public.tenants, public.app_users, public.devices, public.company_settings,
  public.security_key_levels, public.security_key_catalog, public.document_types,
  public.payment_types, public.taxes, public.product_groups, public.cash_registers,
  public.warehouses, public.customers, public.products, public.stock_levels,
  public.stock_controls, public.documents, public.document_items, public.document_item_taxes,
  public.document_item_expirations, public.document_payments, public.starting_cash_records,
  public.pos_voids, public.sync_batches, public.audit_log
  to authenticated;

-- employees: pos_password_hash is deliberately NOT selectable through the Data API.
grant select (id, tenant_id, pos_user_id, first_name, last_name, email, access_level,
  is_enabled, version, created_at, updated_at, deleted_at)
  on public.employees to authenticated;

grant update (full_name) on public.app_users to authenticated;

revoke all on public.tenants, public.app_users, public.devices, public.company_settings,
  public.employees, public.security_key_levels, public.security_key_catalog,
  public.document_types, public.payment_types, public.taxes, public.product_groups,
  public.cash_registers, public.warehouses, public.customers, public.products,
  public.stock_levels, public.stock_controls, public.documents, public.document_items,
  public.document_item_taxes, public.document_item_expirations, public.document_payments,
  public.starting_cash_records, public.pos_voids, public.sync_batches, public.audit_log
  from anon;
revoke all on all tables in schema public from anon;

-- ---------------- tenants
drop policy if exists tenants_select_own on public.tenants;
create policy tenants_select_own on public.tenants for select to authenticated
  using (id = private.current_tenant_id() or owner_id = auth.uid());

-- ---------------- app_users (no recursion: helpers are security definer)
drop policy if exists app_users_select on public.app_users;
create policy app_users_select on public.app_users for select to authenticated
  using (id = auth.uid()
         or (tenant_id = private.current_tenant_id() and private.is_tenant_admin()));
drop policy if exists app_users_update_own_name on public.app_users;
create policy app_users_update_own_name on public.app_users for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

-- ---------------- generic tenant-scoped tables
do $$
declare
  t text;
  tables text[] := array[
    'devices','company_settings','security_key_levels','document_types','payment_types',
    'taxes','product_groups','cash_registers','warehouses','customers','products',
    'stock_levels','stock_controls','documents','document_items','document_item_taxes',
    'document_item_expirations','document_payments','starting_cash_records','pos_voids',
    'sync_batches','audit_log'
  ];
begin
  foreach t in array tables loop
    execute format('drop policy if exists %I_select_tenant on public.%I', t, t);
    execute format(
      'create policy %I_select_tenant on public.%I for select to authenticated using (tenant_id = private.current_tenant_id())',
      t, t);
  end loop;
end $$;

drop policy if exists employees_select_tenant on public.employees;
create policy employees_select_tenant on public.employees for select to authenticated
  using (tenant_id = private.current_tenant_id());

drop policy if exists security_key_catalog_select on public.security_key_catalog;
create policy security_key_catalog_select on public.security_key_catalog for select to authenticated
  using (true);

-- ---------------- realtime: small fast-changing config tables only
do $$
begin
  begin
    alter publication supabase_realtime add table public.company_settings, public.employees, public.security_key_levels;
  exception when duplicate_object then null;
  end;
end $$;

-- ---------------- storage: company logos, one folder per tenant
insert into storage.buckets (id, name, public)
values ('company-logos', 'company-logos', false)
on conflict (id) do nothing;

drop policy if exists company_logos_select on storage.objects;
create policy company_logos_select on storage.objects for select to authenticated
  using (bucket_id = 'company-logos'
         and (storage.foldername(name))[1] = private.current_tenant_id()::text);
drop policy if exists company_logos_insert on storage.objects;
create policy company_logos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'company-logos'
         and (storage.foldername(name))[1] = private.current_tenant_id()::text
         and private.is_tenant_admin());
drop policy if exists company_logos_update on storage.objects;
create policy company_logos_update on storage.objects for update to authenticated
  using (bucket_id = 'company-logos'
         and (storage.foldername(name))[1] = private.current_tenant_id()::text
         and private.is_tenant_admin())
  with check (bucket_id = 'company-logos'
         and (storage.foldername(name))[1] = private.current_tenant_id()::text
         and private.is_tenant_admin());
drop policy if exists company_logos_delete on storage.objects;
create policy company_logos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'company-logos'
         and (storage.foldername(name))[1] = private.current_tenant_id()::text
         and private.is_tenant_admin());
