create or replace function public.convert_my_recipe_quantity(
  p_quantity numeric,
  p_from_unit text,
  p_to_unit text
)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select case
    when p_quantity is null or p_from_unit is null or p_to_unit is null then null
    when p_from_unit = p_to_unit then p_quantity
    when p_from_unit = 'g' and p_to_unit = 'kg' then p_quantity / 1000
    when p_from_unit = 'kg' and p_to_unit = 'g' then p_quantity * 1000
    when p_from_unit = 'ml' and p_to_unit = 'litre' then p_quantity / 1000
    when p_from_unit = 'litre' and p_to_unit = 'ml' then p_quantity * 1000
    else null
  end
$$;

create or replace function public.save_my_production_order(
  p_business_category text,
  p_order jsonb,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
<<production_order_body>>
declare
  current_owner uuid := auth.uid();
  order_id text;
  customer_name text;
  order_date date;
  delivery_date date;
  request_payload jsonb;
  previous_request jsonb;
  previous_response jsonb;
  inserted_key text;
  existing_order public.production_orders%rowtype;
  order_exists boolean := false;
  line jsonb;
  item_row public.inventory_items%rowtype;
  result_payload jsonb;
begin
  if current_owner is null then
    raise exception 'Authentication is required';
  end if;
  if p_business_category is null or p_business_category not in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  ) or jsonb_typeof(p_order) is distinct from 'object'
    or p_idempotency_key is null or length(btrim(p_idempotency_key)) = 0
    or jsonb_typeof(p_order->'lines') is distinct from 'array'
    or jsonb_array_length(p_order->'lines') = 0
  then
    raise exception 'Production order request is invalid';
  end if;

  order_id := nullif(btrim(p_order->>'id'), '');
  customer_name := nullif(btrim(p_order->>'customer'), '');
  if order_id is null or customer_name is null then
    raise exception 'Production order ID and customer are required';
  end if;
  begin
    order_date := (p_order->>'orderDate')::date;
    delivery_date := (p_order->>'deliveryDate')::date;
  exception when others then
    raise exception 'Production order dates are invalid';
  end;
  if order_date is null or delivery_date is null or delivery_date < order_date then
    raise exception 'Production order dates are invalid';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(p_order->'lines') as entries(value)
    where jsonb_typeof(entries.value) is distinct from 'object'
      or jsonb_typeof(entries.value->'productId') is distinct from 'string'
      or nullif(btrim(entries.value->>'productId'), '') is null
      or jsonb_typeof(entries.value->'quantity') is distinct from 'number'
      or (entries.value->>'quantity')::numeric <= 0
  ) then
    raise exception 'Production order lines are invalid';
  end if;

  request_payload := jsonb_build_object(
    'business_category', p_business_category,
    'order', p_order
  );
  insert into public.idempotency_records (
    owner_id, idempotency_key, operation, request_payload
  )
  values (current_owner, p_idempotency_key, 'save_production_order', request_payload)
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

  select *
  into existing_order
  from public.production_orders
  where owner_id = current_owner
    and business_category = p_business_category
    and id = order_id
  for update;
  order_exists := found;
  if order_exists and (
    existing_order.confirmed
    or existing_order.status <> 'Pending'
    or existing_order.production_recorded
  ) then
    raise exception 'Only unconfirmed pending production orders can be edited';
  end if;
  if order_exists and exists (
    select 1
    from public.inventory_reservations
    where owner_id = current_owner
      and business_category = p_business_category
      and source_type = 'production'
      and source_id = order_id
  ) then
    raise exception 'A production order with active reservations cannot be edited';
  end if;

  perform item.id
  from public.inventory_items as item
  join (
    select entries.value->>'productId' as item_id
    from jsonb_array_elements(p_order->'lines') as entries(value)
    union
    select old_line.product_item_id
    from public.production_order_lines as old_line
    where order_exists
      and old_line.owner_id = current_owner
      and old_line.business_category = p_business_category
      and old_line.order_id = production_order_body.order_id
  ) as affected on affected.item_id = item.id
  where item.owner_id = current_owner
    and item.business_category = p_business_category
  order by item.id
  for update of item;

  if exists (
    select 1
    from jsonb_array_elements(p_order->'lines') as entries(value)
    left join public.inventory_items as item
      on item.owner_id = current_owner
      and item.business_category = p_business_category
      and item.id = entries.value->>'productId'
      and item.archived_at is null
    where item.id is null or item.item_type <> 'Finished Product'
  ) then
    raise exception 'Production orders may contain only active finished products';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_order->'lines') as entries(value)
    left join public.production_order_lines as old_line
      on old_line.owner_id = current_owner
      and old_line.business_category = p_business_category
      and old_line.order_id = production_order_body.order_id
      and old_line.product_item_id = entries.value->>'productId'
    where order_exists
      and coalesce(old_line.quantity, 0) <> (entries.value->>'quantity')::numeric
      and exists (
        select 1 from public.inventory_reservations as reservation
        where reservation.owner_id = current_owner
          and reservation.business_category = p_business_category
          and reservation.source_type = 'production'
          and reservation.source_id = production_order_body.order_id
      )
  ) then
    raise exception 'A production order with active reservations cannot be edited';
  end if;

  insert into public.production_orders (
    owner_id, business_category, id, customer_name, order_date, delivery_date,
    status, confirmed, production_recorded, dispatched, order_data, updated_at
  )
  values (
    current_owner, p_business_category, order_id, customer_name, order_date, delivery_date,
    'Pending', false, false, false, p_order, now()
  )
  on conflict (owner_id, business_category, id) do update
  set customer_name = excluded.customer_name,
      order_date = excluded.order_date,
      delivery_date = excluded.delivery_date,
      order_data = excluded.order_data,
      updated_at = now();

  delete from public.production_order_lines as old_line
  where old_line.owner_id = current_owner
    and old_line.business_category = p_business_category
    and old_line.order_id = production_order_body.order_id;

  insert into public.production_order_lines (
    owner_id, business_category, order_id, product_item_id, quantity,
    product_name_snapshot, unit_snapshot
  )
  select
    current_owner,
    p_business_category,
    order_id,
    entries.value->>'productId',
    sum((entries.value->>'quantity')::numeric),
    max(item.name),
    max(item.unit)
  from jsonb_array_elements(p_order->'lines') as entries(value)
  join public.inventory_items as item
    on item.owner_id = current_owner
    and item.business_category = p_business_category
    and item.id = entries.value->>'productId'
  group by entries.value->>'productId';

  insert into public.activity_events (
    owner_id, business_category, event_category, action, description, entity_type, entity_id
  )
  values (
    current_owner,
    p_business_category,
    'production',
    case when order_exists then 'production-order-edited' else 'production-order-created' end,
    case when order_exists then 'Updated production order ' else 'Created production order ' end || order_id,
    'production_order',
    order_id
  );

  result_payload := jsonb_build_object('id', order_id, 'status', 'Pending');
  update public.idempotency_records
  set response_payload = result_payload
  where owner_id = current_owner and idempotency_key = p_idempotency_key;
  return result_payload;
end;
$$;

create or replace function public.confirm_my_production_order(
  p_business_category text,
  p_order_id text,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_owner uuid := auth.uid();
  order_row public.production_orders%rowtype;
  product_line record;
  component_row record;
  need numeric(20, 6);
  available numeric(20, 6);
  reserved numeric(20, 6);
  request_payload jsonb;
  previous_request jsonb;
  previous_response jsonb;
  inserted_key text;
  item_id text;
  result_payload jsonb;
begin
  if current_owner is null then
    raise exception 'Authentication is required';
  end if;
  if p_business_category is null or p_business_category not in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  ) or p_order_id is null or length(btrim(p_order_id)) = 0
    or p_idempotency_key is null or length(btrim(p_idempotency_key)) = 0
  then
    raise exception 'Production confirmation request is invalid';
  end if;
  request_payload := jsonb_build_object(
    'business_category', p_business_category,
    'order_id', p_order_id
  );
  insert into public.idempotency_records (
    owner_id, idempotency_key, operation, request_payload
  )
  values (current_owner, p_idempotency_key, 'confirm_production_order', request_payload)
  on conflict (owner_id, idempotency_key) do nothing
  returning idempotency_key into inserted_key;
  if inserted_key is null then
    select ir.request_payload, ir.response_payload
    into previous_request, previous_response
    from public.idempotency_records as ir
    where ir.owner_id = current_owner and ir.idempotency_key = p_idempotency_key
    for update;
    if previous_request is distinct from request_payload then
      raise exception 'Idempotency key was already used for a different request';
    end if;
    if previous_response is null then
      raise exception 'The same operation is already being processed';
    end if;
    return previous_response;
  end if;

  select *
  into order_row
  from public.production_orders
  where owner_id = current_owner
    and business_category = p_business_category
    and id = p_order_id
  for update;
  if not found or order_row.status <> 'Pending' or order_row.confirmed then
    raise exception 'This production order is no longer available to confirm';
  end if;

  if exists (
    select 1
    from public.production_order_lines as line
    where line.owner_id = current_owner
      and line.business_category = p_business_category
      and line.order_id = p_order_id
      and not exists (
        select 1 from public.recipe_components as component
        where component.owner_id = current_owner
          and component.business_category = p_business_category
          and component.product_item_id = line.product_item_id
      )
  ) then
    raise exception 'Every finished product requires a saved recipe';
  end if;

  if exists (
    select 1
    from public.production_order_lines as order_line
    join public.recipe_components as component
      on component.owner_id = order_line.owner_id
      and component.business_category = order_line.business_category
      and component.product_item_id = order_line.product_item_id
    left join public.inventory_items as material
      on material.owner_id = component.owner_id
      and material.business_category = component.business_category
      and material.id = component.material_item_id
    where order_line.owner_id = current_owner
      and order_line.business_category = p_business_category
      and order_line.order_id = p_order_id
      and (
        material.id is null
        or material.archived_at is not null
        or material.item_type not in ('Raw Material', 'Packaging & Supplies')
        or public.convert_my_recipe_quantity(component.quantity, component.unit, material.unit) is null
      )
  ) then
    raise exception 'Recipe contains an invalid material or incompatible unit';
  end if;

  delete from public.production_material_requirements as requirement
  where requirement.owner_id = current_owner
    and requirement.business_category = p_business_category
    and requirement.order_id = p_order_id;
  delete from public.inventory_reservations as reservation
  where reservation.owner_id = current_owner
    and reservation.business_category = p_business_category
    and reservation.source_type = 'production'
    and reservation.source_id = p_order_id;

  for component_row in
    select
      recipe_component.material_item_id,
      item.name as material_name,
      item.unit as inventory_unit,
      sum(public.convert_my_recipe_quantity(
        recipe_component.quantity * order_line.quantity,
        recipe_component.unit,
        item.unit
      )) as total_quantity
    from public.production_order_lines as order_line
    join public.recipe_components as recipe_component
      on recipe_component.owner_id = order_line.owner_id
      and recipe_component.business_category = order_line.business_category
      and recipe_component.product_item_id = order_line.product_item_id
    join public.inventory_items as item
      on item.owner_id = recipe_component.owner_id
      and item.business_category = recipe_component.business_category
      and item.id = recipe_component.material_item_id
      and item.archived_at is null
    where order_line.owner_id = current_owner
      and order_line.business_category = p_business_category
      and order_line.order_id = p_order_id
      and item.item_type in ('Raw Material', 'Packaging & Supplies')
    group by recipe_component.material_item_id, item.name, item.unit
  loop
    if component_row.total_quantity is null or component_row.total_quantity <= 0 then
      raise exception 'Recipe contains incompatible units or invalid material quantities';
    end if;
    insert into public.production_material_requirements (
      owner_id, business_category, order_id, material_item_id, quantity, unit, material_name_snapshot
    )
    values (
      current_owner, p_business_category, p_order_id, component_row.material_item_id,
      component_row.total_quantity, component_row.inventory_unit, component_row.material_name
    );
  end loop;

  if not exists (
    select 1 from public.production_material_requirements
    where owner_id = current_owner
      and business_category = p_business_category
      and order_id = p_order_id
  ) then
    raise exception 'Production order has no valid material requirements';
  end if;

  perform item.id
  from public.inventory_items as item
  join public.production_material_requirements as requirement
    on requirement.owner_id = current_owner
    and requirement.business_category = p_business_category
    and requirement.order_id = p_order_id
    and requirement.material_item_id = item.id
  where item.owner_id = current_owner
    and item.business_category = p_business_category
  order by item.id
  for update of item;

  for component_row in
    select requirement.material_item_id, requirement.quantity
    from public.production_material_requirements as requirement
    where requirement.owner_id = current_owner
      and requirement.business_category = p_business_category
      and requirement.order_id = p_order_id
    order by requirement.material_item_id
  loop
    select item.quantity
    into available
    from public.inventory_items as item
    where item.owner_id = current_owner
      and item.business_category = p_business_category
      and item.id = component_row.material_item_id;

    select coalesce(sum(reservation.quantity), 0)
    into reserved
    from public.inventory_reservations as reservation
    where reservation.owner_id = current_owner
      and reservation.business_category = p_business_category
      and reservation.item_id = component_row.material_item_id;

    if available - reserved < component_row.quantity then
      raise exception 'Insufficient unreserved material stock for item %', component_row.material_item_id;
    end if;

    insert into public.inventory_reservations (
      owner_id, business_category, source_type, source_id, item_id, quantity
    )
    values (
      current_owner, p_business_category, 'production', p_order_id,
      component_row.material_item_id, component_row.quantity
    );
  end loop;

  update public.production_orders
  set confirmed = true,
      order_data = jsonb_set(order_data, '{confirmed}', 'true'::jsonb, true),
      updated_at = now()
  where owner_id = current_owner
    and business_category = p_business_category
    and id = p_order_id;

  insert into public.activity_events (
    owner_id, business_category, event_category, action, description, entity_type, entity_id
  )
  values (
    current_owner, p_business_category, 'production', 'production-order-confirmed',
    'Confirmed production order ' || p_order_id || ' and reserved materials',
    'production_order', p_order_id
  );

  result_payload := jsonb_build_object('id', p_order_id, 'confirmed', true);
  update public.idempotency_records
  set response_payload = result_payload
  where owner_id = current_owner and idempotency_key = p_idempotency_key;
  return result_payload;
end;
$$;

create or replace function public.transition_my_production_order(
  p_business_category text,
  p_order_id text,
  p_action text,
  p_actual_usage jsonb,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_owner uuid := auth.uid();
  order_row public.production_orders%rowtype;
  request_payload jsonb;
  previous_request jsonb;
  previous_response jsonb;
  inserted_key text;
  next_status text;
  material record;
  output_line record;
  usage_line jsonb;
  item_row public.inventory_items%rowtype;
  actual_quantity numeric(20, 6);
  reserved_by_others numeric(20, 6);
  next_balance numeric(20, 6);
  movement_id uuid;
  result_payload jsonb;
begin
  if current_owner is null then
    raise exception 'Authentication is required';
  end if;
  if p_business_category is null or p_business_category not in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  ) or p_order_id is null or p_action is null
    or p_action not in ('cancel', 'start', 'produce', 'complete')
    or p_idempotency_key is null or length(btrim(p_idempotency_key)) = 0
  then
    raise exception 'Production transition request is invalid';
  end if;
  if p_action = 'produce' and jsonb_typeof(p_actual_usage) is distinct from 'array' then
    raise exception 'Production usage is invalid';
  end if;

  request_payload := jsonb_build_object(
    'business_category', p_business_category,
    'order_id', p_order_id,
    'action', p_action,
    'actual_usage', coalesce(p_actual_usage, '[]'::jsonb)
  );
  insert into public.idempotency_records (
    owner_id, idempotency_key, operation, request_payload
  )
  values (current_owner, p_idempotency_key, 'transition_production_order', request_payload)
  on conflict (owner_id, idempotency_key) do nothing
  returning idempotency_key into inserted_key;
  if inserted_key is null then
    select ir.request_payload, ir.response_payload
    into previous_request, previous_response
    from public.idempotency_records as ir
    where ir.owner_id = current_owner and ir.idempotency_key = p_idempotency_key
    for update;
    if previous_request is distinct from request_payload then
      raise exception 'Idempotency key was already used for a different request';
    end if;
    if previous_response is null then
      raise exception 'The same operation is already being processed';
    end if;
    return previous_response;
  end if;

  select *
  into order_row
  from public.production_orders
  where owner_id = current_owner
    and business_category = p_business_category
    and id = p_order_id
  for update;
  if not found then
    raise exception 'Production order was not found';
  end if;

  if p_action = 'cancel' then
    if order_row.production_recorded or order_row.status in ('Completed', 'Cancelled') then
      raise exception 'Production already recorded; this order cannot be cancelled';
    end if;
    delete from public.inventory_reservations
    where owner_id = current_owner
      and business_category = p_business_category
      and source_type = 'production'
      and source_id = p_order_id;
    next_status := 'Cancelled';
  elsif p_action = 'start' then
    if not order_row.confirmed or order_row.status <> 'Pending' then
      raise exception 'Only confirmed pending production orders can be started';
    end if;
    next_status := 'In Progress';
  elsif p_action = 'produce' then
    if order_row.status <> 'In Progress' or order_row.production_recorded then
      raise exception 'Only in-progress production orders can be recorded once';
    end if;
    if exists (
      select 1
      from jsonb_array_elements(p_actual_usage) as entries(value)
      where jsonb_typeof(entries.value) is distinct from 'object'
        or jsonb_typeof(entries.value->'materialId') is distinct from 'string'
        or jsonb_typeof(entries.value->'quantity') is distinct from 'number'
        or (entries.value->>'quantity')::numeric < 0
    ) or (
      select count(*) <> count(distinct entries.value->>'materialId')
      from jsonb_array_elements(p_actual_usage) as entries(value)
    ) or jsonb_array_length(p_actual_usage) <> (
      select count(*) from public.production_material_requirements
      where owner_id = current_owner
        and business_category = p_business_category
        and order_id = p_order_id
    ) or exists (
      select 1
      from jsonb_array_elements(p_actual_usage) as entries(value)
      where not exists (
        select 1 from public.production_material_requirements as requirement
        where requirement.owner_id = current_owner
          and requirement.business_category = p_business_category
          and requirement.order_id = p_order_id
          and requirement.material_item_id = entries.value->>'materialId'
      )
    ) then
      raise exception 'Production usage must contain one valid amount for every required material';
    end if;

    perform item.id
    from public.inventory_items as item
    join (
      select requirement.material_item_id as item_id
      from public.production_material_requirements as requirement
      where requirement.owner_id = current_owner
        and requirement.business_category = p_business_category
        and requirement.order_id = p_order_id
      union
      select line.product_item_id
      from public.production_order_lines as line
      where line.owner_id = current_owner
        and line.business_category = p_business_category
        and line.order_id = p_order_id
    ) as affected on affected.item_id = item.id
    where item.owner_id = current_owner
      and item.business_category = p_business_category
    order by item.id
    for update of item;

    for usage_line in
      select value from jsonb_array_elements(p_actual_usage) as entries(value)
      order by value->>'materialId'
    loop
      select (usage_line->>'quantity')::numeric into actual_quantity;
      select * into item_row
      from public.inventory_items
      where owner_id = current_owner
        and business_category = p_business_category
        and id = usage_line->>'materialId';

      select coalesce(sum(reservation.quantity), 0)
      into reserved_by_others
      from public.inventory_reservations as reservation
      where reservation.owner_id = current_owner
        and reservation.business_category = p_business_category
        and reservation.item_id = item_row.id
        and not (
          reservation.source_type = 'production'
          and reservation.source_id = p_order_id
        );

      next_balance := item_row.quantity - actual_quantity;
      if next_balance < reserved_by_others or next_balance < 0 then
        raise exception 'Insufficient stock to record actual usage of %', item_row.name;
      end if;

      update public.inventory_items
      set quantity = next_balance,
          item_data = jsonb_set(
            public.apply_my_item_location_delta(item_data, -actual_quantity),
            '{quantity}',
            to_jsonb(next_balance),
            true
          ),
          updated_at = now()
      where owner_id = current_owner
        and business_category = p_business_category
        and id = item_row.id;

      if actual_quantity > 0 then
        insert into public.inventory_movements (
          owner_id, business_category, item_id, movement_date, movement_type, delta, reason,
          balance_after, item_name_snapshot, sku_snapshot, unit_snapshot, currency_code, movement_data
        )
        values (
          current_owner, p_business_category, item_row.id, current_date, 'Production consumption',
          -actual_quantity, 'Material usage for ' || p_order_id, next_balance,
          item_row.name, item_row.sku, item_row.unit, item_row.currency_code,
          jsonb_build_object('production_order_id', p_order_id)
        );
      end if;

      insert into public.production_material_usages (
        owner_id, business_category, order_id, material_item_id, quantity, unit
      )
      values (
        current_owner, p_business_category, p_order_id, item_row.id, actual_quantity, item_row.unit
      );
    end loop;

    delete from public.inventory_reservations
    where owner_id = current_owner
      and business_category = p_business_category
      and source_type = 'production'
      and source_id = p_order_id;

    for output_line in
      select line.product_item_id, sum(line.quantity) as quantity
      from public.production_order_lines as line
      where line.owner_id = current_owner
        and line.business_category = p_business_category
        and line.order_id = p_order_id
      group by line.product_item_id
      order by line.product_item_id
    loop
      select * into item_row
      from public.inventory_items
      where owner_id = current_owner
        and business_category = p_business_category
        and id = output_line.product_item_id
      for update;
      next_balance := item_row.quantity + output_line.quantity;
      update public.inventory_items
      set quantity = next_balance,
          item_data = jsonb_set(
            public.apply_my_item_location_delta(item_data, output_line.quantity),
            '{quantity}',
            to_jsonb(next_balance),
            true
          ),
          updated_at = now()
      where owner_id = current_owner
        and business_category = p_business_category
        and id = item_row.id;
      insert into public.inventory_movements (
        owner_id, business_category, item_id, movement_date, movement_type, delta, reason,
        balance_after, item_name_snapshot, sku_snapshot, unit_snapshot, currency_code, movement_data
      )
      values (
        current_owner, p_business_category, item_row.id, current_date, 'Production output',
        output_line.quantity, 'Finished goods from ' || p_order_id, next_balance,
        item_row.name, item_row.sku, item_row.unit, item_row.currency_code,
        jsonb_build_object('production_order_id', p_order_id)
      );
    end loop;

    update public.production_orders
    set status = 'Ready',
        production_recorded = true,
        order_data = jsonb_set(jsonb_set(order_data, '{status}', '"Ready"'::jsonb, true), '{productionRecorded}', 'true'::jsonb, true),
        updated_at = now()
    where owner_id = current_owner
      and business_category = p_business_category
      and id = p_order_id;
    next_status := 'Ready';
  elsif p_action = 'complete' then
    if order_row.status <> 'Ready' or order_row.dispatched then
      raise exception 'Only ready production orders can be dispatched once';
    end if;
    perform item.id
    from public.inventory_items as item
    join public.production_order_lines as line
      on line.owner_id = current_owner
      and line.business_category = p_business_category
      and line.order_id = p_order_id
      and line.product_item_id = item.id
    where item.owner_id = current_owner
      and item.business_category = p_business_category
    order by item.id
    for update of item;

    for output_line in
      select line.product_item_id, sum(line.quantity) as quantity
      from public.production_order_lines as line
      where line.owner_id = current_owner
        and line.business_category = p_business_category
        and line.order_id = p_order_id
      group by line.product_item_id
      order by line.product_item_id
    loop
      select * into item_row
      from public.inventory_items
      where owner_id = current_owner
        and business_category = p_business_category
        and id = output_line.product_item_id
      for update;
      select coalesce(sum(reservation.quantity), 0)
      into reserved_by_others
      from public.inventory_reservations as reservation
      where reservation.owner_id = current_owner
        and reservation.business_category = p_business_category
        and reservation.item_id = item_row.id;
      next_balance := item_row.quantity - output_line.quantity;
      if next_balance < reserved_by_others or next_balance < 0 then
        raise exception 'Insufficient unreserved finished-product stock for %', item_row.name;
      end if;
      update public.inventory_items
      set quantity = next_balance,
          item_data = jsonb_set(
            public.apply_my_item_location_delta(item_data, -output_line.quantity),
            '{quantity}',
            to_jsonb(next_balance),
            true
          ),
          updated_at = now()
      where owner_id = current_owner
        and business_category = p_business_category
        and id = item_row.id;
      insert into public.inventory_movements (
        owner_id, business_category, item_id, movement_date, movement_type, delta, reason,
        balance_after, item_name_snapshot, sku_snapshot, unit_snapshot, currency_code, movement_data
      )
      values (
        current_owner, p_business_category, item_row.id, current_date, 'Production dispatch',
        -output_line.quantity, 'Dispatch for ' || p_order_id, next_balance,
        item_row.name, item_row.sku, item_row.unit, item_row.currency_code,
        jsonb_build_object('production_order_id', p_order_id)
      );
    end loop;

    update public.production_orders
    set status = 'Completed',
        dispatched = true,
        order_data = jsonb_set(jsonb_set(order_data, '{status}', '"Completed"'::jsonb, true), '{dispatched}', 'true'::jsonb, true),
        updated_at = now()
    where owner_id = current_owner
      and business_category = p_business_category
      and id = p_order_id;
    next_status := 'Completed';
  end if;

  if p_action in ('cancel', 'start') then
    update public.production_orders
    set status = next_status,
        order_data = jsonb_set(
          jsonb_set(order_data, '{status}', to_jsonb(next_status), true),
          '{reservationReleased}',
          case when p_action = 'cancel' then 'true'::jsonb else coalesce(order_data->'reservationReleased', 'false'::jsonb) end,
          true
        ),
        updated_at = now()
    where owner_id = current_owner
      and business_category = p_business_category
      and id = p_order_id;
  end if;

  insert into public.activity_events (
    owner_id, business_category, event_category, action, description, entity_type, entity_id
  )
  values (
    current_owner,
    p_business_category,
    'production',
    'production-' || p_action,
    'Production order ' || p_order_id || ' ' || p_action || 'ed',
    'production_order',
    p_order_id
  );

  result_payload := jsonb_build_object('id', p_order_id, 'status', next_status);
  update public.idempotency_records
  set response_payload = result_payload
  where owner_id = current_owner and idempotency_key = p_idempotency_key;
  return result_payload;
end;
$$;

revoke all on function public.convert_my_recipe_quantity(numeric, text, text) from public, anon;
revoke all on function public.save_my_production_order(text, jsonb, text) from public, anon;
revoke all on function public.confirm_my_production_order(text, text, text) from public, anon;
revoke all on function public.transition_my_production_order(text, text, text, jsonb, text) from public, anon;
grant execute on function public.save_my_production_order(text, jsonb, text) to authenticated;
grant execute on function public.confirm_my_production_order(text, text, text) to authenticated;
grant execute on function public.transition_my_production_order(text, text, text, jsonb, text) to authenticated;
