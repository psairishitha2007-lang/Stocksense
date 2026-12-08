create or replace function public.save_my_sales_order(
  p_business_category text,
  p_order jsonb,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
<<sales_order_body>>
declare
  current_owner uuid := auth.uid();
  order_id text;
  customer_id text;
  customer_name text;
  order_date date;
  order_status text;
  currency_code text;
  request_payload jsonb;
  previous_request jsonb;
  previous_response jsonb;
  inserted_key text;
  existing_order public.sales_orders%rowtype;
  item_id text;
  item_row public.inventory_items%rowtype;
  old_quantity numeric(20, 6);
  new_quantity numeric(20, 6);
  stock_delta numeric(20, 6);
  reserved_quantity numeric(20, 6);
  next_balance numeric(20, 6);
  returned_quantity numeric(20, 6);
  movement_id uuid;
  order_exists boolean := false;
  result_payload jsonb;
begin
  if current_owner is null then
    raise exception 'Authentication is required';
  end if;
  if p_business_category is null or p_business_category not in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  ) or jsonb_typeof(p_order) is distinct from 'object'
    or p_idempotency_key is null or length(btrim(p_idempotency_key)) = 0
  then
    raise exception 'Sales order request is invalid';
  end if;

  order_id := nullif(btrim(p_order->>'id'), '');
  customer_id := nullif(btrim(p_order->>'customerId'), '');
  customer_name := nullif(btrim(p_order->>'customer'), '');
  order_status := p_order->>'status';
  currency_code := p_order->>'currencyCode';
  if order_id is null or customer_name is null
    or order_status is null or order_status not in ('Pending', 'Confirmed', 'Completed', 'Cancelled')
    or currency_code is null or currency_code !~ '^[A-Z]{3}$'
    or jsonb_typeof(p_order->'lines') is distinct from 'array'
    or jsonb_array_length(p_order->'lines') = 0
  then
    raise exception 'Sales order is invalid';
  end if;

  begin
    order_date := (p_order->>'orderDate')::date;
  exception when others then
    raise exception 'Sales order date is invalid';
  end;
  if order_date is null then
    raise exception 'Sales order date is invalid';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_order->'lines') as line
    where jsonb_typeof(line) is distinct from 'object'
      or jsonb_typeof(line->'itemId') is distinct from 'string'
      or nullif(btrim(line->>'itemId'), '') is null
      or jsonb_typeof(line->'quantity') is distinct from 'number'
      or jsonb_typeof(line->'unitPrice') is distinct from 'number'
      or (line->>'quantity')::numeric <= 0
      or (line->>'unitPrice')::numeric < 0
  ) or (
    select count(*) <> count(distinct line->>'itemId')
    from jsonb_array_elements(p_order->'lines') as line
  ) then
    raise exception 'Sales order lines are invalid or contain duplicate items';
  end if;

  request_payload := jsonb_build_object(
    'business_category', p_business_category,
    'order', p_order
  );
  insert into public.idempotency_records (
    owner_id, idempotency_key, operation, request_payload
  )
  values (current_owner, p_idempotency_key, 'save_sales_order', request_payload)
  on conflict (owner_id, idempotency_key) do nothing
  returning idempotency_key into inserted_key;

  if inserted_key is null then
    select ir.request_payload, ir.response_payload
    into previous_request, previous_response
    from public.idempotency_records as ir
    where ir.owner_id = current_owner
      and ir.idempotency_key = p_idempotency_key
    for update;
    if previous_request is distinct from request_payload then
      raise exception 'Idempotency key was already used for a different request';
    end if;
    if previous_response is null then
      raise exception 'The same operation is already being processed';
    end if;
    return previous_response;
  end if;

  if customer_id is not null and not exists (
    select 1 from public.customers
    where owner_id = current_owner
      and business_category = p_business_category
      and id = customer_id
      and archived_at is null
  ) then
    raise exception 'Customer was not found in this workspace';
  end if;

  select *
  into existing_order
  from public.sales_orders
  where owner_id = current_owner
    and business_category = p_business_category
    and id = order_id
  for update;
  order_exists := found;

  perform item.id
  from public.inventory_items as item
  join (
    select line->>'itemId' as item_id
    from jsonb_array_elements(p_order->'lines') as line
    union
    select line.item_id
    from public.sales_order_lines as line
    where order_exists
      and line.owner_id = current_owner
      and line.business_category = p_business_category
      and line.order_id = sales_order_body.order_id
  ) as affected on affected.item_id = item.id
  where item.owner_id = current_owner
    and item.business_category = p_business_category
  order by item.id
  for update of item;

  if exists (
    select 1
    from jsonb_array_elements(p_order->'lines') as line
    left join public.inventory_items as item
      on item.owner_id = current_owner
      and item.business_category = p_business_category
      and item.id = line->>'itemId'
      and item.archived_at is null
    where item.id is null
      or item.item_type not in ('Finished Product', 'Resale Product')
  ) then
    raise exception 'A sales order item is missing, archived, or not sellable';
  end if;

  if order_exists and exists (
    select 1
    from public.sales_returns as returned
    join public.sales_return_lines as returned_line
      on returned_line.owner_id = returned.owner_id
      and returned_line.business_category = returned.business_category
      and returned_line.return_id = returned.id
    where returned.owner_id = current_owner
      and returned.business_category = p_business_category
      and returned.order_id = sales_order_body.order_id
      and existing_order.status = 'Completed'
      and (
        order_status <> 'Completed'
        or coalesce((
          select (line->>'quantity')::numeric
          from jsonb_array_elements(p_order->'lines') as line
          where line->>'itemId' = returned_line.item_id
        ), 0) <> coalesce((
          select old_line.quantity
          from public.sales_order_lines as old_line
          where old_line.owner_id = current_owner
            and old_line.business_category = p_business_category
            and old_line.order_id = sales_order_body.order_id
            and old_line.item_id = returned_line.item_id
        ), 0)
      )
  ) then
    raise exception 'A completed order with returns cannot change status or returned item quantities';
  end if;

  for item_id in
    select affected_id
    from (
      select line->>'itemId' as affected_id
      from jsonb_array_elements(p_order->'lines') as line
      union
      select line.item_id
      from public.sales_order_lines as line
      where order_exists
        and line.owner_id = current_owner
        and line.business_category = p_business_category
        and line.order_id = sales_order_body.order_id
    ) as affected
    order by affected_id
  loop
    select coalesce(sum(line.quantity), 0)
    into old_quantity
    from public.sales_order_lines as line
    where order_exists
      and line.owner_id = current_owner
      and line.business_category = p_business_category
      and line.order_id = sales_order_body.order_id
      and line.item_id = sales_order_body.item_id;

    select coalesce((line->>'quantity')::numeric, 0)
    into new_quantity
    from jsonb_array_elements(p_order->'lines') as line
    where line->>'itemId' = item_id;
    new_quantity := coalesce(new_quantity, 0);

    stock_delta :=
      case when order_exists and existing_order.status = 'Completed' then old_quantity else 0 end
      - case when order_status = 'Completed' then new_quantity else 0 end;

    if stock_delta <> 0 then
      select *
      into item_row
      from public.inventory_items
      where owner_id = current_owner
        and business_category = p_business_category
        and id = item_id
      for update;

      select coalesce(sum(reservation.quantity), 0)
      into reserved_quantity
      from public.inventory_reservations as reservation
      where reservation.owner_id = current_owner
        and reservation.business_category = p_business_category
        and reservation.item_id = sales_order_body.item_id;

      next_balance := item_row.quantity + stock_delta;
      if next_balance < greatest(reserved_quantity, 0) then
        raise exception 'Insufficient unreserved stock for %; % must remain available',
          item_row.name, greatest(reserved_quantity, 0);
      end if;

      update public.inventory_items
      set quantity = next_balance,
          item_data = jsonb_set(
            public.apply_my_item_location_delta(item_data, stock_delta),
            '{quantity}',
            to_jsonb(next_balance),
            true
          ),
          updated_at = now()
      where owner_id = current_owner
        and business_category = p_business_category
        and id = item_id;

      insert into public.inventory_movements (
        owner_id, business_category, item_id, movement_date, movement_type, delta, reason,
        balance_after, item_name_snapshot, sku_snapshot, unit_snapshot, currency_code, movement_data
      )
      values (
        current_owner,
        p_business_category,
        item_id,
        order_date,
        case when stock_delta > 0 then 'Sales cancellation reversal' else 'Sales fulfillment' end,
        stock_delta,
        case when stock_delta > 0 then 'Stock restored for ' || order_id else 'Fulfillment for ' || order_id end,
        next_balance,
        item_row.name,
        item_row.sku,
        item_row.unit,
        currency_code,
        jsonb_build_object('order_id', order_id)
      )
      returning id into movement_id;
    end if;
  end loop;

  insert into public.sales_orders (
    owner_id, business_category, id, customer_id, customer_name, order_date, status,
    currency_code, source, order_data, updated_at
  )
  values (
    current_owner, p_business_category, order_id, customer_id, customer_name, order_date,
    order_status, currency_code, nullif(p_order->>'source', ''), p_order, now()
  )
  on conflict (owner_id, business_category, id) do update
  set customer_id = excluded.customer_id,
      customer_name = excluded.customer_name,
      order_date = excluded.order_date,
      status = excluded.status,
      currency_code = excluded.currency_code,
      source = excluded.source,
      order_data = excluded.order_data,
      updated_at = now();

  delete from public.sales_order_lines as old_line
  where old_line.owner_id = current_owner
    and old_line.business_category = p_business_category
    and old_line.order_id = sales_order_body.order_id;

  insert into public.sales_order_lines (
    owner_id, business_category, order_id, item_id, quantity, unit_price,
    item_name_snapshot, sku_snapshot, unit_snapshot
  )
  select
    current_owner,
    p_business_category,
    order_id,
    line->>'itemId',
    (line->>'quantity')::numeric,
    (line->>'unitPrice')::numeric,
    item.name,
    item.sku,
    item.unit
  from jsonb_array_elements(p_order->'lines') as line
  join public.inventory_items as item
    on item.owner_id = current_owner
    and item.business_category = p_business_category
    and item.id = line->>'itemId';

  insert into public.activity_events (
    owner_id, business_category, event_category, action, description, entity_type, entity_id, metadata
  )
  values (
    current_owner,
    p_business_category,
    'sales',
    case when order_exists then 'sales-order-updated' else 'sales-order-created' end,
    case when order_exists then 'Updated sales order ' else 'Created sales order ' end || order_id,
    'sales_order',
    order_id,
    jsonb_build_object('status', order_status)
  );

  result_payload := jsonb_build_object('id', order_id, 'status', order_status);
  update public.idempotency_records
  set response_payload = result_payload
  where owner_id = current_owner and idempotency_key = p_idempotency_key;

  return result_payload;
end;
$$;

create or replace function public.record_my_sales_return(
  p_business_category text,
  p_return jsonb,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
<<sales_return_body>>
declare
  current_owner uuid := auth.uid();
  return_id text;
  order_id text;
  return_date date;
  request_payload jsonb;
  previous_request jsonb;
  previous_response jsonb;
  inserted_key text;
  order_row public.sales_orders%rowtype;
  line jsonb;
  item_id text;
  requested_quantity numeric(20, 6);
  already_returned numeric(20, 6);
  sold_quantity numeric(20, 6);
  unit_price numeric(20, 6);
  item_row public.inventory_items%rowtype;
  next_balance numeric(20, 6);
  movement_id uuid;
  result_payload jsonb;
begin
  if current_owner is null then
    raise exception 'Authentication is required';
  end if;
  if p_business_category is null or p_business_category not in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  ) or jsonb_typeof(p_return) is distinct from 'object'
    or p_idempotency_key is null or length(btrim(p_idempotency_key)) = 0
  then
    raise exception 'Sales return request is invalid';
  end if;

  order_id := nullif(btrim(p_return->>'orderId'), '');
  return_id := coalesce(nullif(btrim(p_return->>'id'), ''), 'SR-' || gen_random_uuid()::text);
  if order_id is null or jsonb_typeof(p_return->'lines') is distinct from 'array'
    or jsonb_array_length(p_return->'lines') = 0
  then
    raise exception 'Sales return is invalid';
  end if;

  begin
    return_date := (p_return->>'date')::date;
  exception when others then
    raise exception 'Sales return date is invalid';
  end;

  if exists (
    select 1
    from jsonb_array_elements(p_return->'lines') as entries(value)
    where jsonb_typeof(entries.value) is distinct from 'object'
      or jsonb_typeof(entries.value->'itemId') is distinct from 'string'
      or nullif(btrim(entries.value->>'itemId'), '') is null
      or jsonb_typeof(entries.value->'quantity') is distinct from 'number'
      or (entries.value->>'quantity')::numeric <= 0
  ) or (
    select count(*) <> count(distinct entries.value->>'itemId')
    from jsonb_array_elements(p_return->'lines') as entries(value)
  ) then
    raise exception 'Sales return lines are invalid or contain duplicate items';
  end if;

  request_payload := jsonb_build_object(
    'business_category', p_business_category,
    'return', p_return,
    'generated_return_id', return_id
  );
  insert into public.idempotency_records (
    owner_id, idempotency_key, operation, request_payload
  )
  values (current_owner, p_idempotency_key, 'record_sales_return', request_payload)
  on conflict (owner_id, idempotency_key) do nothing
  returning idempotency_key into inserted_key;

  if inserted_key is null then
    select ir.request_payload, ir.response_payload
    into previous_request, previous_response
    from public.idempotency_records as ir
    where ir.owner_id = current_owner
      and ir.idempotency_key = p_idempotency_key
    for update;
    if previous_request->'business_category' is distinct from request_payload->'business_category'
      or previous_request->'return' is distinct from request_payload->'return'
    then
      raise exception 'Idempotency key was already used for a different request';
    end if;
    if previous_response is null then
      raise exception 'The same operation is already being processed';
    end if;
    return previous_response;
  end if;

  select *
  into order_row
  from public.sales_orders
  where owner_id = current_owner
    and business_category = p_business_category
    and id = order_id
  for update;
  if not found or order_row.status <> 'Completed' then
    raise exception 'Sales returns require a completed order';
  end if;

  perform item.id
  from public.inventory_items as item
  join (
    select entries.value->>'itemId' as item_id
    from jsonb_array_elements(p_return->'lines') as entries(value)
  ) as requested on requested.item_id = item.id
  where item.owner_id = current_owner
    and item.business_category = p_business_category
  order by item.id
  for update of item;

  insert into public.sales_returns (
    owner_id, business_category, id, order_id, return_date, notes, return_data
  )
  values (
    current_owner, p_business_category, return_id, order_id, return_date,
    coalesce(p_return->>'notes', ''), p_return
  );

  for line in
    select value from jsonb_array_elements(p_return->'lines') as entries(value)
    order by value->>'itemId'
  loop
    item_id := line->>'itemId';
    requested_quantity := (line->>'quantity')::numeric;

    select coalesce(sum(sold.quantity), 0), coalesce(max(sold.unit_price), 0)
    into sold_quantity, unit_price
    from public.sales_order_lines as sold
    where sold.owner_id = current_owner
      and sold.business_category = p_business_category
      and sold.order_id = sales_return_body.order_id
      and sold.item_id = sales_return_body.item_id;

    select coalesce(sum(returned_line.quantity), 0)
    into already_returned
    from public.sales_returns as returned
    join public.sales_return_lines as returned_line
      on returned_line.owner_id = returned.owner_id
      and returned_line.business_category = returned.business_category
      and returned_line.return_id = returned.id
    where returned.owner_id = current_owner
      and returned.business_category = p_business_category
      and returned.order_id = sales_return_body.order_id
      and returned_line.item_id = sales_return_body.item_id;

    if sold_quantity <= 0 or requested_quantity > sold_quantity - already_returned then
      raise exception 'Return quantity exceeds the remaining quantity sold for item %', item_id;
    end if;

    select *
    into item_row
    from public.inventory_items
    where owner_id = current_owner
      and business_category = p_business_category
      and id = item_id
      and archived_at is null
    for update;
    if not found then
      raise exception 'Returned inventory item % was not found', item_id;
    end if;

    next_balance := item_row.quantity + requested_quantity;
    update public.inventory_items
    set quantity = next_balance,
        item_data = jsonb_set(
          public.apply_my_item_location_delta(item_data, requested_quantity),
          '{quantity}',
          to_jsonb(next_balance),
          true
        ),
        updated_at = now()
    where owner_id = current_owner
      and business_category = p_business_category
      and id = item_id;

    insert into public.sales_return_lines (
      owner_id, business_category, return_id, item_id, quantity, unit_price
    )
    values (current_owner, p_business_category, return_id, item_id, requested_quantity, unit_price);

    insert into public.inventory_movements (
      owner_id, business_category, item_id, movement_date, movement_type, delta, reason,
      balance_after, item_name_snapshot, sku_snapshot, unit_snapshot, currency_code, movement_data
    )
    values (
      current_owner,
      p_business_category,
      item_id,
      return_date,
      'Sales return',
      requested_quantity,
      'Return for ' || order_id,
      next_balance,
      item_row.name,
      item_row.sku,
      item_row.unit,
      order_row.currency_code,
      jsonb_build_object('return_id', return_id, 'order_id', order_id)
    )
    returning id into movement_id;
  end loop;

  insert into public.activity_events (
    owner_id, business_category, event_category, action, description, entity_type, entity_id, metadata
  )
  values (
    current_owner,
    p_business_category,
    'sales',
    'sales-return-recorded',
    'Recorded return ' || return_id || ' for ' || order_id,
    'sales_return',
    return_id,
    jsonb_build_object('order_id', order_id)
  );

  result_payload := jsonb_build_object('id', return_id, 'orderId', order_id, 'date', return_date);
  update public.idempotency_records
  set response_payload = result_payload
  where owner_id = current_owner and idempotency_key = p_idempotency_key;

  return result_payload;
end;
$$;

revoke all on function public.save_my_sales_order(text, jsonb, text) from public, anon;
grant execute on function public.save_my_sales_order(text, jsonb, text) to authenticated;

revoke all on function public.record_my_sales_return(text, jsonb, text) from public, anon;
grant execute on function public.record_my_sales_return(text, jsonb, text) to authenticated;
