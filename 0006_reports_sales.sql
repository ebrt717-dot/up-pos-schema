-- UP POS BackOffice - 0006 sales reports
-- Faithful Postgres translations of the FastReport .frx SelectCommands in
-- Templates/Ltr/Reports (see docs/frx-sql-extract.txt). Date ranges are
-- inclusive calendar dates: date >= p_start and date <= p_end.
-- StockDirection: 0=None 1=In 2=Out. DocumentCategoryId: 1=Purchase 2=Sales 4=LossAndDamage.

alter table public.company_settings add column if not exists discount_apply_rule int not null default 1;

-- grp CTE pattern used below (Postgres translation of the SQLite recursive CTE):
--   with recursive grp(x) as (
--     select p_product_group_id where p_product_group_id is not null
--     union all
--     select pg.pos_id from product_groups pg join grp g on pg.parent_pos_id = g.x
--     where p_include_subgroups)
--   ... and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
--        or p.product_group_pos_id in (select x from grp))

create or replace function public.report_sales_products(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (id bigint, code text, name text, measurement_unit text, quantity numeric, total_tax numeric, total numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select p.pos_id, p.code, p.name, p.measurement_unit_name,
    sum(case when dt.stock_direction = 1 then -di.quantity else di.quantity end),
    sum(case when dt.stock_direction = 1 then -1 else 1 end * coalesce(t.amount, 0)),
    sum(case when dt.stock_direction = 1 then -1 else 1 end * di.total_after_document_discount)
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  left join (select dit.document_item_uuid, sum(dit.amount) as amount
             from public.document_item_taxes dit group by dit.document_item_uuid) t
         on t.document_item_uuid = di.id
  where dt.document_category_id = 2 and dt.stock_direction > 0
    and (p_product_id is null or p.pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by p.pos_id, p.code, p.name, p.measurement_unit_name
  order by p.name
$$;

create or replace function public.report_sales_product_groups(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (name text, quantity numeric, total_tax numeric, total numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select coalesce(g.name, 'Products'),
    sum(case when dt.stock_direction = 1 then -di.quantity else di.quantity end),
    sum(case when dt.stock_direction = 1 then -1 else 1 end * coalesce(t.amount, 0)),
    sum(case when dt.stock_direction = 1 then -1 else 1 end * di.total_after_document_discount)
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  left join (select dit.document_item_uuid, sum(dit.amount) as amount
             from public.document_item_taxes dit group by dit.document_item_uuid) t
         on t.document_item_uuid = di.id
  left join public.product_groups g on g.pos_id = p.product_group_pos_id and g.tenant_id = p.tenant_id
  where dt.document_category_id = 2 and dt.stock_direction > 0
    and (p_product_id is null or p.pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by g.name, p.product_group_pos_id
$$;

create or replace function public.report_sales_customers(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (name text, total_tax numeric, total numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select c.name,
    sum(case when dt.stock_direction = 1 then -1 else 1 end * coalesce(t.amount, 0)),
    sum(case when dt.stock_direction = 1 then -1 else 1 end * di.total_after_document_discount)
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.customers c on c.pos_id = d.customer_pos_id and c.tenant_id = d.tenant_id
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  left join (select dit.document_item_uuid, sum(dit.amount) as amount
             from public.document_item_taxes dit group by dit.document_item_uuid) t
         on t.document_item_uuid = di.id
  where dt.document_category_id = 2 and dt.stock_direction > 0
    and (p_product_id is null or di.product_pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by c.name
$$;

create or replace function public.report_sales_tax(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (name text, rate numeric, is_fixed boolean, total_tax numeric, total numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select t.name, coalesce(t.rate, 0), coalesce(t.is_fixed, false),
    sum(coalesce(case when dt.stock_direction = 1 then -1 else 1 end * dit.amount, 0)),
    sum(case when dt.stock_direction = 1 then -1 else 1 end *
        coalesce((di.total_after_document_discount * dit.amount) / nullif(tt.total_tax, 0),
                 di.total_after_document_discount))
  from public.documents d
  join public.document_items di on di.document_uuid = d.id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  left join public.document_item_taxes dit on dit.document_item_uuid = di.id
  left join public.taxes t on t.pos_id = dit.tax_pos_id and t.tenant_id = d.tenant_id
  left join (select document_item_uuid, sum(amount) as total_tax
             from public.document_item_taxes group by document_item_uuid) tt
         on tt.document_item_uuid = di.id
  where dt.document_category_id = 2 and dt.stock_direction > 0
    and (p_product_id is null or di.product_pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by t.pos_id, t.name, t.rate, t.is_fixed
  order by coalesce(t.is_fixed, false) desc, t.rate
$$;

create or replace function public.report_sales_users(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (name text, total numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select trim(coalesce(u.first_name, '') || ' ' || coalesce(u.last_name, '')),
    sum(case when dt.stock_direction = 1 then -di.total_after_document_discount else di.total_after_document_discount end)
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  join public.employees u on u.pos_user_id = d.user_pos_id and u.tenant_id = d.tenant_id
  where dt.document_category_id = 2 and dt.stock_direction > 0
    and (p_product_id is null or di.product_pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by u.pos_user_id, u.first_name, u.last_name
$$;

create or replace function public.report_sales_item_list(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (document_type text, date date, date_created timestamptz, number text,
  reference_document_number text, customer_code text, customer text, order_number text,
  product_id bigint, product_code text, product_name text, measurement_unit text,
  quantity numeric, total_tax numeric, total numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select dt.name, d.date, d.date_created, d.number, d.reference_document_number,
    c.code, c.name, d.order_number, p.pos_id, p.code, p.name, p.measurement_unit_name,
    case when dt.stock_direction = 1 then -di.quantity else di.quantity end,
    case when dt.stock_direction = 1 then -1 else 1 end * coalesce(t.amount, 0),
    case when dt.stock_direction = 1 then -1 else 1 end * di.total_after_document_discount
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.customers c on c.pos_id = d.customer_pos_id and c.tenant_id = d.tenant_id
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  left join (select dit.document_item_uuid, sum(dit.amount) as amount
             from public.document_item_taxes dit group by dit.document_item_uuid) t
         on t.document_item_uuid = di.id
  where dt.document_category_id = 2 and dt.stock_direction > 0
    and (p_product_id is null or p.pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  order by di.pos_item_id
$$;

create or replace function public.report_sales_payment_types(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null)
returns table (date date, total numeric, name text)
language sql stable as $$
  select pay.date,
    sum(case when dt.stock_direction = 1 then -pay.amount else pay.amount end),
    pt.name
  from public.document_payments pay
  join public.documents d on d.id = pay.document_uuid
  join public.payment_types pt on pt.pos_id = pay.payment_type_pos_id and pt.tenant_id = d.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  where dt.document_category_id = 2 and dt.stock_direction > 0
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
  group by pay.date, pt.pos_id, pt.name
$$;

create or replace function public.report_sales_payment_types_users(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null)
returns table (id bigint, name text, payment_type text, total numeric)
language sql stable as $$
  select u.pos_user_id,
    left(trim(coalesce(u.first_name,'') || ' ' || coalesce(u.last_name,'')), 50),
    pt.name,
    sum(case when dt.stock_direction = 1 then -pay.amount else pay.amount end)
  from public.document_payments pay
  join public.documents d on d.id = pay.document_uuid
  join public.payment_types pt on pt.pos_id = pay.payment_type_pos_id and pt.tenant_id = d.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  join public.employees u on u.pos_user_id = d.user_pos_id and u.tenant_id = d.tenant_id
  where dt.document_category_id = 2 and dt.stock_direction > 0
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
  group by u.pos_user_id, u.first_name, u.last_name, pt.name
$$;

create or replace function public.report_sales_payment_types_customers(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null)
returns table (id bigint, name text, payment_type text, total numeric)
language sql stable as $$
  select c.pos_id, left(c.name, 50), pt.name,
    sum(case when dt.stock_direction = 1 then -pay.amount else pay.amount end)
  from public.document_payments pay
  join public.documents d on d.id = pay.document_uuid
  join public.payment_types pt on pt.pos_id = pay.payment_type_pos_id and pt.tenant_id = d.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  join public.customers c on c.pos_id = d.customer_pos_id and c.tenant_id = d.tenant_id
  join public.employees u on u.pos_user_id = d.user_pos_id and u.tenant_id = d.tenant_id
  where dt.document_category_id = 2 and dt.stock_direction > 0
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
  group by c.pos_id, c.name, pt.name
$$;

create or replace function public.report_sales_refunds(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (id bigint, code text, name text, measurement_unit text, quantity numeric, total_tax numeric, total numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select p.pos_id, p.code, p.name, p.measurement_unit_name,
    sum(case when dt.stock_direction = 1 then -di.quantity else di.quantity end),
    sum(case when dt.stock_direction = 1 then -1 else 1 end * coalesce(t.amount, 0)),
    sum(case when dt.stock_direction = 1 then -1 else 1 end * di.total_after_document_discount)
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  left join (select dit.document_item_uuid, sum(dit.amount) as amount
             from public.document_item_taxes dit group by dit.document_item_uuid) t
         on t.document_item_uuid = di.id
  where dt.document_category_id = 2 and dt.stock_direction = 1
    and (p_product_id is null or p.pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by p.pos_id, p.code, p.name, p.measurement_unit_name
$$;

create or replace function public.report_sales_invoice_list(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (date date, number text, customer text, payment_types text, total numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups),
  pv as (
    select pay.document_uuid, string_agg(distinct pt.name, ', ') as payment_types
    from public.document_payments pay
    left join public.payment_types pt on pt.pos_id = pay.payment_type_pos_id and pt.tenant_id = pay.tenant_id
    group by pay.document_uuid)
  select distinct on (d.pos_document_id)
    d.date, d.number, c.name, pv.payment_types,
    case when dt.stock_direction = 1 then -d.total else d.total end
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  join public.customers c on c.pos_id = d.customer_pos_id and c.tenant_id = d.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  left join pv on pv.document_uuid = d.id
  where dt.document_category_id = 2 and dt.stock_direction > 0
    and (p_product_id is null or p.pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  order by d.pos_document_id, d.date
$$;

create or replace function public.report_sales_daily_totals(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null)
returns table (date date, total numeric)
language sql stable as $$
  select d.date,
    sum(case when dt.stock_direction = 1 then -d.total else d.total end)
  from public.documents d
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  where dt.document_category_id = 2 and dt.stock_direction > 0
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
  group by d.date order by d.date
$$;

create or replace function public.report_sales_hourly(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null)
returns table (hour int, total_sales numeric, avg_sales numeric, number_of_sales bigint)
language sql stable as $$
  select extract(hour from d.date_created)::int,
    sum(d.total), avg(d.total), count(distinct d.id)
  from public.documents d
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  where dt.document_category_id = 2 and dt.stock_direction = 2
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
  group by extract(hour from d.date_created)
$$;

create or replace function public.report_sales_hourly_by_product_groups(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (product_group text, hour int, total_sales numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select coalesce(g.name, '(none)'),
    extract(hour from d.date_created)::int,
    sum(di.total_after_document_discount)
  from public.documents d
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  join public.document_items di on di.document_uuid = d.id
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  left join public.product_groups g on g.pos_id = p.product_group_pos_id and g.tenant_id = p.tenant_id
  where dt.document_category_id = 2 and dt.stock_direction = 2
    and (p_product_id is null or di.product_pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by extract(hour from d.date_created), g.pos_id, g.name
$$;

create or replace function public.report_sales_by_order_number(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null)
returns table (order_number text, number_of_sales bigint, total numeric)
language sql stable as $$
  select d.order_number, count(*),
    sum(case when dt.stock_direction = 1 then -d.total else d.total end)
  from public.documents d
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  where dt.document_category_id = 2 and dt.stock_direction > 0
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
  group by d.order_number
$$;

create or replace function public.report_profit_margin(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (id bigint, code text, name text, quantity numeric, total_cost numeric, total numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select p.pos_id, p.code, p.name,
    sum(case when dt.stock_direction = 1 then -di.quantity else di.quantity end),
    round(sum((case when dt.stock_direction = 1 then -di.quantity else di.quantity end) * di.product_cost), 4),
    round(sum(case when dt.stock_direction = 1 then -1 else 1 end * (di.total_after_document_discount - coalesce(t.amount, 0))), 4)
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  left join (select dit.document_item_uuid, sum(dit.amount) as amount
             from public.document_item_taxes dit group by dit.document_item_uuid) t
         on t.document_item_uuid = di.id
  where dt.document_category_id = 2 and dt.stock_direction > 0
    and (p_product_id is null or p.pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by p.pos_id, p.code, p.name
$$;

create or replace function public.report_sales_unpaid(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null)
returns table (number text, date date, due_date date, total numeric, customer_id bigint,
  customer_name text, total_paid numeric, total_unpaid numeric)
language sql stable as $$
  select d.number, d.date, d.due_date, d.total, c.pos_id, c.name,
    d.total - sum(case when pay.id is null then d.total when pt.mark_as_paid = false then pay.amount else 0 end)
              * (case when dt.stock_direction = 1 then -1.00 else 1.00 end),
    sum(case when pay.id is null then d.total when pt.mark_as_paid = false then pay.amount else 0 end)
              * (case when dt.stock_direction = 1 then -1.00 else 1.00 end)
  from public.documents d
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  join public.customers c on c.pos_id = d.customer_pos_id and c.tenant_id = d.tenant_id
  left join public.document_payments pay on pay.document_uuid = d.id
  left join public.payment_types pt on pt.pos_id = pay.payment_type_pos_id and pt.tenant_id = d.tenant_id
  where dt.document_category_id = 2 and dt.stock_direction > 0 and d.paid_status = 1
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
  group by c.pos_id, c.name, d.number, d.date, d.due_date, d.total, dt.stock_direction
$$;

create or replace function public.report_sales_discounts_after_tax(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null)
returns table (id bigint, number text, date date, total numeric, customer_id bigint,
  customer text, "user" text, total_discount numeric)
language sql stable as $$
  select d.pos_document_id, d.number, d.date,
    case when dt.stock_direction = 2 then d.total else -d.total end,
    c.pos_id, c.name, btrim(coalesce(u.first_name,'') || ' ' || coalesce(u.last_name,'')),
    sum((di.price * di.quantity) - di.total_after_document_discount)
      * case when dt.stock_direction = 2 then 1.0000 else -1.0000 end
  from public.documents d
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  join public.customers c on c.pos_id = d.customer_pos_id and c.tenant_id = d.tenant_id
  join public.employees u on u.pos_user_id = d.user_pos_id and u.tenant_id = d.tenant_id
  join public.document_items di on di.document_uuid = d.id
  where dt.document_category_id = 2 and dt.stock_direction > 0
    and (d.discount > 0 or di.discount > 0)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
  group by d.pos_document_id, d.number, d.date, d.total, c.pos_id, c.name,
           u.first_name, u.last_name, dt.stock_direction
$$;

create or replace function public.report_sales_discounts_before_tax(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null)
returns table (id bigint, number text, date date, total numeric, customer_id bigint,
  customer text, "user" text, total_discount numeric, total_before_discount numeric)
language sql stable as $$
  select d.pos_document_id, d.number, d.date,
    (d.total - sum(coalesce(t.total_tax, 0))) * case when dt.stock_direction = 2 then 1 else -1 end,
    c.pos_id, c.name, btrim(coalesce(u.first_name,'') || ' ' || coalesce(u.last_name,'')),
    sum((di.price_before_tax * di.quantity) - (di.total_after_document_discount - coalesce(t.total_tax, 0)))
      * case when dt.stock_direction = 2 then 1 else -1 end,
    (d.total - sum(coalesce(t.total_tax, 0))
     + sum((di.price_before_tax * di.quantity) - (di.total_after_document_discount - coalesce(t.total_tax, 0))))
      * case when dt.stock_direction = 2 then 1 else -1 end
  from public.documents d
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  join public.customers c on c.pos_id = d.customer_pos_id and c.tenant_id = d.tenant_id
  join public.employees u on u.pos_user_id = d.user_pos_id and u.tenant_id = d.tenant_id
  join public.document_items di on di.document_uuid = d.id
  left join (select di2.pos_item_id, sum(dit.amount) as total_tax
             from public.document_item_taxes dit
             join public.document_items di2 on di2.id = dit.document_item_uuid
             group by di2.pos_item_id) t on t.pos_item_id = di.pos_item_id
  where dt.document_category_id = 2 and dt.stock_direction > 0
    and (d.discount > 0 or di.discount > 0)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
  group by d.pos_document_id, d.number, d.date, d.total, c.pos_id, c.name,
           u.first_name, u.last_name, dt.stock_direction
$$;

create or replace function public.report_sales_item_discounts_after_tax(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (id bigint, code text, name text, total_discount numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select p.pos_id, p.code, p.name,
    sum(case when dt.stock_direction = 1 then -1 else 1 end * (di.quantity * (di.price - di.price_after_discount)))
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  join public.customers c on c.pos_id = d.customer_pos_id and c.tenant_id = d.tenant_id
  join public.employees u on u.pos_user_id = d.user_pos_id and u.tenant_id = d.tenant_id
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  where dt.document_category_id = 2 and dt.stock_direction > 0 and di.discount > 0
    and (p_product_id is null or p.pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by p.pos_id, p.code, p.name
$$;

create or replace function public.report_sales_item_discounts_before_tax(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (id bigint, code text, name text, total_discount numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select p.pos_id, p.code, p.name,
    sum(case when dt.stock_direction = 1 then -1 else 1 end * (di.quantity * (di.price_before_tax - di.price_before_tax_after_discount)))
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  join public.customers c on c.pos_id = d.customer_pos_id and c.tenant_id = d.tenant_id
  join public.employees u on u.pos_user_id = d.user_pos_id and u.tenant_id = d.tenant_id
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  where dt.document_category_id = 2 and dt.stock_direction > 0 and di.discount > 0
    and (p_product_id is null or p.pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by p.pos_id, p.code, p.name
$$;
