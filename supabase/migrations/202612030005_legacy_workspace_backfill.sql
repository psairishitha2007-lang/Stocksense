create table if not exists public.normalized_backfill_runs (
  owner_id uuid primary key references auth.users (id) on delete cascade,
  source_revision integer not null check (source_revision > 0),
  status text not null check (status in ('complete', 'partial')),
  attempts integer not null default 1 check (attempts > 0),
  report jsonb not null check (jsonb_typeof(report) = 'object'),
  updated_at timestamptz not null default now()
);

alter table public.normalized_backfill_runs enable row level security;
drop policy if exists normalized_backfill_runs_owner_read on public.normalized_backfill_runs;
create policy normalized_backfill_runs_owner_read
  on public.normalized_backfill_runs for select to authenticated
  using (owner_id = (select auth.uid()));
grant select on public.normalized_backfill_runs to authenticated;

create or replace function public.backfill_my_legacy_workspace()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_owner uuid := auth.uid();
  legacy_workspace public.business_workspaces%rowtype;
  prior_run public.normalized_backfill_runs%rowtype;
  category_entry record;
  legacy_entry jsonb;
  legacy_line jsonb;
  legacy_recipe record;
  legacy_location_id text;
  legacy_item_id text;
  entity_id text;
  category_id text;
  entity_kind text;
  item_row public.inventory_items%rowtype;
  order_row public.sales_orders%rowtype;
  affected_rows integer;
  imported_count integer := 0;
  skipped_count integer := 0;
  failures jsonb := '[]'::jsonb;
  warnings jsonb := '[]'::jsonb;
  report_payload jsonb;
  stored_report jsonb;
  movement_delta numeric(20, 6);
  stable_uuid uuid;
  inventory_available numeric(20, 6);
  inventory_reserved numeric(20, 6);
begin
  if current_owner is null then
    raise exception 'Authentication is required';
  end if;

  select *
  into legacy_workspace
  from public.business_workspaces
  where owner_id = current_owner
  for update;
  if not found then
    raise exception 'A legacy cloud workspace was not found for this account';
  end if;

  select *
  into prior_run
  from public.normalized_backfill_runs
  where owner_id = current_owner
  for update;
  if found and prior_run.status = 'complete' then
    return prior_run.report;
  end if;

  if jsonb_typeof(legacy_workspace.application_data) is distinct from 'object'
    or jsonb_typeof(legacy_workspace.application_data->'workspaces') is distinct from 'object'
  then
    failures := failures || jsonb_build_array(jsonb_build_object(
      'entity', 'workspace',
      'id', null,
      'message', 'The legacy workspace must contain an object of business workspaces'
    ));
  end if;

  if legacy_workspace.application_data ? 'organization' then
    insert into public.business_profiles (owner_id, profile)
    values (
      current_owner,
      jsonb_build_object(
        'organization', legacy_workspace.application_data->'organization',
        'businessCategory', legacy_workspace.application_data->'businessCategory',
        'workspaceEntered', legacy_workspace.application_data->'workspaceEntered',
        'applicationExtras', legacy_workspace.application_data - 'workspaces'
      )
    )
    on conflict (owner_id) do nothing;
  end if;

  for category_entry in
    select key, value
    from jsonb_each(
      case
        when jsonb_typeof(legacy_workspace.application_data->'workspaces') = 'object'
          then legacy_workspace.application_data->'workspaces'
        else '{}'::jsonb
      end
    )
  loop
    category_id := category_entry.key;
    if category_id not in (
      'home-foods', 'pencil-arts', 'clays-handicrafts',
      'kids-toys', 'supermarket', 'all-businesses'
    ) then
      failures := failures || jsonb_build_array(jsonb_build_object(
        'entity', 'business_category',
        'id', category_id,
        'message', 'Unsupported business category; source data was retained in the legacy workspace'
      ));
      continue;
    end if;

    if jsonb_typeof(category_entry.value) is distinct from 'object' then
      failures := failures || jsonb_build_array(jsonb_build_object(
        'entity', 'business_workspace',
        'id', category_id,
        'message', 'Business workspace is not a JSON object'
      ));
      continue;
    end if;

    if jsonb_typeof(category_entry.value->'items') = 'array' then
      for legacy_entry in
        select value from jsonb_array_elements(category_entry.value->'items') as entries(value)
      loop
        entity_kind := 'inventory_item';
        entity_id := legacy_entry->>'id';
        begin
          if jsonb_typeof(legacy_entry) is distinct from 'object'
            or nullif(btrim(legacy_entry->>'id'), '') is null
            or nullif(btrim(legacy_entry->>'name'), '') is null
            or jsonb_typeof(legacy_entry->'quantity') is distinct from 'number'
            or (legacy_entry->>'quantity')::numeric < 0
            or jsonb_typeof(legacy_entry->'reorderLevel') is distinct from 'number'
            or (legacy_entry->>'reorderLevel')::numeric < 0
            or legacy_entry->>'type' not in (
              'Raw Material', 'Finished Product', 'Resale Product', 'Packaging & Supplies'
            )
            or legacy_entry->>'unit' not in (
              'pieces', 'packets', 'packs', 'kg', 'g', 'litre', 'ml',
              'sets', 'books', 'sheets', 'boxes'
            )
          then
            raise exception 'Required item fields or supported item values are invalid';
          end if;

          insert into public.inventory_items (
            owner_id, business_category, id, name, sku, item_type, category,
            quantity, unit, cost_per_unit, currency_code, selling_price,
            selling_price_currency_code, reorder_level, item_data
          )
          values (
            current_owner,
            category_id,
            entity_id,
            btrim(legacy_entry->>'name'),
            coalesce(nullif(btrim(legacy_entry->>'sku'), ''),
              'LEGACY-' || upper(substr(md5(category_id || ':' || entity_id), 1, 12))),
            legacy_entry->>'type',
            coalesce(legacy_entry->>'category', ''),
            (legacy_entry->>'quantity')::numeric,
            legacy_entry->>'unit',
            nullif(legacy_entry->>'costPerUnit', '')::numeric,
            coalesce(nullif(legacy_entry->>'currencyCode', ''), 'USD'),
            nullif(legacy_entry->>'sellingPrice', '')::numeric,
            coalesce(nullif(legacy_entry->>'sellingPriceCurrencyCode', ''),
              nullif(legacy_entry->>'currencyCode', '')),
            (legacy_entry->>'reorderLevel')::numeric,
            legacy_entry
          )
          on conflict do nothing;
          get diagnostics affected_rows = row_count;
          if affected_rows = 0 then
            skipped_count := skipped_count + 1;
            continue;
          end if;
          imported_count := imported_count + 1;
        exception when others then
          failures := failures || jsonb_build_array(jsonb_build_object(
            'entity', entity_kind, 'category', category_id, 'id', entity_id,
            'sqlstate', sqlstate, 'message', sqlerrm
          ));
        end;
      end loop;
    elsif category_entry.value ? 'items' then
      failures := failures || jsonb_build_array(jsonb_build_object(
        'entity', 'inventory_items', 'category', category_id,
        'message', 'Items collection is not an array'
      ));
    end if;

    if jsonb_typeof(category_entry.value->'customers') = 'array' then
      for legacy_entry in
        select value from jsonb_array_elements(category_entry.value->'customers') as entries(value)
      loop
        entity_kind := 'customer';
        entity_id := legacy_entry->>'id';
        begin
          if jsonb_typeof(legacy_entry) is distinct from 'object'
            or nullif(btrim(legacy_entry->>'id'), '') is null
            or nullif(btrim(legacy_entry->>'name'), '') is null
          then
            raise exception 'Customer ID and name are required';
          end if;
          insert into public.customers (
            owner_id, business_category, id, name, customer_data
          )
          values (
            current_owner, category_id, entity_id, btrim(legacy_entry->>'name'), legacy_entry
          )
          on conflict do nothing;
          get diagnostics affected_rows = row_count;
          if affected_rows = 0 then
            skipped_count := skipped_count + 1;
            continue;
          end if;
          imported_count := imported_count + 1;
        exception when others then
          failures := failures || jsonb_build_array(jsonb_build_object(
            'entity', entity_kind, 'category', category_id, 'id', entity_id,
            'sqlstate', sqlstate, 'message', sqlerrm
          ));
        end;
      end loop;
    elsif category_entry.value ? 'customers' then
      failures := failures || jsonb_build_array(jsonb_build_object(
        'entity', 'customers', 'category', category_id,
        'message', 'Customers collection is not an array'
      ));
    end if;

    if jsonb_typeof(category_entry.value->'suppliers') = 'array' then
      for legacy_entry in
        select value from jsonb_array_elements(category_entry.value->'suppliers') as entries(value)
      loop
        entity_kind := 'supplier';
        entity_id := legacy_entry->>'id';
        begin
          if jsonb_typeof(legacy_entry) is distinct from 'object'
            or nullif(btrim(legacy_entry->>'id'), '') is null
            or nullif(btrim(legacy_entry->>'name'), '') is null
          then
            raise exception 'Supplier ID and name are required';
          end if;
          insert into public.suppliers (
            owner_id, business_category, id, name, supplier_data
          )
          values (
            current_owner, category_id, entity_id, btrim(legacy_entry->>'name'), legacy_entry
          )
          on conflict do nothing;
          get diagnostics affected_rows = row_count;
          if affected_rows = 0 then
            skipped_count := skipped_count + 1;
            continue;
          end if;
          imported_count := imported_count + 1;
        exception when others then
          failures := failures || jsonb_build_array(jsonb_build_object(
            'entity', entity_kind, 'category', category_id, 'id', entity_id,
            'sqlstate', sqlstate, 'message', sqlerrm
          ));
        end;
      end loop;
    elsif category_entry.value ? 'suppliers' then
      failures := failures || jsonb_build_array(jsonb_build_object(
        'entity', 'suppliers', 'category', category_id,
        'message', 'Suppliers collection is not an array'
      ));
    end if;

    if jsonb_typeof(category_entry.value->'locations') = 'array' then
      for legacy_entry in
        select value from jsonb_array_elements(category_entry.value->'locations') as entries(value)
      loop
        entity_kind := 'location';
        entity_id := legacy_entry->>'id';
        begin
          if jsonb_typeof(legacy_entry) is distinct from 'object'
            or nullif(btrim(legacy_entry->>'id'), '') is null
            or nullif(btrim(legacy_entry->>'name'), '') is null
          then
            raise exception 'Location ID and name are required';
          end if;
          insert into public.locations (
            owner_id, business_category, id, name, address, is_default
          )
          values (
            current_owner, category_id, entity_id, btrim(legacy_entry->>'name'),
            coalesce(legacy_entry->>'address', ''),
            coalesce((legacy_entry->>'isDefault')::boolean, false)
          )
          on conflict do nothing;
          get diagnostics affected_rows = row_count;
          if affected_rows = 0 then
            skipped_count := skipped_count + 1;
            continue;
          end if;
          imported_count := imported_count + 1;
        exception when others then
          failures := failures || jsonb_build_array(jsonb_build_object(
            'entity', entity_kind, 'category', category_id, 'id', entity_id,
            'sqlstate', sqlstate, 'message', sqlerrm
          ));
        end;
      end loop;
    elsif category_entry.value ? 'locations' then
      failures := failures || jsonb_build_array(jsonb_build_object(
        'entity', 'locations', 'category', category_id,
        'message', 'Locations collection is not an array'
      ));
    end if;

    if jsonb_typeof(category_entry.value->'salesOrders') = 'array' then
      for legacy_entry in
        select value from jsonb_array_elements(category_entry.value->'salesOrders') as entries(value)
      loop
        entity_kind := 'sales_order';
        entity_id := legacy_entry->>'id';
        begin
          if jsonb_typeof(legacy_entry) is distinct from 'object'
            or nullif(btrim(legacy_entry->>'id'), '') is null
            or nullif(btrim(legacy_entry->>'customer'), '') is null
            or nullif(legacy_entry->>'orderDate', '') is null
            or legacy_entry->>'currencyCode' !~ '^[A-Z]{3}$'
            or coalesce(legacy_entry->>'status', 'Pending') not in (
              'Pending', 'Confirmed', 'Completed', 'Cancelled'
            )
            or jsonb_typeof(legacy_entry->'lines') is distinct from 'array'
            or jsonb_array_length(legacy_entry->'lines') = 0
            or (
              select count(*) <> count(distinct value->>'itemId')
              from jsonb_array_elements(legacy_entry->'lines') as lines(value)
            )
          then
            raise exception 'Sales order is missing required fields or has invalid lines';
          end if;
          insert into public.sales_orders (
            owner_id, business_category, id, customer_id, customer_name,
            order_date, status, currency_code, source, order_data
          )
          values (
            current_owner, category_id, legacy_entry->>'id',
            nullif(legacy_entry->>'customerId', ''),
            btrim(legacy_entry->>'customer'),
            (legacy_entry->>'orderDate')::date,
            coalesce(legacy_entry->>'status', 'Pending'),
            legacy_entry->>'currencyCode',
            nullif(legacy_entry->>'source', ''),
            legacy_entry
          )
          on conflict do nothing;
          get diagnostics affected_rows = row_count;
          if affected_rows = 0 then
            skipped_count := skipped_count + 1;
            continue;
          end if;

          for legacy_line in
            select value from jsonb_array_elements(legacy_entry->'lines') as lines(value)
          loop
            if nullif(btrim(legacy_line->>'itemId'), '') is null
              or coalesce((legacy_line->>'quantity')::numeric, 0) <= 0
              or coalesce((legacy_line->>'unitPrice')::numeric, -1) < 0
            then
              raise exception 'Sales order contains an invalid line';
            end if;
            select * into item_row
            from public.inventory_items
            where owner_id = current_owner
              and business_category = category_id
              and id = legacy_line->>'itemId';
            if not found then
              raise exception 'Sales order references missing item %', legacy_line->>'itemId';
            end if;
            insert into public.sales_order_lines (
              owner_id, business_category, order_id, item_id, quantity,
              unit_price, item_name_snapshot, sku_snapshot, unit_snapshot
            )
            values (
              current_owner, category_id, legacy_entry->>'id', item_row.id,
              (legacy_line->>'quantity')::numeric,
              (legacy_line->>'unitPrice')::numeric,
              item_row.name, item_row.sku, item_row.unit
            )
            on conflict do nothing;
          end loop;
          imported_count := imported_count + 1;
        exception when others then
          failures := failures || jsonb_build_array(jsonb_build_object(
            'entity', entity_kind, 'category', category_id, 'id', entity_id,
            'sqlstate', sqlstate, 'message', sqlerrm
          ));
        end;
      end loop;
    elsif category_entry.value ? 'salesOrders' then
      failures := failures || jsonb_build_array(jsonb_build_object(
        'entity', 'sales_orders', 'category', category_id,
        'message', 'Sales orders collection is not an array'
      ));
    end if;

    if jsonb_typeof(category_entry.value->'salesReturns') = 'array' then
      for legacy_entry in
        select value from jsonb_array_elements(category_entry.value->'salesReturns') as entries(value)
      loop
        entity_kind := 'sales_return';
        entity_id := legacy_entry->>'id';
        begin
          if nullif(btrim(legacy_entry->>'id'), '') is null
            or nullif(btrim(legacy_entry->>'orderId'), '') is null
            or nullif(legacy_entry->>'date', '') is null
            or jsonb_typeof(legacy_entry->'lines') is distinct from 'array'
            or jsonb_array_length(legacy_entry->'lines') = 0
            or (
              select count(*) <> count(distinct value->>'itemId')
              from jsonb_array_elements(legacy_entry->'lines') as lines(value)
            )
          then
            raise exception 'Sales return is missing required fields or lines';
          end if;
          insert into public.sales_returns (
            owner_id, business_category, id, order_id, return_date, notes, return_data
          )
          values (
            current_owner, category_id, legacy_entry->>'id',
            legacy_entry->>'orderId', (legacy_entry->>'date')::date,
            coalesce(legacy_entry->>'notes', ''), legacy_entry
          )
          on conflict do nothing;
          get diagnostics affected_rows = row_count;
          if affected_rows = 0 then
            skipped_count := skipped_count + 1;
            continue;
          end if;
          select * into order_row
          from public.sales_orders
          where owner_id = current_owner
            and business_category = category_id
            and id = legacy_entry->>'orderId';
          if not found or order_row.status <> 'Completed' then
            raise exception 'Sales returns require an existing completed sales order';
          end if;

          for legacy_line in
            select value from jsonb_array_elements(legacy_entry->'lines') as lines(value)
          loop
            if nullif(btrim(legacy_line->>'itemId'), '') is null
              or coalesce((legacy_line->>'quantity')::numeric, 0) <= 0
            then
              raise exception 'Sales return contains an invalid line';
            end if;
            select * into item_row
            from public.inventory_items
            where owner_id = current_owner
              and business_category = category_id
              and id = legacy_line->>'itemId';
            if not found then raise exception 'Sales return references a missing item'; end if;
            if (legacy_line->>'quantity')::numeric > (
              select coalesce(sum(sold.quantity), 0)
              from public.sales_order_lines as sold
              where sold.owner_id = current_owner
                and sold.business_category = category_id
                and sold.order_id = order_row.id
                and sold.item_id = item_row.id
            ) - (
              select coalesce(sum(returned_line.quantity), 0)
              from public.sales_returns as returned
              join public.sales_return_lines as returned_line
                on returned_line.owner_id = returned.owner_id
                and returned_line.business_category = returned.business_category
                and returned_line.return_id = returned.id
              where returned.owner_id = current_owner
                and returned.business_category = category_id
                and returned.order_id = order_row.id
                and returned_line.item_id = item_row.id
            ) then
              raise exception 'Sales return exceeds the remaining sold quantity';
            end if;
            insert into public.sales_return_lines (
              owner_id, business_category, return_id, item_id, quantity, unit_price
            )
            values (
              current_owner, category_id, legacy_entry->>'id', item_row.id,
              (legacy_line->>'quantity')::numeric,
              coalesce((legacy_line->>'unitPrice')::numeric, (
                select line.unit_price
                from public.sales_order_lines as line
                where line.owner_id = current_owner
                  and line.business_category = category_id
                  and line.order_id = order_row.id
                  and line.item_id = item_row.id
              ))
            )
            on conflict do nothing;
          end loop;
          imported_count := imported_count + 1;
        exception when others then
          failures := failures || jsonb_build_array(jsonb_build_object(
            'entity', entity_kind, 'category', category_id, 'id', entity_id,
            'sqlstate', sqlstate, 'message', sqlerrm
          ));
        end;
      end loop;
    elsif category_entry.value ? 'salesReturns' then
      failures := failures || jsonb_build_array(jsonb_build_object(
        'entity', 'sales_returns', 'category', category_id,
        'message', 'Sales returns collection is not an array'
      ));
    end if;

    if jsonb_typeof(category_entry.value->'purchaseOrders') = 'array' then
      for legacy_entry in
        select value from jsonb_array_elements(category_entry.value->'purchaseOrders') as entries(value)
      loop
        entity_kind := 'purchase_order';
        entity_id := legacy_entry->>'id';
        begin
          if nullif(btrim(legacy_entry->>'id'), '') is null
            or nullif(btrim(legacy_entry->>'supplierId'), '') is null
            or nullif(legacy_entry->>'orderDate', '') is null
            or legacy_entry->>'currencyCode' !~ '^[A-Z]{3}$'
            or coalesce(legacy_entry->>'status', 'Draft') not in (
              'Draft', 'Ordered', 'Partially Received', 'Received', 'Cancelled'
            )
            or jsonb_typeof(legacy_entry->'lines') is distinct from 'array'
            or jsonb_array_length(legacy_entry->'lines') = 0
            or (
              select count(*) <> count(distinct value->>'itemId')
              from jsonb_array_elements(legacy_entry->'lines') as lines(value)
            )
          then
            raise exception 'Purchase order is missing required fields or has invalid lines';
          end if;
          insert into public.purchase_orders (
            owner_id, business_category, id, supplier_id, order_date,
            expected_date, status, currency_code, order_data
          )
          values (
            current_owner, category_id, legacy_entry->>'id', legacy_entry->>'supplierId',
            (legacy_entry->>'orderDate')::date,
            nullif(legacy_entry->>'expectedDate', '')::date,
            coalesce(legacy_entry->>'status', 'Draft'), legacy_entry->>'currencyCode',
            legacy_entry
          )
          on conflict do nothing;
          get diagnostics affected_rows = row_count;
          if affected_rows = 0 then
            skipped_count := skipped_count + 1;
            continue;
          end if;

          for legacy_line in
            select value from jsonb_array_elements(legacy_entry->'lines') as lines(value)
          loop
            if nullif(btrim(legacy_line->>'itemId'), '') is null
              or coalesce((legacy_line->>'quantity')::numeric, 0) <= 0
              or coalesce((legacy_line->>'unitCost')::numeric, -1) < 0
              or coalesce((legacy_line->>'receivedQuantity')::numeric, 0) < 0
              or coalesce((legacy_line->>'receivedQuantity')::numeric, 0) > (legacy_line->>'quantity')::numeric
            then
              raise exception 'Purchase order contains an invalid line';
            end if;
            select * into item_row
            from public.inventory_items
            where owner_id = current_owner
              and business_category = category_id
              and id = legacy_line->>'itemId';
            if not found then raise exception 'Purchase order references a missing item'; end if;
            insert into public.purchase_order_lines (
              owner_id, business_category, order_id, item_id, unit,
              quantity, unit_cost, received_quantity, item_name_snapshot
            )
            values (
              current_owner, category_id, legacy_entry->>'id', item_row.id,
              legacy_line->>'unit', (legacy_line->>'quantity')::numeric,
              (legacy_line->>'unitCost')::numeric,
              coalesce((legacy_line->>'receivedQuantity')::numeric, 0), item_row.name
            )
            on conflict do nothing;
          end loop;
          imported_count := imported_count + 1;
        exception when others then
          failures := failures || jsonb_build_array(jsonb_build_object(
            'entity', entity_kind, 'category', category_id, 'id', entity_id,
            'sqlstate', sqlstate, 'message', sqlerrm
          ));
        end;
      end loop;
    elsif category_entry.value ? 'purchaseOrders' then
      failures := failures || jsonb_build_array(jsonb_build_object(
        'entity', 'purchase_orders', 'category', category_id,
        'message', 'Purchase orders collection is not an array'
      ));
    end if;

    if jsonb_typeof(category_entry.value->'recipes') = 'object' then
      for legacy_recipe in
        select key, value
        from jsonb_each(category_entry.value->'recipes')
      loop
        entity_kind := 'recipe';
        entity_id := legacy_recipe.key;
        begin
          if jsonb_typeof(legacy_recipe.value) is distinct from 'array' then
            raise exception 'Recipe components must be an array';
          end if;
          if (
            select count(*) <> count(distinct value->>'id')
            from jsonb_array_elements(legacy_recipe.value) as components(value)
          ) then
            raise exception 'Recipe component IDs must be unique';
          end if;
          insert into public.recipes (owner_id, business_category, product_item_id)
          values (current_owner, category_id, legacy_recipe.key)
          on conflict do nothing;
          get diagnostics affected_rows = row_count;
          if affected_rows = 0 then
            skipped_count := skipped_count + 1;
            continue;
          end if;
          for legacy_line in
            select value from jsonb_array_elements(legacy_recipe.value) as components(value)
          loop
            if nullif(btrim(legacy_line->>'id'), '') is null
              or nullif(btrim(legacy_line->>'materialId'), '') is null
              or coalesce((legacy_line->>'quantity')::numeric, 0) <= 0
              or legacy_line->>'unit' not in (
                'g', 'kg', 'ml', 'litre', 'pieces', 'packets', 'packs',
                'boxes', 'sets', 'books', 'sheets'
              )
            then
              raise exception 'Recipe contains an invalid component';
            end if;
            insert into public.recipe_components (
              owner_id, business_category, product_item_id, id,
              material_item_id, quantity, unit, component_data
            )
            values (
              current_owner, category_id, legacy_recipe.key, legacy_line->>'id',
              legacy_line->>'materialId', (legacy_line->>'quantity')::numeric,
              legacy_line->>'unit', legacy_line
            )
            on conflict do nothing;
          end loop;
          imported_count := imported_count + 1;
        exception when others then
          failures := failures || jsonb_build_array(jsonb_build_object(
            'entity', entity_kind, 'category', category_id, 'id', entity_id,
            'sqlstate', sqlstate, 'message', sqlerrm
          ));
        end;
      end loop;
    elsif category_entry.value ? 'recipes' then
      failures := failures || jsonb_build_array(jsonb_build_object(
        'entity', 'recipes', 'category', category_id,
        'message', 'Recipes collection is not an object'
      ));
    end if;

    if jsonb_typeof(category_entry.value->'orders') = 'array' then
      for legacy_entry in
        select value from jsonb_array_elements(category_entry.value->'orders') as entries(value)
      loop
        entity_kind := 'production_order';
        entity_id := legacy_entry->>'id';
        begin
          if nullif(btrim(legacy_entry->>'id'), '') is null
            or nullif(btrim(legacy_entry->>'customer'), '') is null
            or nullif(legacy_entry->>'orderDate', '') is null
            or nullif(legacy_entry->>'deliveryDate', '') is null
            or coalesce(legacy_entry->>'status', 'Pending') not in (
              'Pending', 'In Progress', 'Ready', 'Completed', 'Cancelled'
            )
            or jsonb_typeof(legacy_entry->'lines') is distinct from 'array'
            or jsonb_array_length(legacy_entry->'lines') = 0
          then
            raise exception 'Production order is missing required fields or lines';
          end if;
          insert into public.production_orders (
            owner_id, business_category, id, customer_name, order_date,
            delivery_date, status, confirmed, production_recorded, dispatched, order_data
          )
          values (
            current_owner, category_id, legacy_entry->>'id', legacy_entry->>'customer',
            (legacy_entry->>'orderDate')::date, (legacy_entry->>'deliveryDate')::date,
            coalesce(legacy_entry->>'status', 'Pending'),
            coalesce((legacy_entry->>'confirmed')::boolean, false),
            coalesce((legacy_entry->>'productionRecorded')::boolean, false),
            coalesce((legacy_entry->>'dispatched')::boolean, false),
            legacy_entry
          )
          on conflict do nothing;
          get diagnostics affected_rows = row_count;
          if affected_rows = 0 then
            skipped_count := skipped_count + 1;
            continue;
          end if;
          if coalesce((legacy_entry->>'confirmed')::boolean, false)
            and not coalesce((legacy_entry->>'productionRecorded')::boolean, false)
            and coalesce(legacy_entry->>'status', 'Pending') not in ('Cancelled', 'Completed')
            and (
              jsonb_typeof(legacy_entry->'requirements') is distinct from 'array'
              or jsonb_array_length(legacy_entry->'requirements') = 0
              or (
                select count(*) <> count(distinct value->>'materialId')
                from jsonb_array_elements(legacy_entry->'requirements') as lines(value)
              )
            )
          then
            raise exception 'An active confirmed production order needs unique saved material requirements';
          end if;
          for legacy_line in
            select jsonb_build_object(
              'productId', value->>'productId',
              'quantity', sum((value->>'quantity')::numeric)
            ) as value
            from jsonb_array_elements(legacy_entry->'lines') as lines(value)
            group by value->>'productId'
          loop
            if nullif(btrim(legacy_line->>'productId'), '') is null
              or coalesce((legacy_line->>'quantity')::numeric, 0) <= 0
            then
              raise exception 'Production order contains an invalid product line';
            end if;
            select * into item_row
            from public.inventory_items
            where owner_id = current_owner
              and business_category = category_id
              and id = legacy_line->>'productId';
            if not found then raise exception 'Production order references a missing item'; end if;
            insert into public.production_order_lines (
              owner_id, business_category, order_id, product_item_id, quantity,
              product_name_snapshot, unit_snapshot
            )
            values (
              current_owner, category_id, legacy_entry->>'id', item_row.id,
              (legacy_line->>'quantity')::numeric, item_row.name, item_row.unit
            )
            on conflict do nothing;
          end loop;
          if jsonb_typeof(legacy_entry->'requirements') = 'array' then
            for legacy_line in
              select jsonb_build_object(
                'materialId', value->>'materialId',
                'quantity', sum((value->>'quantity')::numeric),
                'unit', max(value->>'unit')
              ) as value
              from jsonb_array_elements(legacy_entry->'requirements') as lines(value)
              group by value->>'materialId'
            loop
              if nullif(btrim(legacy_line->>'materialId'), '') is null
                or coalesce((legacy_line->>'quantity')::numeric, 0) <= 0
              then
                raise exception 'Production order contains an invalid material requirement';
              end if;
              select * into item_row
              from public.inventory_items
              where owner_id = current_owner
                and business_category = category_id
                and id = legacy_line->>'materialId';
              if not found then raise exception 'Production requirement references a missing item'; end if;
              insert into public.production_material_requirements (
                owner_id, business_category, order_id, material_item_id,
                quantity, unit, material_name_snapshot
              )
              values (
                current_owner, category_id, legacy_entry->>'id', item_row.id,
                (legacy_line->>'quantity')::numeric,
                coalesce(legacy_line->>'unit', item_row.unit), item_row.name
              )
              on conflict do nothing;
              if coalesce((legacy_entry->>'confirmed')::boolean, false)
                and not coalesce((legacy_entry->>'productionRecorded')::boolean, false)
                and coalesce(legacy_entry->>'status', 'Pending') not in ('Cancelled', 'Completed')
              then
                select item.quantity into inventory_available
                from public.inventory_items as item
                where item.owner_id = current_owner
                  and item.business_category = category_id
                  and item.id = item_row.id
                for update;
                select coalesce(sum(reservation.quantity), 0) into inventory_reserved
                from public.inventory_reservations as reservation
                where reservation.owner_id = current_owner
                  and reservation.business_category = category_id
                  and reservation.item_id = item_row.id;
                if inventory_available - inventory_reserved < (legacy_line->>'quantity')::numeric then
                  raise exception 'Production reservation exceeds available stock for item %', item_row.id;
                end if;
                insert into public.inventory_reservations (
                  owner_id, business_category, source_type, source_id, item_id, quantity
                )
                values (
                  current_owner, category_id, 'production', legacy_entry->>'id',
                  item_row.id, (legacy_line->>'quantity')::numeric
                )
                on conflict do nothing;
              end if;
            end loop;
          end if;
          imported_count := imported_count + 1;
        exception when others then
          failures := failures || jsonb_build_array(jsonb_build_object(
            'entity', entity_kind, 'category', category_id, 'id', entity_id,
            'sqlstate', sqlstate, 'message', sqlerrm
          ));
        end;
      end loop;
    elsif category_entry.value ? 'orders' then
      failures := failures || jsonb_build_array(jsonb_build_object(
        'entity', 'production_orders', 'category', category_id,
        'message', 'Production orders collection is not an array'
      ));
    end if;

    if jsonb_typeof(category_entry.value->'expenses') = 'array' then
      for legacy_entry in
        select value from jsonb_array_elements(category_entry.value->'expenses') as entries(value)
      loop
        entity_kind := 'expense';
        entity_id := legacy_entry->>'id';
        begin
          if nullif(btrim(legacy_entry->>'id'), '') is null
            or nullif(btrim(legacy_entry->>'description'), '') is null
            or nullif(legacy_entry->>'date', '') is null
            or coalesce((legacy_entry->>'amount')::numeric, 0) <= 0
            or legacy_entry->>'currencyCode' !~ '^[A-Z]{3}$'
          then
            raise exception 'Expense is missing required fields or has an invalid amount';
          end if;
          insert into public.expenses (
            owner_id, business_category, id, description, expense_category,
            expense_date, amount, currency_code, expense_data
          )
          values (
            current_owner, category_id, legacy_entry->>'id',
            btrim(legacy_entry->>'description'),
            coalesce(nullif(legacy_entry->>'category', ''), 'Other'),
            (legacy_entry->>'date')::date, (legacy_entry->>'amount')::numeric,
            legacy_entry->>'currencyCode', legacy_entry
          )
          on conflict do nothing;
          get diagnostics affected_rows = row_count;
          if affected_rows = 1 then imported_count := imported_count + 1;
          else skipped_count := skipped_count + 1; end if;
        exception when others then
          failures := failures || jsonb_build_array(jsonb_build_object(
            'entity', entity_kind, 'category', category_id, 'id', entity_id,
            'sqlstate', sqlstate, 'message', sqlerrm
          ));
        end;
      end loop;
    elsif category_entry.value ? 'expenses' then
      failures := failures || jsonb_build_array(jsonb_build_object(
        'entity', 'expenses', 'category', category_id,
        'message', 'Expenses collection is not an array'
      ));
    end if;

    if jsonb_typeof(category_entry.value->'transactions') = 'array' then
      for legacy_entry in
        select value from jsonb_array_elements(category_entry.value->'transactions') as entries(value)
      loop
        entity_kind := 'inventory_movement';
        entity_id := legacy_entry->>'id';
        begin
          if nullif(btrim(legacy_entry->>'itemId'), '') is null
            or nullif(legacy_entry->>'date', '') is null
            or nullif(btrim(legacy_entry->>'type'), '') is null
            or jsonb_typeof(legacy_entry->'quantity') is distinct from 'number'
            or coalesce((legacy_entry->>'quantity')::numeric, 0) < 0
            or jsonb_typeof(legacy_entry->'balance') is distinct from 'number'
            or coalesce((legacy_entry->>'balance')::numeric, -1) < 0
          then
            raise exception 'Inventory movement is missing required fields or has an invalid quantity';
          end if;
          if (legacy_entry->>'quantity')::numeric = 0
            or legacy_entry->>'type' = 'Location transfer'
          then
            skipped_count := skipped_count + 1;
            warnings := warnings || jsonb_build_array(jsonb_build_object(
              'entity', entity_kind, 'category', category_id, 'id', entity_id,
              'message', case
                when legacy_entry->>'type' = 'Location transfer'
                  then 'Location transfer history is represented separately and was not imported as a stock delta'
                else 'Zero-quantity history was retained in the legacy workspace'
              end
            ));
            continue;
          end if;
          select * into item_row
          from public.inventory_items
          where owner_id = current_owner
            and business_category = category_id
            and id = legacy_entry->>'itemId';
          if not found then raise exception 'Inventory movement references a missing item'; end if;
          movement_delta := (legacy_entry->>'quantity')::numeric;
          if legacy_entry ? 'delta' then
            movement_delta := (legacy_entry->>'delta')::numeric;
          elsif legacy_entry->>'type' in (
            'Stock Out', 'Production usage', 'Order dispatch',
            'Sales fulfillment', 'Purchase cancellation reversal'
          ) then
            movement_delta := -movement_delta;
          end if;
          if movement_delta = 0 then
            raise exception 'Zero-delta history records cannot be represented as inventory movements';
          end if;
          stable_uuid := md5(current_owner::text || ':' || category_id || ':' || coalesce(entity_id, legacy_entry::text))::uuid;
          insert into public.inventory_movements (
            owner_id, business_category, id, item_id, movement_date,
            movement_type, delta, reason, balance_after, item_name_snapshot,
            sku_snapshot, unit_snapshot, currency_code, unit_cost, movement_data
          )
          values (
            current_owner, category_id, stable_uuid, item_row.id,
            (legacy_entry->>'date')::date, legacy_entry->>'type',
            movement_delta, coalesce(legacy_entry->>'reason', ''),
            (legacy_entry->>'balance')::numeric, item_row.name, item_row.sku,
            item_row.unit, nullif(legacy_entry->>'currencyCode', ''),
            nullif(legacy_entry->>'cost', '')::numeric, legacy_entry
          )
          on conflict do nothing;
          get diagnostics affected_rows = row_count;
          if affected_rows = 1 then imported_count := imported_count + 1;
          else skipped_count := skipped_count + 1; end if;
        exception when others then
          failures := failures || jsonb_build_array(jsonb_build_object(
            'entity', entity_kind, 'category', category_id, 'id', entity_id,
            'sqlstate', sqlstate, 'message', sqlerrm
          ));
        end;
      end loop;
    elsif category_entry.value ? 'transactions' then
      failures := failures || jsonb_build_array(jsonb_build_object(
        'entity', 'inventory_movements', 'category', category_id,
        'message', 'Inventory history collection is not an array'
      ));
    end if;

    if jsonb_typeof(category_entry.value->'activityHistory') = 'array' then
      for legacy_entry in
        select value from jsonb_array_elements(category_entry.value->'activityHistory') as entries(value)
      loop
        entity_kind := 'activity_event';
        entity_id := legacy_entry->>'id';
        begin
          if legacy_entry->>'category' not in (
            'inventory', 'sales', 'purchases', 'production',
            'recipes', 'planner', 'settings', 'backup'
          ) or nullif(btrim(legacy_entry->>'action'), '') is null
            or nullif(btrim(legacy_entry->>'description'), '') is null
          then
            raise exception 'Activity record has an invalid category or missing text';
          end if;
          stable_uuid := md5(current_owner::text || ':' || category_id || ':' || coalesce(entity_id, legacy_entry::text))::uuid;
          insert into public.activity_events (
            owner_id, business_category, id, event_category, action,
            description, entity_type, entity_id, metadata, occurred_at
          )
          values (
            current_owner, category_id, stable_uuid, legacy_entry->>'category',
            legacy_entry->>'action', legacy_entry->>'description',
            nullif(legacy_entry->>'entityType', ''),
            nullif(legacy_entry->>'entityId', ''),
            legacy_entry,
            coalesce(nullif(legacy_entry->>'timestamp', '')::timestamptz, now())
          )
          on conflict do nothing;
          get diagnostics affected_rows = row_count;
          if affected_rows = 1 then imported_count := imported_count + 1;
          else skipped_count := skipped_count + 1; end if;
        exception when others then
          failures := failures || jsonb_build_array(jsonb_build_object(
            'entity', entity_kind, 'category', category_id, 'id', entity_id,
            'sqlstate', sqlstate, 'message', sqlerrm
          ));
        end;
      end loop;
    elsif category_entry.value ? 'activityHistory' then
      failures := failures || jsonb_build_array(jsonb_build_object(
        'entity', 'activity_history', 'category', category_id,
        'message', 'Activity history collection is not an array'
      ));
    end if;

    if jsonb_typeof(category_entry.value->'stockTransfers') = 'array' then
      for legacy_entry in
        select value from jsonb_array_elements(category_entry.value->'stockTransfers') as entries(value)
      loop
        entity_kind := 'inventory_transfer';
        entity_id := legacy_entry->>'id';
        begin
          if nullif(btrim(legacy_entry->>'itemId'), '') is null
            or nullif(btrim(legacy_entry->>'fromName'), '') is null
            or nullif(btrim(legacy_entry->>'toName'), '') is null
            or legacy_entry->>'fromName' = legacy_entry->>'toName'
            or nullif(legacy_entry->>'date', '') is null
            or coalesce((legacy_entry->>'quantity')::numeric, 0) <= 0
          then
            raise exception 'Inventory transfer is missing required fields or has an invalid quantity';
          end if;

          select item.id into legacy_item_id
          from public.inventory_items as item
          where item.owner_id = current_owner
            and item.business_category = category_id
            and item.id = legacy_entry->>'itemId';
          if legacy_item_id is null then raise exception 'Inventory transfer references a missing item'; end if;

          select location.id into legacy_location_id
          from public.locations as location
          where location.owner_id = current_owner
            and location.business_category = category_id
            and lower(location.name) = lower(legacy_entry->>'fromName')
          limit 1;
          if legacy_location_id is null then raise exception 'Inventory transfer source location is missing'; end if;
          if not exists (
            select 1
            from public.locations as location
            where location.owner_id = current_owner
              and location.business_category = category_id
              and lower(location.name) = lower(legacy_entry->>'toName')
          ) then
            raise exception 'Inventory transfer destination location is missing';
          end if;
          stable_uuid := md5(current_owner::text || ':' || category_id || ':' || coalesce(entity_id, legacy_entry::text))::uuid;
          insert into public.inventory_transfers (
            owner_id, business_category, id, item_id, from_location_id,
            to_location_id, quantity, transfer_date, notes
          )
          select
            current_owner,
            category_id,
            stable_uuid,
            legacy_item_id,
            legacy_location_id,
            location.id,
            (legacy_entry->>'quantity')::numeric,
            (legacy_entry->>'date')::date,
            coalesce(legacy_entry->>'notes', '')
          from public.locations as location
          where location.owner_id = current_owner
            and location.business_category = category_id
            and lower(location.name) = lower(legacy_entry->>'toName')
          limit 1
          on conflict do nothing;
          get diagnostics affected_rows = row_count;
          if affected_rows = 1 then imported_count := imported_count + 1;
          else skipped_count := skipped_count + 1; end if;
        exception when others then
          failures := failures || jsonb_build_array(jsonb_build_object(
            'entity', entity_kind, 'category', category_id, 'id', entity_id,
            'sqlstate', sqlstate, 'message', sqlerrm
          ));
        end;
      end loop;
    elsif category_entry.value ? 'stockTransfers' then
      failures := failures || jsonb_build_array(jsonb_build_object(
        'entity', 'inventory_transfers', 'category', category_id,
        'message', 'Stock transfers collection is not an array'
      ));
    end if;
  end loop;

  report_payload := jsonb_build_object(
    'status', case when jsonb_array_length(failures) = 0 then 'complete' else 'partial' end,
    'sourceRevision', legacy_workspace.revision,
    'importedRecords', imported_count,
    'alreadyPresentRecords', skipped_count,
    'failureCount', jsonb_array_length(failures),
    'failures', failures,
    'warnings', warnings,
    'retainedInLegacyOnly', jsonb_build_array('plannerScenarios', 'gstSettings'),
    'legacyWorkspaceRetained', true
  );

  insert into public.normalized_backfill_runs (
    owner_id, source_revision, status, attempts, report, updated_at
  )
  values (
    current_owner, legacy_workspace.revision,
    case when jsonb_array_length(failures) = 0 then 'complete' else 'partial' end,
    1, report_payload, now()
  )
  on conflict (owner_id) do update
  set source_revision = excluded.source_revision,
      status = excluded.status,
      attempts = public.normalized_backfill_runs.attempts + 1,
      report = excluded.report,
      updated_at = now()
  returning report into stored_report;

  return stored_report;
end;
$$;

revoke all on function public.backfill_my_legacy_workspace() from public, anon;
grant execute on function public.backfill_my_legacy_workspace() to authenticated;
