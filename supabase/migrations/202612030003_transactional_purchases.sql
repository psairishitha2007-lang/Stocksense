create or replace function public.save_my_purchase_order(
  p_business_category text,
  p_order jsonb,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
<<purchase_order_body>>
declare
  current_owner uuid := auth.uid();
  order_id text;
  supplier_id text;
  order_date date;
  expected_date date;
  requested_status text;
  saved_status text;
  currency_code text;
  request_payload jsonb;
  previous_request jsonb;
  previous_response jsonb;
  inserted_key text;
  existing_order public.purchase_orders%rowtype;
  order_exists boolean := false;
  item_id text;
  item_row public.inventory_items%rowtype;
  old_received numeric(20, 6);
  new_received numeric(20, 6);
  stock_delta numeric(20, 6);
  reserved_quantity numeric(20, 6);
  next_balance numeric(20, 6);
  movement_id uuid;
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
    raise exception 'Purchase order request is invalid';
  end if;

  order_id := nullif(btrim(p_order->>'id'), '');
  supplier_id := nullif(btrim(p_order->>'supplierId'), '');
  requested_status := p_order->>'status';
  currency_code := p_order->>'currencyCode';
  if order_id is null or supplier_id is null
    or requested_status is null
    or requested_status not in ('Draft', 'Ordered', 'Partially Received', 'Received', 'Cancelled')
    or currency_code is null or currency_code !~ '^[A-Z]{3}$'
    or jsonb_typeof(p_order->'lines') is distinct from 'array'
    or jsonb_array_length(p_order->'lines') = 0
  then
    raise exception 'Purchase order is invalid';
  end if;

  begin
    order_date := (p_order->>'orderDate')::date;
    expected_date := nullif(p_order->>'expectedDate', '')::date;
  exception when others then
    raise exception 'Purchase order date is invalid';
  end;
  if order_date is null or (expected_date is not null and expected_date < order_date) then
    raise exception 'Purchase order dates are invalid';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_order->'lines') as line
    where jsonb_typeof(line) is distinct from 'object'
      or jsonb_typeof(line->'itemId') is distinct from 'string'
      or nullif(btrim(line->>'itemId'), '') is null
      or jsonb_typeof(line->'unit') is distinct from 'string'
      or jsonb_typeof(line->'quantity') is distinct from 'number'
      or jsonb_typeof(line->'unitCost') is distinct from 'number'
      or (line->>'quantity')::numeric <= 0
      or (line->>'unitCost')::numeric < 0
      or coalesce((line->>'receivedQuantity')::numeric, 0) < 0
      or coalesce((line->>'receivedQuantity')::numeric, 0) > (line->>'quantity')::numeric
  ) or (
    select count(*) <> count(distinct line->>'itemId')
    from jsonb_array_elements(p_order->'lines') as line
  ) then
    raise exception 'Purchase order lines are invalid or contain duplicate items';
  end if;

  if requested_status = 'Draft' and exists (
    select 1 from jsonb_array_elements(p_order->'lines') as line
    where coalesce((line->>'receivedQuantity')::numeric, 0) > 0
  ) then
    raise exception 'A purchase order with received goods cannot be Draft';
  end if;

  request_payload := jsonb_build_object(
    'business_category', p_business_category,
    'order', p_order
  );
  insert into public.idempotency_records (
    owner_id, idempotency_key, operation, request_payload
  )
  values (current_owner, p_idempotency_key, 'save_purchase_order', request_payload)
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

  if not exists (
    select 1 from public.suppliers
    where owner_id = current_owner
      and business_category = p_business_category
      and id = supplier_id
      and archived_at is null
  ) then
    raise exception 'Supplier was not found in this workspace';
  end if;

  select *
  into existing_order
  from public.purchase_orders
  where owner_id = current_owner
    and business_category = p_business_category
    and id = order_id
  for update;
  order_exists := found;
  if order_exists and existing_order.status = 'Cancelled' and requested_status <> 'Cancelled' then
    raise exception 'A cancelled purchase order cannot be reopened';
  end if;

  perform item.id
  from public.inventory_items as item
  join (
    select line->>'itemId' as item_id
    from jsonb_array_elements(p_order->'lines') as line
    union
    select line.item_id
    from public.purchase_order_lines as line
    where order_exists
      and line.owner_id = current_owner
      and line.business_category = p_business_category
      and line.order_id = purchase_order_body.order_id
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
    where item.id is null or item.unit <> line->>'unit'
  ) then
    raise exception 'A purchase item is missing, archived, or uses a different inventory unit';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_order->'lines') as line
    left join public.purchase_order_lines as old_line
      on old_line.owner_id = current_owner
      and old_line.business_category = p_business_category
      and old_line.order_id = purchase_order_body.order_id
      and old_line.item_id = line->>'itemId'
    where coalesce((line->>'receivedQuantity')::numeric, 0) > coalesce(old_line.received_quantity, 0)
      and (
        not order_exists
        or coalesce(existing_order.status, requested_status) not in ('Ordered', 'Partially Received')
      )
  ) then
    raise exception 'Mark the purchase order Ordered before recording a delivery';
  end if;

  if requested_status = 'Cancelled' then
    saved_status := 'Cancelled';
  elsif requested_status = 'Draft' then
    saved_status := 'Draft';
  elsif not exists (
    select 1
    from jsonb_array_elements(p_order->'lines') as line
    where coalesce((line->>'receivedQuantity')::numeric, 0) < (line->>'quantity')::numeric
  ) then
    saved_status := 'Received';
  elsif not exists (
    select 1
    from jsonb_array_elements(p_order->'lines') as line
    where coalesce((line->>'receivedQuantity')::numeric, 0) > 0
  ) then
    saved_status := 'Ordered';
  else
    saved_status := 'Partially Received';
  end if;

  for item_id in
    select affected_id
    from (
      select line->>'itemId' as affected_id
      from jsonb_array_elements(p_order->'lines') as line
      union
      select line.item_id
      from public.purchase_order_lines as line
      where order_exists
        and line.owner_id = current_owner
        and line.business_category = p_business_category
        and line.order_id = purchase_order_body.order_id
    ) as affected
    order by affected_id
  loop
    select coalesce(old_line.received_quantity, 0)
    into old_received
    from public.purchase_order_lines as old_line
    where order_exists
      and old_line.owner_id = current_owner
      and old_line.business_category = p_business_category
      and old_line.order_id = purchase_order_body.order_id
      and old_line.item_id = purchase_order_body.item_id;
    old_received := coalesce(old_received, 0);

    select coalesce((line->>'receivedQuantity')::numeric, 0)
    into new_received
    from jsonb_array_elements(p_order->'lines') as line
    where line->>'itemId' = item_id;
    new_received := coalesce(new_received, 0);

    stock_delta :=
      case when saved_status <> 'Cancelled' then new_received else 0 end
      - case when order_exists and existing_order.status <> 'Cancelled' then old_received else 0 end;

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
        and reservation.item_id = purchase_order_body.item_id;

      next_balance := item_row.quantity + stock_delta;
      if next_balance < greatest(reserved_quantity, 0) then
        raise exception 'Purchase cancellation would consume reserved stock for %', item_row.name;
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
        balance_after, item_name_snapshot, sku_snapshot, unit_snapshot, currency_code, unit_cost, movement_data
      )
      values (
        current_owner,
        p_business_category,
        item_id,
        current_date,
        case when stock_delta > 0 then 'Purchase receipt' else 'Purchase cancellation reversal' end,
        stock_delta,
        case when stock_delta > 0 then 'Receipt for ' || order_id else 'Stock reversal for ' || order_id end,
        next_balance,
        item_row.name,
        item_row.sku,
        item_row.unit,
        currency_code,
        coalesce((
          select (line->>'unitCost')::numeric
          from jsonb_array_elements(p_order->'lines') as line
          where line->>'itemId' = item_id
        ), item_row.cost_per_unit),
        jsonb_build_object('purchase_order_id', order_id)
      );
    end if;
  end loop;

  insert into public.purchase_orders (
    owner_id, business_category, id, supplier_id, order_date, expected_date, status,
    currency_code, order_data, updated_at
  )
  values (
    current_owner, p_business_category, order_id, supplier_id, order_date, expected_date,
    saved_status, currency_code, p_order, now()
  )
  on conflict (owner_id, business_category, id) do update
  set supplier_id = excluded.supplier_id,
      order_date = excluded.order_date,
      expected_date = excluded.expected_date,
      status = excluded.status,
      currency_code = excluded.currency_code,
      order_data = excluded.order_data,
      updated_at = now();

  delete from public.purchase_order_lines as old_line
  where old_line.owner_id = current_owner
    and old_line.business_category = p_business_category
    and old_line.order_id = purchase_order_body.order_id;

  insert into public.purchase_order_lines (
    owner_id, business_category, order_id, item_id, unit, quantity, unit_cost,
    received_quantity, item_name_snapshot
  )
  select
    current_owner,
    p_business_category,
    order_id,
    line->>'itemId',
    line->>'unit',
    (line->>'quantity')::numeric,
    (line->>'unitCost')::numeric,
    coalesce((line->>'receivedQuantity')::numeric, 0),
    item.name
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
    'purchases',
    case when order_exists then 'purchase-order-updated' else 'purchase-order-created' end,
    case when order_exists then 'Updated purchase order ' else 'Created purchase order ' end || order_id,
    'purchase_order',
    order_id,
    jsonb_build_object('status', saved_status)
  );

  result_payload := jsonb_build_object('id', order_id, 'status', saved_status);
  update public.idempotency_records
  set response_payload = result_payload
  where owner_id = current_owner and idempotency_key = p_idempotency_key;

  return result_payload;
end;
$$;

revoke all on function public.save_my_purchase_order(text, jsonb, text) from public, anon;
grant execute on function public.save_my_purchase_order(text, jsonb, text) to authenticated;
