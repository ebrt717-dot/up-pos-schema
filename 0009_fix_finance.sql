-- Fix: explicit output column names for UNION-derived ordering in finance history.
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
