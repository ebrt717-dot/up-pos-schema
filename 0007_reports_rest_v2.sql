-- UP POS BackOffice - 0007 purchase/stock/finance reports (faithful .frx translations)
-- Deviation (documented): the original .frx SQL accepts CashRegisterId but never
-- filters on it; here the filter is applied where a document/cash register exists.

create or replace function public.report_purchase_products(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (id bigint, code text, name text, measurement_unit text, quantity numeric, total_tax numeric, total numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select p.pos_id, p.code, p.name, p.measurement_unit_name,
    sum(case when dt.stock_direction = 2 then -di.quantity else di.quantity end),
    sum(case when dt.stock_direction = 2 then -1 else 1 end * coalesce(t.amount, 0)),
    sum(case when dt.stock_direction = 2 then -1 else 1 end * di.total_after_document_discount)
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  left join (select dit.document_item_uuid, sum(dit.amount) as amount
             from public.document_item_taxes dit group by dit.document_item_uuid) t
         on t.document_item_uuid = di.id
  where dt.document_category_id = 1
    and (p_product_id is null or p.pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by p.pos_id, p.code, p.name, p.measurement_unit_name
$$;

create or replace function public.report_purchase_suppliers(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (name text, total_tax numeric, total numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select c.name,
    sum(case when dt.stock_direction = 2 then -1 else 1 end * coalesce(t.amount, 0)),
    sum(case when dt.stock_direction = 2 then -1 else 1 end * di.total_after_document_discount)
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.customers c on c.pos_id = d.customer_pos_id and c.tenant_id = d.tenant_id
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  left join (select dit.document_item_uuid, sum(dit.amount) as amount
             from public.document_item_taxes dit group by dit.document_item_uuid) t
         on t.document_item_uuid = di.id
  where dt.document_category_id = 1
    and (p_product_id is null or di.product_pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by c.name
$$;

create or replace function public.report_purchase_unpaid(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null)
returns table (number text, date date, due_date date, total numeric, customer_id bigint,
  customer_name text, total_paid numeric, total_unpaid numeric)
language sql stable as $$
  select d.number, d.date, d.due_date, d.total, c.pos_id, c.name,
    d.total - sum(case when pay.id is null then d.total when pt.mark_as_paid = false then pay.amount else 0 end)
              * (case when dt.stock_direction = 1 then 1.00 else -1.00 end),
    sum(case when pay.id is null then d.total when pt.mark_as_paid = false then pay.amount else 0 end)
              * (case when dt.stock_direction = 1 then 1.00 else -1.00 end)
  from public.documents d
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  join public.customers c on c.pos_id = d.customer_pos_id and c.tenant_id = d.tenant_id
  left join public.document_payments pay on pay.document_uuid = d.id
  left join public.payment_types pt on pt.pos_id = pay.payment_type_pos_id and pt.tenant_id = d.tenant_id
  where dt.document_category_id = 1 and d.paid_status = 1
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
  group by c.pos_id, c.name, d.number, d.date, d.due_date, d.total, dt.stock_direction
$$;

create or replace function public.report_purchase_discounts(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null)
returns table (id bigint, number text, date date, total numeric, customer_id bigint,
  customer text, "user" text, total_discount numeric)
language sql stable as $$
  select d.pos_document_id, d.number, d.date, d.total, c.pos_id, c.name,
    btrim(coalesce(u.first_name,'') || ' ' || coalesce(u.last_name,'')), sum(t.total_discount)
  from (
    select dd.id as doc_uuid, dd.pos_document_id,
      case when dt2.stock_direction = 2 then -1 else 1 end *
      case when dd.discount_type = 0 then
        case when dd.discount < 100.00 then (dd.total / ((100.00 - dd.discount) / 100.00)) - dd.total
             else (select sum(di2.quantity * di2.price_after_discount)
                   from public.document_items di2 where di2.document_uuid = dd.id) end
      else dd.discount end as total_discount
    from public.documents dd
    join public.document_types dt2 on dt2.pos_id = dd.document_type_pos_id and dt2.tenant_id = dd.tenant_id
    where dt2.document_category_id = 1 and dd.discount > 0
    union all
    select dd.id, dd.pos_document_id,
      case when dt2.stock_direction = 2 then -1 else 1 end * di2.quantity * (di2.price - di2.price_after_discount)
    from public.document_items di2
    join public.documents dd on dd.id = di2.document_uuid
    join public.document_types dt2 on dt2.pos_id = dd.document_type_pos_id and dt2.tenant_id = dd.tenant_id
    where dt2.document_category_id = 1 and di2.discount > 0
  ) t
  join public.documents d on d.id = t.doc_uuid
  join public.customers c on c.pos_id = d.customer_pos_id and c.tenant_id = d.tenant_id
  join public.employees u on u.pos_user_id = d.user_pos_id and u.tenant_id = d.tenant_id
  where (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
  group by d.pos_document_id, d.number, d.date, d.total, c.pos_id, c.name, u.first_name, u.last_name
$$;

create or replace function public.report_purchase_item_discounts(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (id bigint, code text, name text, total_discount numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select p.pos_id, p.code, p.name,
    sum(case when dt.stock_direction = 2 then -1 else 1 end * (di.quantity * (di.price - di.price_after_discount)))
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  join public.customers c on c.pos_id = d.customer_pos_id and c.tenant_id = d.tenant_id
  join public.employees u on u.pos_user_id = d.user_pos_id and u.tenant_id = d.tenant_id
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  where dt.document_category_id = 1 and di.discount > 0
    and (p_product_id is null or p.pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by p.pos_id, p.code, p.name
$$;

create or replace function public.report_purchase_invoice_list(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (date date, number text, reference_document_number text, customer text,
  items_count bigint, quantity numeric, total numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select d.date, d.number, d.reference_document_number, c.name, count(di.id),
    sum(case when dt.stock_direction = 2 then -di.quantity else di.quantity end),
    case when dt.stock_direction = 2 then -d.total else d.total end
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  join public.customers c on c.pos_id = d.customer_pos_id and c.tenant_id = d.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  where dt.document_category_id = 1
    and (p_product_id is null or p.pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by d.pos_document_id, d.date, d.number, d.reference_document_number, c.name, d.total, dt.stock_direction
$$;

create or replace function public.report_purchase_tax(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (name text, rate numeric, is_fixed boolean, total_tax numeric, total numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select t.name, coalesce(t.rate, 0), coalesce(t.is_fixed, false),
    sum(coalesce(case when dt.stock_direction = 2 then -1 else 1 end * dit.amount, 0)),
    sum(coalesce(case when dt.stock_direction = 2 then -1 else 1 end
        * ((di.total_after_document_discount * dit.amount) / nullif(tt.total_tax, 0)),
        case when dt.stock_direction = 2 then -1 else 1 end * di.total_after_document_discount))
  from public.documents d
  join public.document_items di on di.document_uuid = d.id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  left join public.document_item_taxes dit on dit.document_item_uuid = di.id
  left join public.taxes t on t.pos_id = dit.tax_pos_id and t.tenant_id = d.tenant_id
  left join (select document_item_uuid, sum(amount) as total_tax
             from public.document_item_taxes group by document_item_uuid) tt
         on tt.document_item_uuid = di.id
  where dt.document_category_id = 1 and dt.stock_direction > 0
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

create or replace function public.report_stock_return_products(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (id bigint, code text, name text, measurement_unit text, quantity numeric, total_tax numeric, total numeric, date date)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select p.pos_id, p.code, p.name, p.measurement_unit_name,
    sum(di.quantity), sum(coalesce(t.amount, 0)), sum(di.total_after_document_discount), d.date
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  left join (select dit.document_item_uuid, sum(dit.amount) as amount
             from public.document_item_taxes dit group by dit.document_item_uuid) t
         on t.document_item_uuid = di.id
  where dt.document_category_id = 1 and dt.code = '120'
    and (p_product_id is null or p.pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by p.pos_id, p.code, p.name, p.measurement_unit_name, d.date
  order by d.date, p.name
$$;

create or replace function public.report_loss_and_damage_products(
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
  where dt.document_category_id = 4
    and (p_product_id is null or p.pos_id = p_product_id)
    and (p_user_id is null or d.user_pos_id = p_user_id)
    and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
    and d.date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by p.pos_id, p.code, p.name, p.measurement_unit_name
$$;

create or replace function public.report_finance_transaction_history(
  p_start date, p_end date, p_customer_id bigint)
returns table (date date, transaction_type text, reference_number text, credit numeric, debit numeric, ordinal int)
language sql stable as $$
  select * from (
    select d.date as date, dt.name as transaction_type, d.number as reference_number,
      case when dt.stock_direction = 2 then null else d.total end as credit,
      case when dt.stock_direction = 1 then null else d.total end as debit, 0 as ordinal
    from public.documents d
    join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
    where d.customer_pos_id = p_customer_id and d.date between p_start and p_end
      and dt.code in ('100','200','220','120')
    union all
    select pay.date, null, d.number,
      case when dt.stock_direction = 1 then null else pay.amount end,
      case when dt.stock_direction = 2 then null else pay.amount end, 1
    from public.document_payments pay
    join public.documents d on d.id = pay.document_uuid
    join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
    join public.payment_types pt on pt.pos_id = pay.payment_type_pos_id and pt.tenant_id = d.tenant_id
    where d.customer_pos_id = p_customer_id and pt.mark_as_paid = true
      and pay.date between p_start and p_end
      and dt.code in ('100','200','220','120')
  ) t order by t.date, t.reference_number, t.ordinal
$$;

create or replace function public.report_finance_previous_balance(
  p_start date, p_customer_id bigint)
returns table (amount numeric)
language sql stable as $$
  select sum(t.credit - t.debit) from (
    select case when dt.stock_direction = 2 then 0.00 else d.total end as credit,
           case when dt.stock_direction = 1 then 0.00 else d.total end as debit
    from public.documents d
    join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
    where d.customer_pos_id = p_customer_id and d.date < p_start and dt.code in ('100','200','220','120')
    union all
    select case when dt.stock_direction = 1 then 0.00 else pay.amount end,
           case when dt.stock_direction = 2 then 0.00 else pay.amount end
    from public.document_payments pay
    join public.documents d on d.id = pay.document_uuid
    join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
    join public.payment_types pt on pt.pos_id = pay.payment_type_pos_id and pt.tenant_id = d.tenant_id
    where d.customer_pos_id = p_customer_id and pt.mark_as_paid = true
      and pay.date < p_start and dt.code in ('100','200','220','120')
  ) t
$$;

create or replace function public.report_stock_movement(
  p_start date, p_end date, p_customer_id bigint default null, p_user_id bigint default null, p_cash_register_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (id bigint, name text, number_of_sales numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups),
  t as (
    select di.product_pos_id,
      sum(case when dt.stock_direction = 2 then 1 else -1 end) as number_of_sales
    from public.document_items di
    join public.documents d on d.id = di.document_uuid
    join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
    join public.customers c on c.pos_id = d.customer_pos_id and c.tenant_id = d.tenant_id
    join public.employees u on u.pos_user_id = d.user_pos_id and u.tenant_id = d.tenant_id
    where dt.document_category_id = 2 and dt.stock_direction > 0
      and (p_product_id is null or di.product_pos_id = p_product_id)
      and (p_customer_id is null or d.customer_pos_id = p_customer_id)
      and (p_user_id is null or d.user_pos_id = p_user_id)
      and (p_cash_register_id is null or d.cash_register_pos_id = p_cash_register_id)
      and d.date between p_start and p_end
    group by di.product_pos_id)
  select p.pos_id, p.name, coalesce(t.number_of_sales, 0)
  from public.products p
  left join t on t.product_pos_id = p.pos_id
  where ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
$$;

create or replace function public.report_starting_cash(
  p_start date, p_end date, p_user_id bigint default null, p_cash_register_id bigint default null)
returns table (first_name text, last_name text, amount numeric, description text,
  starting_cash_type int, z_report_number int, date_created timestamptz)
language sql stable as $$
  select u.first_name, u.last_name,
    case when sc.starting_cash_type = 0 then sc.amount else -sc.amount end,
    sc.description, sc.starting_cash_type, sc.z_report_number, sc.date_created
  from public.starting_cash_records sc
  join public.employees u on u.pos_user_id = sc.user_pos_id and u.tenant_id = sc.tenant_id
  where (p_user_id is null or sc.user_pos_id = p_user_id)
    and (p_cash_register_id is null or sc.cash_register_pos_id = p_cash_register_id)
    and sc.date_created >= p_start::timestamptz
    and sc.date_created < (p_end + 1)::timestamptz
$$;

create or replace function public.report_voided_items(
  p_start date, p_end date, p_user_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (voided_by text, product_name text, order_number text, round_number int,
  quantity numeric, price numeric, discount numeric, discount_type int, is_confirmed boolean,
  reason text, date_created timestamptz, date_voided timestamptz, total numeric)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select coalesce(v.voided_by_name, v.user_name), v.product_name, v.order_number, v.round_number,
    v.quantity, v.price, v.discount, v.discount_type, v.is_confirmed, v.reason,
    v.date_created, v.date_voided, v.total
  from public.pos_voids v
  left join public.products p on p.pos_id = v.product_pos_id and p.tenant_id = v.tenant_id
  where (p_product_id is null or v.product_pos_id = p_product_id)
    and (p_user_id is null or v.user_pos_id = p_user_id or v.voided_by_pos_id = p_user_id)
    and v.date_voided >= p_start::timestamptz
    and v.date_voided < (p_end + 1)::timestamptz
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  order by v.pos_id
$$;

create or replace function public.report_low_stock_warning(
  p_product_id bigint default null, p_customer_id bigint default null,
  p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (id bigint, name text, measurement_unit text, preferred_quantity numeric,
  low_stock_warning_quantity numeric, reorder_point numeric, quantity numeric,
  supplier_id bigint, supplier text)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups),
  s as (
    select sl.product_pos_id, sum(sl.quantity) as quantity
    from public.stock_levels sl group by sl.product_pos_id)
  select p.pos_id, p.name, p.measurement_unit_name, c.preferred_quantity,
    c.low_stock_warning_quantity, c.reorder_point, s.quantity, cs.pos_id, cs.name
  from public.stock_controls c
  join public.products p on p.pos_id = c.product_pos_id and p.tenant_id = c.tenant_id
  left join s on s.product_pos_id = p.pos_id
  left join public.customers cs on cs.pos_id = c.supplier_customer_pos_id and cs.tenant_id = c.tenant_id
  where c.is_low_stock_warning_enabled = true
    and coalesce(s.quantity, 0) <= c.low_stock_warning_quantity
    and (p_product_id is null or p.pos_id = p_product_id)
    and (p_customer_id is null or c.supplier_customer_pos_id = p_customer_id)
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  order by cs.name
$$;

create or replace function public.report_reorder_product_list(
  p_product_id bigint default null, p_customer_id bigint default null,
  p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (id bigint, name text, measurement_unit text, preferred_quantity numeric,
  reorder_quantity numeric, quantity numeric, supplier_id bigint, supplier text)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups),
  s as (
    select sl.product_pos_id, sum(sl.quantity) as quantity
    from public.stock_levels sl group by sl.product_pos_id)
  select p.pos_id, p.name, p.measurement_unit_name, c.preferred_quantity,
    c.preferred_quantity - coalesce(s.quantity, 0), s.quantity, cs.pos_id, cs.name
  from public.stock_controls c
  join public.products p on p.pos_id = c.product_pos_id and p.tenant_id = c.tenant_id
  left join s on s.product_pos_id = p.pos_id
  left join public.customers cs on cs.pos_id = c.supplier_customer_pos_id and cs.tenant_id = c.tenant_id
  where c.reorder_point <> c.preferred_quantity
    and coalesce(s.quantity, 0) <= c.reorder_point
    and (p_product_id is null or p.pos_id = p_product_id)
    and (p_customer_id is null or c.supplier_customer_pos_id = p_customer_id)
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  order by cs.name
$$;

create or replace function public.report_products_expiration_date(
  p_start date, p_end date, p_customer_id bigint default null,
  p_product_id bigint default null, p_product_group_id bigint default null, p_include_subgroups boolean default true)
returns table (id bigint, code text, name text, measurement_unit text, quantity numeric, expiration_date date)
language sql stable as $$
  with recursive grp(x) as (
    select p_product_group_id where p_product_group_id is not null
    union all
    select pg.pos_id from public.product_groups pg join grp g on pg.parent_pos_id = g.x where p_include_subgroups)
  select p.pos_id, p.code, p.name, p.measurement_unit_name,
    sum(case when dt.stock_direction = 2 then -di.quantity else di.quantity end),
    e.expiration_date
  from public.document_items di
  join public.documents d on d.id = di.document_uuid
  join public.products p on p.pos_id = di.product_pos_id and p.tenant_id = di.tenant_id
  join public.document_types dt on dt.pos_id = d.document_type_pos_id and dt.tenant_id = d.tenant_id
  join public.document_item_expirations e on e.document_item_uuid = di.id
  where (p_product_id is null or p.pos_id = p_product_id)
    and (p_customer_id is null or d.customer_pos_id = p_customer_id)
    and e.expiration_date between p_start and p_end
    and ((p_product_group_id is null and (p_include_subgroups or p.product_group_pos_id is null))
         or p.product_group_pos_id in (select x from grp))
  group by p.pos_id, p.code, p.name, p.measurement_unit_name, e.expiration_date
  order by e.expiration_date
$$;

-- report functions: execute for authenticated only (RLS still applies inside)
revoke all on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
