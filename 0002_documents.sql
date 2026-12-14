-- UP POS BackOffice - 0002 documents and operational events
-- Local SQLite REAL money values travel as JSON numbers parsed to numeric(19,4)
-- by PostgreSQL; reports replicate the original FastReport SQL semantics.

create table if not exists public.documents (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  pos_document_id bigint not null,
  number text,
  document_type_pos_id bigint not null,
  date date not null,
  date_created timestamptz,
  date_updated timestamptz,
  due_date date,
  stock_date timestamptz,
  user_pos_id bigint,
  customer_pos_id bigint,
  warehouse_pos_id bigint,
  cash_register_pos_id bigint,
  order_number text,
  reference_document_number text,
  total numeric(19,4) not null default 0,
  discount numeric(19,4) not null default 0,
  discount_type int not null default 0,
  discount_apply_rule int not null default 0,
  paid_status int not null default 0,
  service_type int not null default 0,
  note text, internal_note text,
  is_auto_created boolean not null default false,
  is_imported boolean not null default false,
  is_copy boolean not null default false,
  source_device_id uuid,
  synced_at timestamptz not null default now(),
  unique (tenant_id, pos_document_id)
);
create index if not exists documents_tenant_date_idx on public.documents (tenant_id, date);
create index if not exists documents_tenant_updated_idx on public.documents (tenant_id, date_updated, pos_document_id);
create index if not exists documents_tenant_type_date_idx on public.documents (tenant_id, document_type_pos_id, date);

create table if not exists public.document_items (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  document_uuid uuid not null references public.documents(id) on delete cascade,
  pos_item_id bigint not null,
  product_pos_id bigint not null,
  quantity numeric(19,4) not null default 0,
  expected_quantity numeric(19,4) not null default 0,
  discount numeric(19,4) not null default 0,
  discount_type int not null default 0,
  discount_apply_rule int not null default 0,
  price_before_tax numeric(19,4) not null default 0,
  price_before_tax_after_discount numeric(19,4) not null default 0,
  price numeric(19,4) not null default 0,
  price_after_discount numeric(19,4) not null default 0,
  total numeric(19,4) not null default 0,
  product_cost numeric(19,4) not null default 0,
  total_after_document_discount numeric(19,4) not null default 0,
  unique (tenant_id, pos_item_id)
);
create index if not exists document_items_doc_idx on public.document_items (document_uuid);
create index if not exists document_items_product_idx on public.document_items (tenant_id, product_pos_id);

create table if not exists public.document_item_taxes (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  document_item_uuid uuid not null references public.document_items(id) on delete cascade,
  tax_pos_id bigint not null,
  amount numeric(19,4) not null default 0,
  primary key (document_item_uuid, tax_pos_id)
);

create table if not exists public.document_item_expirations (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  document_item_uuid uuid not null references public.document_items(id) on delete cascade,
  expiration_date date not null,
  primary key (document_item_uuid, expiration_date)
);

create table if not exists public.document_payments (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  document_uuid uuid not null references public.documents(id) on delete cascade,
  pos_payment_id bigint not null,
  payment_type_pos_id bigint,
  user_pos_id bigint,
  amount numeric(19,4) not null default 0,
  date date,
  date_created timestamptz,
  unique (tenant_id, pos_payment_id)
);
create index if not exists document_payments_doc_idx on public.document_payments (document_uuid);

create table if not exists public.starting_cash_records (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  pos_id bigint not null,
  user_pos_id bigint,
  cash_register_pos_id bigint,
  amount numeric(19,4) not null default 0,
  description text,
  starting_cash_type int not null default 0,
  z_report_number int,
  date_created timestamptz,
  primary key (tenant_id, pos_id)
);
create index if not exists starting_cash_tenant_date_idx on public.starting_cash_records (tenant_id, date_created);

create table if not exists public.pos_voids (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  pos_id bigint not null,
  product_pos_id bigint,
  user_pos_id bigint,
  voided_by_pos_id bigint,
  voided_by_name text,
  user_name text,
  product_name text,
  order_number text,
  round_number int,
  quantity numeric(19,4) not null default 0,
  price numeric(19,4) not null default 0,
  discount numeric(19,4) not null default 0,
  discount_type int not null default 0,
  is_confirmed boolean not null default false,
  reason text,
  date_created timestamptz,
  date_voided timestamptz,
  total numeric(19,4) not null default 0,
  primary key (tenant_id, pos_id)
);
create index if not exists pos_voids_tenant_date_idx on public.pos_voids (tenant_id, date_voided);

create table if not exists public.sync_batches (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  batch_id uuid not null,
  device_id uuid,
  kind text not null,
  row_count int not null default 0,
  applied_at timestamptz not null default now(),
  primary key (tenant_id, batch_id)
);

create table if not exists public.audit_log (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  actor_user_id uuid,
  actor_device_id uuid,
  action text not null,
  entity text not null,
  entity_key text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists audit_log_tenant_created_idx on public.audit_log (tenant_id, created_at desc);
