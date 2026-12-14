-- UP POS BackOffice - 0005 dimension/document/event push RPCs

create or replace function public.push_dimensions(p_batch uuid, p_device uuid, p_kind text, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, private
as $$
declare
  v_tenant uuid := private.current_tenant_id();
  r jsonb; v_applied int := 0; v_errors jsonb := '[]'::jsonb; v_pos bigint; v_stock_updated int := 0;
begin
  if v_tenant is null then raise exception 'no tenant for current user'; end if;
  if not private.begin_batch(p_batch, p_device, 'dims:' || p_kind, jsonb_array_length(p_rows)) then
    return jsonb_build_object('applied', false, 'duplicate', true, 'count', 0, 'errors', v_errors);
  end if;
  for r in select value from jsonb_array_elements(p_rows) loop
    begin
      v_pos := (r->>'pos_id')::bigint;
      if p_kind = 'document_types' then
        insert into public.document_types values (v_tenant, v_pos, r->>'code', r->>'name',
          coalesce((r->>'document_category_id')::int,0), coalesce((r->>'stock_direction')::int,0))
        on conflict (tenant_id, pos_id) do update set code=excluded.code, name=excluded.name,
          document_category_id=excluded.document_category_id, stock_direction=excluded.stock_direction;
      elsif p_kind = 'payment_types' then
        insert into public.payment_types values (v_tenant, v_pos, r->>'name', coalesce((r->>'mark_as_paid')::boolean,false))
        on conflict (tenant_id, pos_id) do update set name=excluded.name, mark_as_paid=excluded.mark_as_paid;
      elsif p_kind = 'taxes' then
        insert into public.taxes values (v_tenant, v_pos, r->>'code', r->>'name',
          coalesce((r->>'rate')::numeric,0), coalesce((r->>'is_fixed')::boolean,false),
          coalesce((r->>'is_enabled')::boolean,true))
        on conflict (tenant_id, pos_id) do update set code=excluded.code, name=excluded.name,
          rate=excluded.rate, is_fixed=excluded.is_fixed, is_enabled=excluded.is_enabled;
      elsif p_kind = 'product_groups' then
        insert into public.product_groups values (v_tenant, v_pos, nullif(r->>'parent_pos_id','')::bigint, r->>'name')
        on conflict (tenant_id, pos_id) do update set parent_pos_id=excluded.parent_pos_id, name=excluded.name;
      elsif p_kind = 'cash_registers' then
        insert into public.cash_registers values (v_tenant, v_pos, r->>'name')
        on conflict (tenant_id, pos_id) do update set name=excluded.name;
      elsif p_kind = 'warehouses' then
        insert into public.warehouses values (v_tenant, v_pos, r->>'name')
        on conflict (tenant_id, pos_id) do update set name=excluded.name;
      elsif p_kind = 'customers' then
        insert into public.customers (tenant_id,pos_id,code,name,tax_number,email,phone_number,is_customer,is_supplier,is_enabled)
        values (v_tenant, v_pos, r->>'code', r->>'name', r->>'tax_number', r->>'email', r->>'phone_number',
          coalesce((r->>'is_customer')::boolean,true), coalesce((r->>'is_supplier')::boolean,true),
          coalesce((r->>'is_enabled')::boolean,true))
        on conflict (tenant_id, pos_id) do update set code=excluded.code, name=excluded.name,
          tax_number=excluded.tax_number, email=excluded.email, phone_number=excluded.phone_number,
          is_customer=excluded.is_customer, is_supplier=excluded.is_supplier,
          is_enabled=excluded.is_enabled, updated_at=now();
      elsif p_kind = 'products' then
        insert into public.products (tenant_id,pos_id,code,name,plu,price,cost,last_purchase_price,markup,
          measurement_unit_name,product_group_pos_id,is_enabled,is_service,taxes_snapshot)
        values (v_tenant, v_pos, r->>'code', r->>'name', nullif(r->>'plu','')::bigint,
          coalesce((r->>'price')::numeric,0), coalesce((r->>'cost')::numeric,0),
          coalesce((r->>'last_purchase_price')::numeric,0), coalesce((r->>'markup')::numeric,0),
          r->>'measurement_unit_name', nullif(r->>'product_group_pos_id','')::bigint,
          coalesce((r->>'is_enabled')::boolean,true), coalesce((r->>'is_service')::boolean,false),
          coalesce(r->'taxes_snapshot','[]'::jsonb))
        on conflict (tenant_id, pos_id) do update set code=excluded.code, name=excluded.name, plu=excluded.plu,
          price=excluded.price, cost=excluded.cost, last_purchase_price=excluded.last_purchase_price,
          markup=excluded.markup, measurement_unit_name=excluded.measurement_unit_name,
          product_group_pos_id=excluded.product_group_pos_id, is_enabled=excluded.is_enabled,
          is_service=excluded.is_service, taxes_snapshot=excluded.taxes_snapshot, updated_at=now();
      elsif p_kind = 'stock_levels' then
        insert into public.stock_levels values (v_tenant, (r->>'product_pos_id')::bigint,
          nullif(r->>'warehouse_pos_id','')::bigint, coalesce((r->>'quantity')::numeric,0), now())
        on conflict (tenant_id, product_pos_id, warehouse_pos_id) do update set
          quantity=excluded.quantity, updated_at=now();
        v_stock_updated := v_stock_updated + 1;
      elsif p_kind = 'stock_controls' then
        insert into public.stock_controls values (v_tenant, (r->>'product_pos_id')::bigint,
          nullif(r->>'supplier_customer_pos_id','')::bigint,
          coalesce((r->>'preferred_quantity')::numeric,0),
          coalesce((r->>'low_stock_warning_quantity')::numeric,0),
          coalesce((r->>'reorder_point')::numeric,0),
          coalesce((r->>'is_low_stock_warning_enabled')::boolean,false))
        on conflict (tenant_id, product_pos_id) do update set
          supplier_customer_pos_id=excluded.supplier_customer_pos_id,
          preferred_quantity=excluded.preferred_quantity,
          low_stock_warning_quantity=excluded.low_stock_warning_quantity,
          reorder_point=excluded.reorder_point,
          is_low_stock_warning_enabled=excluded.is_low_stock_warning_enabled;
      else
        raise exception 'unknown dimension kind %', p_kind;
      end if;
      v_applied := v_applied + 1;
    exception when others then
      v_errors := v_errors || jsonb_build_object('pos_id', r->>'pos_id', 'error', SQLERRM);
    end;
  end loop;
  return jsonb_build_object('applied', true, 'count', v_applied, 'errors', v_errors);
end $$;

create or replace function public.push_documents(p_batch uuid, p_device uuid, p_docs jsonb)
returns jsonb language plpgsql security definer set search_path = public, private
as $$
declare
  v_tenant uuid := private.current_tenant_id();
  d jsonb; it jsonb; tx jsonb; pay jsonb; ex jsonb;
  v_doc_id uuid; v_item_id uuid; v_errors jsonb := '[]'::jsonb; v_applied int := 0;
  v_payment_ids bigint[];
begin
  if v_tenant is null then raise exception 'no tenant for current user'; end if;
  if not private.begin_batch(p_batch, p_device, 'documents', jsonb_array_length(p_docs)) then
    return jsonb_build_object('applied', false, 'duplicate', true, 'count', 0, 'errors', v_errors);
  end if;
  for d in select value from jsonb_array_elements(p_docs) loop
    begin
      insert into public.documents (
        tenant_id, pos_document_id, number, document_type_pos_id, date, date_created, date_updated,
        due_date, stock_date, user_pos_id, customer_pos_id, warehouse_pos_id, cash_register_pos_id,
        order_number, reference_document_number, total, discount, discount_type, discount_apply_rule,
        paid_status, service_type, note, internal_note, is_auto_created, is_imported, is_copy,
        source_device_id, synced_at)
      values (
        v_tenant, (d->>'pos_document_id')::bigint, d->>'number', (d->>'document_type_pos_id')::bigint,
        (d->>'date')::date, nullif(d->>'date_created','')::timestamptz, nullif(d->>'date_updated','')::timestamptz,
        nullif(d->>'due_date','')::date, nullif(d->>'stock_date','')::timestamptz,
        nullif(d->>'user_pos_id','')::bigint, nullif(d->>'customer_pos_id','')::bigint,
        nullif(d->>'warehouse_pos_id','')::bigint, nullif(d->>'cash_register_pos_id','')::bigint,
        d->>'order_number', d->>'reference_document_number',
        coalesce((d->>'total')::numeric,0), coalesce((d->>'discount')::numeric,0),
        coalesce((d->>'discount_type')::int,0), coalesce((d->>'discount_apply_rule')::int,0),
        coalesce((d->>'paid_status')::int,0), coalesce((d->>'service_type')::int,0),
        d->>'note', d->>'internal_note',
        coalesce((d->>'is_auto_created')::boolean,false), coalesce((d->>'is_imported')::boolean,false),
        coalesce((d->>'is_copy')::boolean,false), p_device, now())
      on conflict (tenant_id, pos_document_id) do update set
        number=excluded.number, document_type_pos_id=excluded.document_type_pos_id, date=excluded.date,
        date_created=excluded.date_created, date_updated=excluded.date_updated, due_date=excluded.due_date,
        stock_date=excluded.stock_date, user_pos_id=excluded.user_pos_id, customer_pos_id=excluded.customer_pos_id,
        warehouse_pos_id=excluded.warehouse_pos_id, cash_register_pos_id=excluded.cash_register_pos_id,
        order_number=excluded.order_number, reference_document_number=excluded.reference_document_number,
        total=excluded.total, discount=excluded.discount, discount_type=excluded.discount_type,
        discount_apply_rule=excluded.discount_apply_rule, paid_status=excluded.paid_status,
        service_type=excluded.service_type, note=excluded.note, internal_note=excluded.internal_note,
        is_auto_created=excluded.is_auto_created, is_imported=excluded.is_imported, is_copy=excluded.is_copy,
        source_device_id=excluded.source_device_id, synced_at=excluded.synced_at
      where excluded.date_updated is null or public.documents.date_updated is null
            or excluded.date_updated >= public.documents.date_updated
      returning id into v_doc_id;

      if v_doc_id is null then
        select id into v_doc_id from public.documents
         where tenant_id = v_tenant and pos_document_id = (d->>'pos_document_id')::bigint;
        v_errors := v_errors || jsonb_build_object('pos_document_id', d->>'pos_document_id', 'error', 'stale document version skipped');
        continue;
      end if;

      delete from public.document_items di where di.document_uuid = v_doc_id;
      for it in select value from jsonb_array_elements(coalesce(d->'items', '[]'::jsonb)) loop
        insert into public.document_items (
          tenant_id, document_uuid, pos_item_id, product_pos_id, quantity, expected_quantity,
          discount, discount_type, discount_apply_rule, price_before_tax, price_before_tax_after_discount,
          price, price_after_discount, total, product_cost, total_after_document_discount)
        values (
          v_tenant, v_doc_id, (it->>'pos_item_id')::bigint, (it->>'product_pos_id')::bigint,
          coalesce((it->>'quantity')::numeric,0), coalesce((it->>'expected_quantity')::numeric,0),
          coalesce((it->>'discount')::numeric,0), coalesce((it->>'discount_type')::int,0),
          coalesce((it->>'discount_apply_rule')::int,0),
          coalesce((it->>'price_before_tax')::numeric,0),
          coalesce((it->>'price_before_tax_after_discount')::numeric,0),
          coalesce((it->>'price')::numeric,0), coalesce((it->>'price_after_discount')::numeric,0),
          coalesce((it->>'total')::numeric,0), coalesce((it->>'product_cost')::numeric,0),
          coalesce((it->>'total_after_document_discount')::numeric,0))
        on conflict (tenant_id, pos_item_id) do update set
          document_uuid=excluded.document_uuid, product_pos_id=excluded.product_pos_id,
          quantity=excluded.quantity, expected_quantity=excluded.expected_quantity,
          discount=excluded.discount, discount_type=excluded.discount_type,
          discount_apply_rule=excluded.discount_apply_rule, price_before_tax=excluded.price_before_tax,
          price_before_tax_after_discount=excluded.price_before_tax_after_discount, price=excluded.price,
          price_after_discount=excluded.price_after_discount, total=excluded.total,
          product_cost=excluded.product_cost,
          total_after_document_discount=excluded.total_after_document_discount
        returning id into v_item_id;
        for tx in select value from jsonb_array_elements(coalesce(it->'taxes', '[]'::jsonb)) loop
          insert into public.document_item_taxes values (v_tenant, v_item_id, (tx->>'tax_pos_id')::bigint,
            coalesce((tx->>'amount')::numeric,0))
          on conflict (document_item_uuid, tax_pos_id) do update set amount=excluded.amount;
        end loop;
        for ex in select value from jsonb_array_elements(coalesce(it->'expirations', '[]'::jsonb)) loop
          insert into public.document_item_expirations values (v_tenant, v_item_id, (ex->>'expiration_date')::date)
          on conflict do nothing;
        end loop;
      end loop;

      v_payment_ids := array[]::bigint[];
      for pay in select value from jsonb_array_elements(coalesce(d->'payments', '[]'::jsonb)) loop
        v_payment_ids := v_payment_ids || (pay->>'pos_payment_id')::bigint;
        insert into public.document_payments (
          tenant_id, document_uuid, pos_payment_id, payment_type_pos_id, user_pos_id, amount, date, date_created)
        values (v_tenant, v_doc_id, (pay->>'pos_payment_id')::bigint,
          nullif(pay->>'payment_type_pos_id','')::bigint, nullif(pay->>'user_pos_id','')::bigint,
          coalesce((pay->>'amount')::numeric,0), nullif(pay->>'date','')::date,
          nullif(pay->>'date_created','')::timestamptz)
        on conflict (tenant_id, pos_payment_id) do update set
          document_uuid=excluded.document_uuid, payment_type_pos_id=excluded.payment_type_pos_id,
          user_pos_id=excluded.user_pos_id, amount=excluded.amount, date=excluded.date,
          date_created=excluded.date_created;
      end loop;
      delete from public.document_payments dp
       where dp.document_uuid = v_doc_id and not (dp.pos_payment_id = any(v_payment_ids));

      v_applied := v_applied + 1;
    exception when others then
      v_errors := v_errors || jsonb_build_object('pos_document_id', d->>'pos_document_id', 'error', SQLERRM);
    end;
  end loop;
  return jsonb_build_object('applied', true, 'count', v_applied, 'errors', v_errors);
end $$;

create or replace function public.push_starting_cash(p_batch uuid, p_device uuid, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, private
as $$
declare v_tenant uuid := private.current_tenant_id(); r jsonb; v_applied int := 0; v_errors jsonb := '[]'::jsonb;
begin
  if v_tenant is null then raise exception 'no tenant for current user'; end if;
  if not private.begin_batch(p_batch, p_device, 'starting_cash', jsonb_array_length(p_rows)) then
    return jsonb_build_object('applied', false, 'duplicate', true, 'count', 0, 'errors', v_errors);
  end if;
  for r in select value from jsonb_array_elements(p_rows) loop
    begin
      insert into public.starting_cash_records values (v_tenant, (r->>'pos_id')::bigint,
        nullif(r->>'user_pos_id','')::bigint, nullif(r->>'cash_register_pos_id','')::bigint,
        coalesce((r->>'amount')::numeric,0), r->>'description',
        coalesce((r->>'starting_cash_type')::int,0), nullif(r->>'z_report_number','')::int,
        nullif(r->>'date_created','')::timestamptz)
      on conflict (tenant_id, pos_id) do update set user_pos_id=excluded.user_pos_id,
        cash_register_pos_id=excluded.cash_register_pos_id, amount=excluded.amount,
        description=excluded.description, starting_cash_type=excluded.starting_cash_type,
        z_report_number=excluded.z_report_number, date_created=excluded.date_created;
      v_applied := v_applied + 1;
    exception when others then
      v_errors := v_errors || jsonb_build_object('pos_id', r->>'pos_id', 'error', SQLERRM);
    end;
  end loop;
  return jsonb_build_object('applied', true, 'count', v_applied, 'errors', v_errors);
end $$;

create or replace function public.push_pos_voids(p_batch uuid, p_device uuid, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, private
as $$
declare v_tenant uuid := private.current_tenant_id(); r jsonb; v_applied int := 0; v_errors jsonb := '[]'::jsonb;
begin
  if v_tenant is null then raise exception 'no tenant for current user'; end if;
  if not private.begin_batch(p_batch, p_device, 'pos_voids', jsonb_array_length(p_rows)) then
    return jsonb_build_object('applied', false, 'duplicate', true, 'count', 0, 'errors', v_errors);
  end if;
  for r in select value from jsonb_array_elements(p_rows) loop
    begin
      insert into public.pos_voids values (v_tenant, (r->>'pos_id')::bigint,
        nullif(r->>'product_pos_id','')::bigint, nullif(r->>'user_pos_id','')::bigint,
        nullif(r->>'voided_by_pos_id','')::bigint, r->>'voided_by_name', r->>'user_name',
        r->>'product_name', r->>'order_number', nullif(r->>'round_number','')::int,
        coalesce((r->>'quantity')::numeric,0), coalesce((r->>'price')::numeric,0),
        coalesce((r->>'discount')::numeric,0), coalesce((r->>'discount_type')::int,0),
        coalesce((r->>'is_confirmed')::boolean,false), r->>'reason',
        nullif(r->>'date_created','')::timestamptz, nullif(r->>'date_voided','')::timestamptz,
        coalesce((r->>'total')::numeric,0))
      on conflict (tenant_id, pos_id) do update set product_pos_id=excluded.product_pos_id,
        user_pos_id=excluded.user_pos_id, voided_by_pos_id=excluded.voided_by_pos_id,
        voided_by_name=excluded.voided_by_name, user_name=excluded.user_name,
        product_name=excluded.product_name, order_number=excluded.order_number,
        round_number=excluded.round_number, quantity=excluded.quantity, price=excluded.price,
        discount=excluded.discount, discount_type=excluded.discount_type,
        is_confirmed=excluded.is_confirmed, reason=excluded.reason,
        date_created=excluded.date_created, date_voided=excluded.date_voided, total=excluded.total;
      v_applied := v_applied + 1;
    exception when others then
      v_errors := v_errors || jsonb_build_object('pos_id', r->>'pos_id', 'error', SQLERRM);
    end;
  end loop;
  return jsonb_build_object('applied', true, 'count', v_applied, 'errors', v_errors);
end $$;

revoke all on function public.register_device(uuid, text, text) from public, anon;
revoke all on function public.push_company(uuid, uuid, int, boolean, jsonb) from public, anon;
revoke all on function public.update_company_web(jsonb) from public, anon;
revoke all on function public.push_employees(uuid, uuid, jsonb) from public, anon;
revoke all on function public.create_web_employee(text, text, text, int, boolean, text) from public, anon;
revoke all on function public.update_web_employee(uuid, text, text, text, int, boolean, text) from public, anon;
revoke all on function public.pull_employee_pin_hashes() from public, anon;
revoke all on function public.push_security_levels(uuid, uuid, jsonb) from public, anon;
revoke all on function public.push_dimensions(uuid, uuid, text, jsonb) from public, anon;
revoke all on function public.push_documents(uuid, uuid, jsonb) from public, anon;
revoke all on function public.push_starting_cash(uuid, uuid, jsonb) from public, anon;
revoke all on function public.push_pos_voids(uuid, uuid, jsonb) from public, anon;
grant execute on function public.register_device(uuid, text, text) to authenticated;
grant execute on function public.push_company(uuid, uuid, int, boolean, jsonb) to authenticated;
grant execute on function public.update_company_web(jsonb) to authenticated;
grant execute on function public.push_employees(uuid, uuid, jsonb) to authenticated;
grant execute on function public.create_web_employee(text, text, text, int, boolean, text) to authenticated;
grant execute on function public.update_web_employee(uuid, text, text, text, int, boolean, text) to authenticated;
grant execute on function public.pull_employee_pin_hashes() to authenticated;
grant execute on function public.push_security_levels(uuid, uuid, jsonb) to authenticated;
grant execute on function public.push_dimensions(uuid, uuid, text, jsonb) to authenticated;
grant execute on function public.push_documents(uuid, uuid, jsonb) to authenticated;
grant execute on function public.push_starting_cash(uuid, uuid, jsonb) to authenticated;
grant execute on function public.push_pos_voids(uuid, uuid, jsonb) to authenticated;
