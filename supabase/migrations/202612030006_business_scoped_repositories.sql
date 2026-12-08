create table if not exists public.businesses (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  name text not null check (length(btrim(name)) > 0),
  business_type text not null default '',
  profile jsonb not null default '{}'::jsonb check (jsonb_typeof(profile) = 'object'),
  is_default boolean not null default false,
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, id)
);

create unique index if not exists businesses_one_default_per_owner
  on public.businesses (owner_id)
  where is_default and archived_at is null;

alter table public.businesses enable row level security;
drop policy if exists businesses_owner_read on public.businesses;
create policy businesses_owner_read
  on public.businesses for select to authenticated
  using (owner_id = (select auth.uid()));
grant select on public.businesses to authenticated;

create table if not exists public.inventory_categories (
  owner_id uuid not null references auth.users (id) on delete cascade,
  business_id uuid not null,
  business_category text not null check (business_category in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  )),
  id text not null,
  name text not null check (length(btrim(name)) > 0),
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_id, business_category, business_id, id),
  foreign key (owner_id, business_id)
    references public.businesses (owner_id, id)
    on delete restrict
);
create unique index if not exists inventory_categories_business_name_unique
  on public.inventory_categories (owner_id, business_id, business_category, lower(btrim(name)))
  where archived_at is null;

alter table public.inventory_categories enable row level security;
drop policy if exists inventory_categories_owner_access on public.inventory_categories;
create policy inventory_categories_owner_access
  on public.inventory_categories for all to authenticated
  using (
    owner_id = (select auth.uid())
    and exists (
      select 1 from public.businesses
      where businesses.owner_id = inventory_categories.owner_id
        and businesses.id = inventory_categories.business_id
        and businesses.archived_at is null
    )
  )
  with check (
    owner_id = (select auth.uid())
    and exists (
      select 1 from public.businesses
      where businesses.owner_id = inventory_categories.owner_id
        and businesses.id = inventory_categories.business_id
        and businesses.archived_at is null
    )
  );
grant select, insert, update, delete on public.inventory_categories to authenticated;
alter table public.locations add column if not exists archived_at timestamptz;

with existing_owners as (
  select owner_id from public.business_profiles
  union select owner_id from public.business_workspaces
  union select owner_id from public.inventory_items
  union select owner_id from public.inventory_movements
  union select owner_id from public.inventory_reservations
  union select owner_id from public.customers
  union select owner_id from public.suppliers
  union select owner_id from public.locations
  union select owner_id from public.sales_orders
  union select owner_id from public.sales_order_lines
  union select owner_id from public.sales_returns
  union select owner_id from public.sales_return_lines
  union select owner_id from public.purchase_orders
  union select owner_id from public.purchase_order_lines
  union select owner_id from public.recipes
  union select owner_id from public.recipe_components
  union select owner_id from public.production_orders
  union select owner_id from public.production_order_lines
  union select owner_id from public.production_material_requirements
  union select owner_id from public.production_material_usages
  union select owner_id from public.inventory_transfers
  union select owner_id from public.expenses
  union select owner_id from public.activity_events
  union select owner_id from public.idempotency_records
  union select owner_id from public.normalized_backfill_runs
)
insert into public.businesses (owner_id, name, business_type, profile, is_default)
select
  existing_owners.owner_id,
  coalesce(
    nullif(btrim(workspace.application_data->'organization'->>'organizationName'), ''),
    nullif(btrim(profile.profile->'organization'->>'organizationName'), ''),
    'My Business'
  ),
  coalesce(
    nullif(btrim(workspace.application_data->'organization'->>'businessType'), ''),
    nullif(btrim(profile.profile->'organization'->>'businessType'), ''),
    ''
  ),
  coalesce(
    workspace.application_data->'organization',
    profile.profile->'organization',
    '{}'::jsonb
  ),
  true
from existing_owners
left join public.business_workspaces as workspace
  on workspace.owner_id = existing_owners.owner_id
left join public.business_profiles as profile
  on profile.owner_id = existing_owners.owner_id
where not exists (
  select 1
  from public.businesses as existing
  where existing.owner_id = existing_owners.owner_id
    and existing.is_default
    and existing.archived_at is null
);

do $$
declare
  table_name text;
  table_names constant text[] := array[
    'inventory_items',
    'inventory_movements',
    'inventory_reservations',
    'customers',
    'suppliers',
    'locations',
    'sales_orders',
    'sales_order_lines',
    'sales_returns',
    'sales_return_lines',
    'purchase_orders',
    'purchase_order_lines',
    'recipes',
    'recipe_components',
    'production_orders',
    'production_order_lines',
    'production_material_requirements',
    'production_material_usages',
    'inventory_transfers',
    'expenses',
    'activity_events',
    'idempotency_records'
  ];
  constraint_name text;
begin
  foreach table_name in array table_names loop
    execute format('alter table public.%I add column if not exists business_id uuid', table_name);
    execute format(
      'update public.%I as record set business_id = business.id from public.businesses as business where record.owner_id = business.owner_id and business.is_default and business.archived_at is null and record.business_id is null',
      table_name
    );
    execute format('alter table public.%I alter column business_id set not null', table_name);
    if table_name = 'idempotency_records' then
      execute format('create index if not exists %I on public.%I (owner_id, business_id)', table_name || '_business_scope_idx', table_name);
    else
      execute format('create index if not exists %I on public.%I (owner_id, business_id, business_category)', table_name || '_business_scope_idx', table_name);
    end if;

    constraint_name := table_name || '_business_owner_fk';
    if not exists (
      select 1 from pg_constraint where conname = constraint_name
    ) then
      execute format(
        'alter table public.%I add constraint %I foreign key (owner_id, business_id) references public.businesses (owner_id, id) on delete restrict',
        table_name, constraint_name
      );
    end if;
    execute format('drop policy if exists %I on public.%I', table_name || '_owner_access', table_name);
    execute format(
      'create policy %I on public.%I for all to authenticated using (owner_id = (select auth.uid()) and exists (select 1 from public.businesses where businesses.owner_id = %I.owner_id and businesses.id = %I.business_id and businesses.archived_at is null)) with check (owner_id = (select auth.uid()) and exists (select 1 from public.businesses where businesses.owner_id = %I.owner_id and businesses.id = %I.business_id and businesses.archived_at is null))',
      table_name || '_owner_access', table_name, table_name, table_name, table_name, table_name
    );
  end loop;
end;
$$;

alter table public.inventory_categories
  add constraint inventory_categories_business_owner_fk
  foreign key (owner_id, business_id)
  references public.businesses (owner_id, id)
  on delete restrict;

alter table public.locations add column if not exists archived_at timestamptz;
drop index if exists public.inventory_items_owner_sku_unique;
create unique index inventory_items_business_sku_unique
  on public.inventory_items (owner_id, business_id, business_category, lower(btrim(sku)))
  where archived_at is null;
drop index if exists public.customers_owner_name_unique;
create unique index customers_business_name_unique
  on public.customers (owner_id, business_id, business_category, lower(btrim(name)))
  where archived_at is null;
drop index if exists public.suppliers_owner_name_unique;
create unique index suppliers_business_name_unique
  on public.suppliers (owner_id, business_id, business_category, lower(btrim(name)))
  where archived_at is null;
drop index if exists public.locations_owner_name_unique;
drop index if exists public.locations_business_name_unique;
create unique index locations_business_name_unique
  on public.locations (owner_id, business_id, business_category, lower(btrim(name)))
  where archived_at is null;

create unique index if not exists inventory_items_business_key_unique
  on public.inventory_items (owner_id, business_category, business_id, id);
create unique index if not exists inventory_items_business_unit_key_unique
  on public.inventory_items (owner_id, business_category, business_id, id, unit);
create unique index if not exists customers_business_key_unique
  on public.customers (owner_id, business_category, business_id, id);
create unique index if not exists suppliers_business_key_unique
  on public.suppliers (owner_id, business_category, business_id, id);
create unique index if not exists locations_business_key_unique
  on public.locations (owner_id, business_category, business_id, id);
create unique index if not exists sales_orders_business_key_unique
  on public.sales_orders (owner_id, business_category, business_id, id);
create unique index if not exists sales_returns_business_key_unique
  on public.sales_returns (owner_id, business_category, business_id, id);
create unique index if not exists purchase_orders_business_key_unique
  on public.purchase_orders (owner_id, business_category, business_id, id);
create unique index if not exists recipes_business_key_unique
  on public.recipes (owner_id, business_category, business_id, product_item_id);
create unique index if not exists production_orders_business_key_unique
  on public.production_orders (owner_id, business_category, business_id, id);

alter table public.sales_orders
  add constraint sales_orders_business_customer_fk
  foreign key (owner_id, business_category, business_id, customer_id)
  references public.customers (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.sales_order_lines
  add constraint sales_order_lines_business_order_fk
  foreign key (owner_id, business_category, business_id, order_id)
  references public.sales_orders (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.sales_order_lines
  add constraint sales_order_lines_business_item_fk
  foreign key (owner_id, business_category, business_id, item_id)
  references public.inventory_items (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.sales_returns
  add constraint sales_returns_business_order_fk
  foreign key (owner_id, business_category, business_id, order_id)
  references public.sales_orders (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.sales_return_lines
  add constraint sales_return_lines_business_return_fk
  foreign key (owner_id, business_category, business_id, return_id)
  references public.sales_returns (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.sales_return_lines
  add constraint sales_return_lines_business_item_fk
  foreign key (owner_id, business_category, business_id, item_id)
  references public.inventory_items (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.purchase_orders
  add constraint purchase_orders_business_supplier_fk
  foreign key (owner_id, business_category, business_id, supplier_id)
  references public.suppliers (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.purchase_order_lines
  add constraint purchase_order_lines_business_order_fk
  foreign key (owner_id, business_category, business_id, order_id)
  references public.purchase_orders (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.purchase_order_lines
  add constraint purchase_order_lines_business_item_fk
  foreign key (owner_id, business_category, business_id, item_id, unit)
  references public.inventory_items (owner_id, business_category, business_id, id, unit)
  on update restrict
  on delete restrict;
alter table public.recipes
  add constraint recipes_business_product_fk
  foreign key (owner_id, business_category, business_id, product_item_id)
  references public.inventory_items (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.recipe_components
  add constraint recipe_components_business_recipe_fk
  foreign key (owner_id, business_category, business_id, product_item_id)
  references public.recipes (owner_id, business_category, business_id, product_item_id)
  on delete restrict;
alter table public.recipe_components
  add constraint recipe_components_business_material_fk
  foreign key (owner_id, business_category, business_id, material_item_id)
  references public.inventory_items (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.production_order_lines
  add constraint production_order_lines_business_order_fk
  foreign key (owner_id, business_category, business_id, order_id)
  references public.production_orders (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.production_order_lines
  add constraint production_order_lines_business_product_fk
  foreign key (owner_id, business_category, business_id, product_item_id)
  references public.inventory_items (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.production_material_requirements
  add constraint production_material_requirements_business_order_fk
  foreign key (owner_id, business_category, business_id, order_id)
  references public.production_orders (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.production_material_requirements
  add constraint production_material_requirements_business_item_fk
  foreign key (owner_id, business_category, business_id, material_item_id)
  references public.inventory_items (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.inventory_reservations
  add constraint inventory_reservations_business_order_fk
  foreign key (owner_id, business_category, business_id, source_id)
  references public.production_orders (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.inventory_reservations
  add constraint inventory_reservations_business_item_fk
  foreign key (owner_id, business_category, business_id, item_id)
  references public.inventory_items (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.production_material_usages
  add constraint production_material_usages_business_order_fk
  foreign key (owner_id, business_category, business_id, order_id)
  references public.production_orders (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.production_material_usages
  add constraint production_material_usages_business_item_fk
  foreign key (owner_id, business_category, business_id, material_item_id)
  references public.inventory_items (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.inventory_movements
  add constraint inventory_movements_business_item_fk
  foreign key (owner_id, business_category, business_id, item_id)
  references public.inventory_items (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.inventory_transfers
  add constraint inventory_transfers_business_item_fk
  foreign key (owner_id, business_category, business_id, item_id)
  references public.inventory_items (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.inventory_transfers
  add constraint inventory_transfers_business_from_location_fk
  foreign key (owner_id, business_category, business_id, from_location_id)
  references public.locations (owner_id, business_category, business_id, id)
  on delete restrict;
alter table public.inventory_transfers
  add constraint inventory_transfers_business_to_location_fk
  foreign key (owner_id, business_category, business_id, to_location_id)
  references public.locations (owner_id, business_category, business_id, id)
  on delete restrict;

create or replace function public.set_normalized_business_scope()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  requested_business uuid;
begin
  requested_business := nullif(current_setting('app.active_business_id', true), '')::uuid;
  if auth.uid() is not null and new.owner_id <> auth.uid() then
    raise exception 'Record owner must match the authenticated account';
  end if;
  if tg_op = 'UPDATE' and (
    new.owner_id is distinct from old.owner_id
    or new.business_id is distinct from old.business_id
    or (
      requested_business is not null
      and old.business_id is distinct from requested_business
    )
  ) then
    raise exception 'A record cannot be moved between owners or businesses';
  end if;

  if requested_business is not null then
    new.business_id := requested_business;
  elsif new.business_id is null then
    select business.id into new.business_id
    from public.businesses as business
    where business.owner_id = new.owner_id
      and business.is_default
      and business.archived_at is null;
  end if;

  if new.business_id is null or not exists (
    select 1
    from public.businesses as business
    where business.owner_id = new.owner_id
      and business.id = new.business_id
      and business.archived_at is null
  ) then
    raise exception 'An active business owned by this account is required';
  end if;
  return new;
end;
$$;

do $$
declare
  table_name text;
  table_names constant text[] := array[
    'inventory_items', 'inventory_movements', 'inventory_reservations',
    'customers', 'suppliers', 'locations', 'sales_orders', 'sales_order_lines',
    'sales_returns', 'sales_return_lines', 'purchase_orders', 'purchase_order_lines',
    'recipes', 'recipe_components', 'production_orders', 'production_order_lines',
    'production_material_requirements', 'production_material_usages',
    'inventory_transfers', 'expenses', 'activity_events', 'idempotency_records'
  ];
begin
  foreach table_name in array table_names loop
    execute format(
      'create trigger %I before insert or update on public.%I for each row execute function public.set_normalized_business_scope()',
      table_name || '_business_scope_trigger', table_name
    );
  end loop;
  execute 'create trigger inventory_categories_business_scope_trigger before insert or update on public.inventory_categories for each row execute function public.set_normalized_business_scope()';
end;
$$;

create or replace function public.assert_my_business(
  p_business_id uuid,
  p_business_category text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'Authentication is required';
  end if;
  if p_business_category is null or p_business_category not in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  ) then
    raise exception 'Business category is invalid';
  end if;
  if not exists (
    select 1 from public.businesses
    where owner_id = auth.uid()
      and id = p_business_id
      and archived_at is null
  ) then
    raise exception 'Business was not found or is archived';
  end if;
end;
$$;

create or replace function public.create_my_business(
  p_name text,
  p_business_type text default '',
  p_profile jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  business_row public.businesses%rowtype;
begin
  if auth.uid() is null then raise exception 'Authentication is required'; end if;
  if p_name is null or length(btrim(p_name)) = 0
    or jsonb_typeof(p_profile) is distinct from 'object'
  then
    raise exception 'Business name and profile are required';
  end if;
  perform 1 from auth.users where id = auth.uid() for update;
  insert into public.businesses (owner_id, name, business_type, profile, is_default)
  values (
    auth.uid(), btrim(p_name), coalesce(btrim(p_business_type), ''), p_profile,
    not exists (
      select 1 from public.businesses
      where owner_id = auth.uid() and archived_at is null
    )
  )
  returning * into business_row;
  return to_jsonb(business_row);
end;
$$;

create or replace function public.update_my_business(
  p_business_id uuid,
  p_name text,
  p_business_type text,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  business_row public.businesses%rowtype;
begin
  if auth.uid() is null then raise exception 'Authentication is required'; end if;
  if p_name is null or length(btrim(p_name)) = 0
    or jsonb_typeof(p_profile) is distinct from 'object'
  then
    raise exception 'Business name and profile are required';
  end if;
  update public.businesses
  set name = btrim(p_name),
      business_type = coalesce(btrim(p_business_type), ''),
      profile = p_profile,
      updated_at = now()
  where owner_id = auth.uid()
    and id = p_business_id
    and archived_at is null
  returning * into business_row;
  if not found then raise exception 'Business was not found'; end if;
  return to_jsonb(business_row);
end;
$$;

create or replace function public.archive_my_business(p_business_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  business_row public.businesses%rowtype;
  replacement_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication is required'; end if;
  perform 1 from auth.users where id = auth.uid() for update;
  select * into business_row
  from public.businesses
  where owner_id = auth.uid() and id = p_business_id and archived_at is null
  for update;
  if not found then raise exception 'Business was not found'; end if;
  if not exists (
    select 1 from public.businesses
    where owner_id = auth.uid() and archived_at is null and id <> p_business_id
  ) then
    raise exception 'Create or retain another active business before archiving the last one';
  end if;
  update public.businesses
  set archived_at = now(), is_default = false, updated_at = now()
  where owner_id = auth.uid() and id = p_business_id;
  if business_row.is_default then
    select id into replacement_id
    from public.businesses
    where owner_id = auth.uid() and archived_at is null and id <> p_business_id
    order by created_at, id
    limit 1;
    update public.businesses set is_default = true, updated_at = now()
    where owner_id = auth.uid() and id = replacement_id;
  end if;
  return to_jsonb(business_row) || jsonb_build_object('archived_at', now());
end;
$$;

create or replace function public.restore_my_business(p_business_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  business_row public.businesses%rowtype;
begin
  if auth.uid() is null then raise exception 'Authentication is required'; end if;
  perform 1 from auth.users where id = auth.uid() for update;
  update public.businesses
  set archived_at = null,
      is_default = not exists (
        select 1 from public.businesses
        where owner_id = auth.uid() and is_default and archived_at is null
      ),
      updated_at = now()
  where owner_id = auth.uid() and id = p_business_id and archived_at is not null
  returning * into business_row;
  if not found then raise exception 'Archived business was not found'; end if;
  return to_jsonb(business_row);
end;
$$;

create or replace function public.save_my_business_inventory_item(
  p_business_id uuid,
  p_business_category text,
  p_item jsonb,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  item_id text;
  existing_item public.inventory_items%rowtype;
  saved_item public.inventory_items%rowtype;
  requested_quantity numeric(20, 6);
  previous_quantity numeric(20, 6) := 0;
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  if jsonb_typeof(p_item) is distinct from 'object'
    or p_idempotency_key is null or length(btrim(p_idempotency_key)) = 0
  then
    raise exception 'Inventory item must be an object';
  end if;
  item_id := nullif(btrim(p_item->>'id'), '');
  if item_id is null
    or nullif(btrim(p_item->>'name'), '') is null
    or nullif(btrim(p_item->>'sku'), '') is null
    or p_item->>'type' not in ('Raw Material', 'Finished Product', 'Resale Product', 'Packaging & Supplies')
    or nullif(btrim(p_item->>'unit'), '') is null
    or coalesce((p_item->>'reorderLevel')::numeric, 0) < 0
  then
    raise exception 'Inventory item is missing required fields or has invalid values';
  end if;
  requested_quantity := coalesce(nullif(p_item->>'quantity', '')::numeric, 0);
  if requested_quantity < 0 then
    raise exception 'Inventory quantity cannot be negative';
  end if;

  select * into existing_item
  from public.inventory_items
  where owner_id = auth.uid()
    and business_category = p_business_category
    and id = item_id
  for update;
  if found and existing_item.business_id <> p_business_id then
    raise exception 'Inventory item ID belongs to another business';
  end if;
  if found then previous_quantity := existing_item.quantity; end if;

  perform set_config('app.active_business_id', p_business_id::text, true);
  if existing_item.id is null then
    insert into public.inventory_items (
      owner_id, business_category, id, name, sku, item_type, category,
      quantity, unit, cost_per_unit, currency_code, selling_price,
      selling_price_currency_code, reorder_level, item_data
    )
    values (
      auth.uid(), p_business_category, item_id, btrim(p_item->>'name'),
      btrim(p_item->>'sku'), p_item->>'type', coalesce(p_item->>'category', ''),
      0, p_item->>'unit', nullif(p_item->>'costPerUnit', '')::numeric,
      nullif(p_item->>'currencyCode', ''), nullif(p_item->>'sellingPrice', '')::numeric,
      nullif(p_item->>'sellingPriceCurrencyCode', ''),
      coalesce(nullif(p_item->>'reorderLevel', '')::numeric, 0),
      jsonb_set(p_item, '{quantity}', '0'::jsonb, true)
    )
    returning * into saved_item;
  else
    update public.inventory_items
    set name = btrim(p_item->>'name'),
        sku = btrim(p_item->>'sku'),
        item_type = p_item->>'type',
        category = coalesce(p_item->>'category', ''),
        unit = p_item->>'unit',
        cost_per_unit = nullif(p_item->>'costPerUnit', '')::numeric,
        currency_code = nullif(p_item->>'currencyCode', ''),
        selling_price = nullif(p_item->>'sellingPrice', '')::numeric,
        selling_price_currency_code = nullif(p_item->>'sellingPriceCurrencyCode', ''),
        reorder_level = coalesce(nullif(p_item->>'reorderLevel', '')::numeric, 0),
        item_data = jsonb_set(p_item, '{quantity}', to_jsonb(existing_item.quantity), true),
        updated_at = now()
    where owner_id = auth.uid()
      and business_id = p_business_id
      and business_category = p_business_category
      and id = item_id
    returning * into saved_item;
  end if;

  if requested_quantity <> previous_quantity then
    perform public.record_my_inventory_movement(
      p_business_category,
      item_id,
      requested_quantity - previous_quantity,
      case when existing_item.id is null then 'Opening stock' else 'Stock adjustment' end,
      case when existing_item.id is null then 'Opening balance' else 'Quantity adjusted while editing item' end,
      current_date,
      p_business_id::text || ':' || p_idempotency_key,
      'Stock balance was changed through the inventory item form'
    );
    select * into saved_item
    from public.inventory_items
    where owner_id = auth.uid()
      and business_id = p_business_id
      and business_category = p_business_category
      and id = item_id;
  end if;
  return to_jsonb(saved_item);
end;
$$;

create or replace function public.archive_my_business_inventory_item(
  p_business_id uuid,
  p_business_category text,
  p_item_id text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  item_row public.inventory_items%rowtype;
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  update public.inventory_items
  set archived_at = coalesce(archived_at, now()), updated_at = now()
  where owner_id = auth.uid()
    and business_id = p_business_id
    and business_category = p_business_category
    and id = p_item_id
  returning * into item_row;
  if not found then raise exception 'Inventory item was not found in this business'; end if;
  return to_jsonb(item_row);
end;
$$;

create or replace function public.save_my_business_expense(
  p_business_id uuid,
  p_business_category text,
  p_expense jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  expense_id text;
  expense_date date;
  expense_row public.expenses%rowtype;
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  if jsonb_typeof(p_expense) is distinct from 'object' then
    raise exception 'Expense must be an object';
  end if;
  expense_id := nullif(btrim(p_expense->>'id'), '');
  if expense_id is null
    or nullif(btrim(p_expense->>'description'), '') is null
    or coalesce((p_expense->>'amount')::numeric, 0) <= 0
    or p_expense->>'currencyCode' !~ '^[A-Z]{3}$'
  then
    raise exception 'Expense is missing required fields or has invalid values';
  end if;
  begin
    expense_date := (p_expense->>'date')::date;
  exception when others then
    raise exception 'Expense date is invalid';
  end;
  if expense_date is null then raise exception 'Expense date is invalid'; end if;

  select * into expense_row
  from public.expenses
  where owner_id = auth.uid()
    and business_category = p_business_category
    and id = expense_id
  for update;
  if found and expense_row.business_id <> p_business_id then
    raise exception 'Expense ID belongs to another business';
  end if;
  perform set_config('app.active_business_id', p_business_id::text, true);
  insert into public.expenses (
    owner_id, business_category, id, description, expense_category,
    expense_date, amount, currency_code, expense_data
  )
  values (
    auth.uid(), p_business_category, expense_id, btrim(p_expense->>'description'),
    coalesce(nullif(p_expense->>'category', ''), 'Other'), expense_date,
    (p_expense->>'amount')::numeric, p_expense->>'currencyCode', p_expense
  )
  on conflict (owner_id, business_category, id) do update
  set description = excluded.description,
      expense_category = excluded.expense_category,
      expense_date = excluded.expense_date,
      amount = excluded.amount,
      currency_code = excluded.currency_code,
      expense_data = excluded.expense_data
  returning * into expense_row;
  return to_jsonb(expense_row);
end;
$$;

create or replace function public.delete_my_business_expense(
  p_business_id uuid,
  p_business_category text,
  p_expense_id text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  delete from public.expenses
  where owner_id = auth.uid()
    and business_id = p_business_id
    and business_category = p_business_category
    and id = p_expense_id;
  if not found then raise exception 'Expense was not found in this business'; end if;
end;
$$;

create or replace function public.save_my_business_recipe(
  p_business_id uuid,
  p_business_category text,
  p_product_item_id text,
  p_components jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  component jsonb;
  recipe_row public.recipes%rowtype;
  components_payload jsonb;
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  if p_product_item_id is null or jsonb_typeof(p_components) is distinct from 'array' then
    raise exception 'Recipe product and components are required';
  end if;
  if not exists (
    select 1 from public.inventory_items
    where owner_id = auth.uid() and business_id = p_business_id
      and business_category = p_business_category
      and id = p_product_item_id and archived_at is null
  ) then
    raise exception 'Recipe product was not found in this business';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_components) as entry(value)
    where jsonb_typeof(value) is distinct from 'object'
      or nullif(btrim(value->>'id'), '') is null
      or nullif(btrim(value->>'materialId'), '') is null
      or coalesce((value->>'quantity')::numeric, 0) <= 0
      or nullif(btrim(value->>'unit'), '') is null
  ) or (
    select count(*) <> count(distinct value->>'id')
    from jsonb_array_elements(p_components) as entry(value)
  ) then
    raise exception 'Recipe components are invalid or contain duplicate IDs';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(p_components) as entry(value)
    where not exists (
      select 1 from public.inventory_items
      where owner_id = auth.uid() and business_id = p_business_id
        and business_category = p_business_category
        and id = value->>'materialId' and archived_at is null
    )
  ) then
    raise exception 'A recipe component references an item outside this business';
  end if;
  if exists (
    select 1 from public.recipes
    where owner_id = auth.uid() and business_category = p_business_category
      and product_item_id = p_product_item_id and business_id <> p_business_id
  ) then
    raise exception 'Recipe product belongs to another business';
  end if;

  perform set_config('app.active_business_id', p_business_id::text, true);
  insert into public.recipes (owner_id, business_category, product_item_id)
  values (auth.uid(), p_business_category, p_product_item_id)
  on conflict (owner_id, business_category, product_item_id) do update
  set updated_at = now()
  returning * into recipe_row;
  delete from public.recipe_components
  where owner_id = auth.uid()
    and business_id = p_business_id
    and business_category = p_business_category
    and product_item_id = p_product_item_id;
  for component in select value from jsonb_array_elements(p_components) as entry(value)
  loop
    insert into public.recipe_components (
      owner_id, business_category, product_item_id, id,
      material_item_id, quantity, unit, component_data
    )
    values (
      auth.uid(), p_business_category, p_product_item_id,
      component->>'id', component->>'materialId',
      (component->>'quantity')::numeric, component->>'unit', component
    );
  end loop;
  select coalesce(jsonb_agg(component_data order by id), '[]'::jsonb)
  into components_payload
  from public.recipe_components
  where owner_id = auth.uid()
    and business_id = p_business_id
    and business_category = p_business_category
    and product_item_id = p_product_item_id;
  return jsonb_build_object('recipe', to_jsonb(recipe_row), 'components', components_payload);
end;
$$;

create or replace function public.delete_my_business_recipe(
  p_business_id uuid,
  p_business_category text,
  p_product_item_id text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  delete from public.recipe_components
  where owner_id = auth.uid() and business_id = p_business_id
    and business_category = p_business_category and product_item_id = p_product_item_id;
  delete from public.recipes
  where owner_id = auth.uid() and business_id = p_business_id
    and business_category = p_business_category and product_item_id = p_product_item_id;
  if not found then raise exception 'Recipe was not found in this business'; end if;
end;
$$;

create or replace function public.append_my_business_activity_event(
  p_business_id uuid,
  p_business_category text,
  p_event jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  event_row public.activity_events%rowtype;
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  if jsonb_typeof(p_event) is distinct from 'object'
    or p_event->>'category' not in (
      'inventory', 'sales', 'purchases', 'production', 'recipes', 'planner', 'settings', 'backup'
    )
    or nullif(btrim(p_event->>'action'), '') is null
    or nullif(btrim(p_event->>'description'), '') is null
  then
    raise exception 'Activity event is invalid';
  end if;
  perform set_config('app.active_business_id', p_business_id::text, true);
  insert into public.activity_events (
    owner_id, business_category, event_category, action, description,
    entity_type, entity_id, metadata, occurred_at
  )
  values (
    auth.uid(), p_business_category, p_event->>'category', p_event->>'action',
    p_event->>'description', nullif(p_event->>'entityType', ''),
    nullif(p_event->>'entityId', ''), p_event,
    coalesce(nullif(p_event->>'timestamp', '')::timestamptz, now())
  )
  returning * into event_row;
  return to_jsonb(event_row);
end;
$$;

create or replace function public.delete_my_business_production_order(
  p_business_id uuid,
  p_business_category text,
  p_order_id text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  order_row public.production_orders%rowtype;
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  select * into order_row
  from public.production_orders
  where owner_id = auth.uid() and business_id = p_business_id
    and business_category = p_business_category and id = p_order_id
  for update;
  if not found then raise exception 'Production order was not found in this business'; end if;
  if order_row.status <> 'Pending' or order_row.confirmed
    or order_row.production_recorded or order_row.dispatched
    or exists (
      select 1 from public.inventory_reservations
      where owner_id = auth.uid() and business_id = p_business_id
        and business_category = p_business_category and source_id = p_order_id
    )
    or exists (
      select 1 from public.production_material_usages
      where owner_id = auth.uid() and business_id = p_business_id
        and business_category = p_business_category and order_id = p_order_id
    )
  then
    raise exception 'Only an unconfirmed pending production order can be deleted';
  end if;
  delete from public.production_material_requirements
  where owner_id = auth.uid() and business_id = p_business_id
    and business_category = p_business_category and order_id = p_order_id;
  delete from public.production_order_lines
  where owner_id = auth.uid() and business_id = p_business_id
    and business_category = p_business_category and order_id = p_order_id;
  delete from public.production_orders
  where owner_id = auth.uid() and business_id = p_business_id
    and business_category = p_business_category and id = p_order_id;
end;
$$;

create or replace function public.record_my_business_inventory_movement(
  p_business_id uuid,
  p_business_category text,
  p_item_id text,
  p_delta numeric,
  p_movement_type text,
  p_reason text,
  p_movement_date date,
  p_idempotency_key text,
  p_notes text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  if not exists (
    select 1 from public.inventory_items
    where owner_id = auth.uid() and business_id = p_business_id
      and business_category = p_business_category and id = p_item_id
  ) then
    raise exception 'Inventory item was not found in this business';
  end if;
  perform set_config('app.active_business_id', p_business_id::text, true);
  return public.record_my_inventory_movement(
    p_business_category, p_item_id, p_delta, p_movement_type, p_reason,
    p_movement_date, p_business_id::text || ':' || p_idempotency_key, p_notes
  );
end;
$$;

create or replace function public.record_my_business_stock_in(
  p_business_id uuid,
  p_business_category text,
  p_item jsonb,
  p_delta numeric,
  p_reason text,
  p_movement_date date,
  p_idempotency_key text,
  p_notes text default '',
  p_location_name text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  requested_item_id text;
  item_row public.inventory_items%rowtype;
  stock_by_location jsonb;
  item_payload jsonb;
  target_location text;
  location_quantity numeric(20, 6);
  movement_result jsonb;
  saved_item jsonb;
  request_key text;
  request_payload jsonb;
  previous_request jsonb;
  previous_response jsonb;
  inserted_key text;
  result_payload jsonb;
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  perform set_config('app.active_business_id', p_business_id::text, true);
  if jsonb_typeof(p_item) is distinct from 'object'
    or p_delta is null or p_delta <= 0
    or p_movement_date is null
    or p_idempotency_key is null or length(btrim(p_idempotency_key)) = 0
  then
    raise exception 'Stock-in request is invalid';
  end if;

  requested_item_id := nullif(btrim(p_item->>'id'), '');
  if requested_item_id is null then
    raise exception 'Stock-in item ID is required';
  end if;

  request_key := p_business_id::text || ':stock-in:' || btrim(p_idempotency_key);
  request_payload := jsonb_build_object(
    'business_id', p_business_id,
    'business_category', p_business_category,
    'item', p_item,
    'delta', p_delta,
    'reason', coalesce(p_reason, ''),
    'movement_date', p_movement_date,
    'notes', coalesce(p_notes, ''),
    'location_name', coalesce(p_location_name, '')
  );
  insert into public.idempotency_records (
    owner_id, idempotency_key, operation, request_payload
  )
  values (auth.uid(), request_key, 'inventory_stock_in', request_payload)
  on conflict (owner_id, idempotency_key) do nothing
  returning idempotency_key into inserted_key;

  if inserted_key is null then
    select ir.request_payload, ir.response_payload
    into previous_request, previous_response
    from public.idempotency_records as ir
    where ir.owner_id = auth.uid()
      and ir.idempotency_key = request_key
    for update;
    if previous_request is distinct from request_payload then
      raise exception 'Idempotency key was already used for a different stock-in request';
    end if;
    if previous_response is null then
      raise exception 'The same stock-in request is already being processed';
    end if;
    return previous_response;
  end if;

  select * into item_row
  from public.inventory_items
  where owner_id = auth.uid()
    and business_id = p_business_id
    and business_category = p_business_category
    and id = requested_item_id
    and archived_at is null
  for update;
  if not found then
    raise exception 'Inventory item was not found in this business';
  end if;
  if nullif(btrim(p_location_name), '') is not null
    and exists (
      select 1 from public.locations
      where owner_id = auth.uid()
        and business_id = p_business_id
        and business_category = p_business_category
        and archived_at is null
    )
    and not exists (
      select 1 from public.locations
      where owner_id = auth.uid()
        and business_id = p_business_id
        and business_category = p_business_category
        and archived_at is null
        and name = btrim(p_location_name)
    )
  then
    raise exception 'Stock-in location was not found in this business';
  end if;

  perform set_config('app.active_business_id', p_business_id::text, true);
  movement_result := public.record_my_business_inventory_movement(
    p_business_id,
    p_business_category,
    requested_item_id,
    p_delta,
    'Stock In',
    coalesce(nullif(btrim(p_reason), ''), 'Received'),
    p_movement_date,
    'stock-in-movement:' || btrim(p_idempotency_key),
    coalesce(p_notes, '')
  );

  target_location := coalesce(
    nullif(btrim(p_location_name), ''),
    nullif(item_row.item_data->>'location', ''),
    'Main store'
  );
  stock_by_location := item_row.item_data->'stockByLocation';
  if jsonb_typeof(stock_by_location) is distinct from 'object' then
    stock_by_location := jsonb_build_object(
      coalesce(nullif(item_row.item_data->>'location', ''), target_location),
      item_row.quantity
    );
  end if;
  location_quantity := coalesce(nullif(stock_by_location->>target_location, '')::numeric, 0);
  stock_by_location := jsonb_set(
    stock_by_location,
    array[target_location],
    to_jsonb(location_quantity + p_delta),
    true
  );
  item_payload := jsonb_set(
    jsonb_set(p_item, '{quantity}', movement_result->'balance', true),
    '{stockByLocation}',
    stock_by_location,
    true
  );
  item_payload := jsonb_set(item_payload, '{location}', to_jsonb(target_location), true);

  saved_item := public.save_my_business_inventory_item(
    p_business_id,
    p_business_category,
    item_payload,
    'stock-in-metadata:' || btrim(p_idempotency_key)
  );

  update public.inventory_movements
  set currency_code = nullif(item_payload->>'currencyCode', ''),
      unit_cost = nullif(item_payload->>'costPerUnit', '')::numeric,
      movement_data = coalesce(movement_data, '{}'::jsonb) || jsonb_build_object(
        'notes', coalesce(p_notes, ''),
        'supplier', coalesce(item_payload->>'supplier', ''),
        'batchNumber', coalesce(item_payload->>'batchNumber', ''),
        'serialNumber', coalesce(item_payload->>'serialNumber', ''),
        'location', target_location
      )
  where owner_id = auth.uid()
    and business_id = p_business_id
    and business_category = p_business_category
    and id = (movement_result->>'movement_id')::uuid
    and item_id = requested_item_id;
  if not found then
    raise exception 'Stock-in movement could not be updated with its metadata';
  end if;

  result_payload := jsonb_build_object(
    'movement', movement_result,
    'item', saved_item
  );
  update public.idempotency_records
  set response_payload = result_payload
  where owner_id = auth.uid()
    and idempotency_key = request_key;

  return result_payload;
end;
$$;

create or replace function public.record_my_business_inventory_transfer(
  p_business_id uuid,
  p_business_category text,
  p_item_id text,
  p_from_location_id text,
  p_to_location_id text,
  p_quantity numeric,
  p_transfer_date date,
  p_notes text,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  item_row public.inventory_items%rowtype;
  from_location public.locations%rowtype;
  to_location public.locations%rowtype;
  stock_by_location jsonb;
  source_quantity numeric(20, 6);
  destination_quantity numeric(20, 6);
  reserved_quantity numeric(20, 6);
  request_payload jsonb;
  previous_request jsonb;
  previous_response jsonb;
  inserted_key text;
  request_key text;
  transfer_id uuid;
  result_payload jsonb;
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  perform set_config('app.active_business_id', p_business_id::text, true);
  if p_item_id is null or p_from_location_id is null or p_to_location_id is null
    or p_from_location_id = p_to_location_id
    or p_quantity is null or p_quantity <= 0
    or p_transfer_date is null
    or p_idempotency_key is null or length(btrim(p_idempotency_key)) = 0
  then
    raise exception 'Inventory transfer request is invalid';
  end if;

  request_key := p_business_id::text || ':' || p_idempotency_key;
  request_payload := jsonb_build_object(
    'business_id', p_business_id,
    'business_category', p_business_category,
    'item_id', p_item_id,
    'from_location_id', p_from_location_id,
    'to_location_id', p_to_location_id,
    'quantity', p_quantity,
    'transfer_date', p_transfer_date,
    'notes', coalesce(p_notes, '')
  );
  insert into public.idempotency_records (
    owner_id, idempotency_key, operation, request_payload
  )
  values (auth.uid(), request_key, 'inventory_transfer', request_payload)
  on conflict (owner_id, idempotency_key) do nothing
  returning idempotency_key into inserted_key;

  if inserted_key is null then
    select ir.request_payload, ir.response_payload
    into previous_request, previous_response
    from public.idempotency_records as ir
    where ir.owner_id = auth.uid()
      and ir.idempotency_key = request_key
    for update;
    if previous_request is distinct from request_payload then
      raise exception 'Idempotency key was already used for a different request';
    end if;
    if previous_response is null then
      raise exception 'The same transfer is already being processed';
    end if;
    return previous_response;
  end if;

  select * into item_row
  from public.inventory_items
  where owner_id = auth.uid()
    and business_id = p_business_id
    and business_category = p_business_category
    and id = p_item_id
    and archived_at is null
  for update;
  if not found then raise exception 'Inventory item was not found in this business'; end if;

  select * into from_location
  from public.locations
  where owner_id = auth.uid()
    and business_id = p_business_id
    and business_category = p_business_category
    and id = p_from_location_id
    and archived_at is null;
  if not found then raise exception 'Source location was not found in this business'; end if;

  select * into to_location
  from public.locations
  where owner_id = auth.uid()
    and business_id = p_business_id
    and business_category = p_business_category
    and id = p_to_location_id
    and archived_at is null;
  if not found then raise exception 'Destination location was not found in this business'; end if;

  stock_by_location := item_row.item_data->'stockByLocation';
  if jsonb_typeof(stock_by_location) is distinct from 'object' then
    stock_by_location := jsonb_build_object(
      coalesce(nullif(item_row.item_data->>'location', ''), from_location.name),
      item_row.quantity
    );
  end if;
  source_quantity := coalesce(nullif(stock_by_location->>from_location.name, '')::numeric, 0);
  destination_quantity := coalesce(nullif(stock_by_location->>to_location.name, '')::numeric, 0);
  select coalesce(sum(quantity), 0)
  into reserved_quantity
  from public.inventory_reservations
  where owner_id = auth.uid()
    and business_id = p_business_id
    and business_category = p_business_category
    and item_id = p_item_id;
  if source_quantity - reserved_quantity < p_quantity then
    raise exception 'Insufficient unreserved stock at the source location';
  end if;

  stock_by_location := jsonb_set(
    jsonb_set(
      stock_by_location,
      array[from_location.name],
      to_jsonb(source_quantity - p_quantity),
      true
    ),
    array[to_location.name],
    to_jsonb(destination_quantity + p_quantity),
    true
  );
  transfer_id := gen_random_uuid();
  perform set_config('app.active_business_id', p_business_id::text, true);
  update public.inventory_items
  set item_data = jsonb_set(item_data, '{stockByLocation}', stock_by_location, true),
      updated_at = now()
  where owner_id = auth.uid()
    and business_id = p_business_id
    and business_category = p_business_category
    and id = p_item_id;
  insert into public.inventory_transfers (
    owner_id, business_category, id, item_id, from_location_id,
    to_location_id, quantity, transfer_date, notes
  )
  values (
    auth.uid(), p_business_category, transfer_id, p_item_id, p_from_location_id,
    p_to_location_id, p_quantity, p_transfer_date, coalesce(p_notes, '')
  );
  result_payload := jsonb_build_object(
    'id', transfer_id,
    'item_id', p_item_id,
    'from_location_id', p_from_location_id,
    'to_location_id', p_to_location_id,
    'quantity', p_quantity,
    'transfer_date', p_transfer_date,
    'stock_by_location', stock_by_location
  );
  update public.idempotency_records
  set response_payload = result_payload
  where owner_id = auth.uid()
    and idempotency_records.idempotency_key = request_key;
  return result_payload;
end;
$$;

create or replace function public.save_my_business_sales_order(
  p_business_id uuid,
  p_business_category text,
  p_order jsonb,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  order_id text;
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  if jsonb_typeof(p_order) is distinct from 'object'
    or jsonb_typeof(p_order->'lines') is distinct from 'array'
  then
    raise exception 'Sales order request is invalid';
  end if;
  order_id := p_order->>'id';
  if exists (
    select 1 from public.sales_orders
    where owner_id = auth.uid() and business_category = p_business_category
      and id = order_id and business_id <> p_business_id
  ) then
    raise exception 'Sales order ID belongs to another business';
  end if;
  if nullif(p_order->>'customerId', '') is not null and not exists (
    select 1 from public.customers
    where owner_id = auth.uid() and business_id = p_business_id
      and business_category = p_business_category and id = nullif(p_order->>'customerId', '')
      and archived_at is null
  ) then
    raise exception 'Customer was not found in this business';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(p_order->'lines') as entry(value)
    where not exists (
      select 1 from public.inventory_items
      where owner_id = auth.uid() and business_id = p_business_id
        and business_category = p_business_category
        and id = value->>'itemId' and archived_at is null
    )
  ) then
    raise exception 'A sales order item is outside this business';
  end if;
  perform set_config('app.active_business_id', p_business_id::text, true);
  return public.save_my_sales_order(
    p_business_category, p_order, p_business_id::text || ':' || p_idempotency_key
  );
end;
$$;

create or replace function public.record_my_business_sales_return(
  p_business_id uuid,
  p_business_category text,
  p_return jsonb,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  if jsonb_typeof(p_return) is distinct from 'object' or not exists (
    select 1 from public.sales_orders
    where owner_id = auth.uid() and business_id = p_business_id
      and business_category = p_business_category and id = p_return->>'orderId'
  ) then
    raise exception 'Sales return order was not found in this business';
  end if;
  perform set_config('app.active_business_id', p_business_id::text, true);
  return public.record_my_sales_return(
    p_business_category, p_return, p_business_id::text || ':' || p_idempotency_key
  );
end;
$$;

create or replace function public.save_my_business_purchase_order(
  p_business_id uuid,
  p_business_category text,
  p_order jsonb,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  order_id text;
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  if jsonb_typeof(p_order) is distinct from 'object'
    or jsonb_typeof(p_order->'lines') is distinct from 'array'
  then
    raise exception 'Purchase order request is invalid';
  end if;
  order_id := p_order->>'id';
  if exists (
    select 1 from public.purchase_orders
    where owner_id = auth.uid() and business_category = p_business_category
      and id = order_id and business_id <> p_business_id
  ) then
    raise exception 'Purchase order ID belongs to another business';
  end if;
  if not exists (
    select 1 from public.suppliers
    where owner_id = auth.uid() and business_id = p_business_id
      and business_category = p_business_category
      and id = p_order->>'supplierId' and archived_at is null
  ) then
    raise exception 'Supplier was not found in this business';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(p_order->'lines') as entry(value)
    where not exists (
      select 1 from public.inventory_items
      where owner_id = auth.uid() and business_id = p_business_id
        and business_category = p_business_category
        and id = value->>'itemId' and archived_at is null
    )
  ) then
    raise exception 'A purchase order item is outside this business';
  end if;
  perform set_config('app.active_business_id', p_business_id::text, true);
  return public.save_my_purchase_order(
    p_business_category, p_order, p_business_id::text || ':' || p_idempotency_key
  );
end;
$$;

create or replace function public.save_my_business_production_order(
  p_business_id uuid,
  p_business_category text,
  p_order jsonb,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  order_id text;
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  if jsonb_typeof(p_order) is distinct from 'object'
    or jsonb_typeof(p_order->'lines') is distinct from 'array'
  then
    raise exception 'Production order request is invalid';
  end if;
  order_id := p_order->>'id';
  if exists (
    select 1 from public.production_orders
    where owner_id = auth.uid() and business_category = p_business_category
      and id = order_id and business_id <> p_business_id
  ) then
    raise exception 'Production order ID belongs to another business';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(p_order->'lines') as entry(value)
    where not exists (
      select 1 from public.inventory_items
      where owner_id = auth.uid() and business_id = p_business_id
        and business_category = p_business_category
        and id = value->>'productId' and archived_at is null
    )
  ) then
    raise exception 'A production product is outside this business';
  end if;
  perform set_config('app.active_business_id', p_business_id::text, true);
  return public.save_my_production_order(
    p_business_category, p_order, p_business_id::text || ':' || p_idempotency_key
  );
end;
$$;

create or replace function public.confirm_my_business_production_order(
  p_business_id uuid,
  p_business_category text,
  p_order_id text,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  if not exists (
    select 1 from public.production_orders
    where owner_id = auth.uid() and business_id = p_business_id
      and business_category = p_business_category and id = p_order_id
  ) then
    raise exception 'Production order was not found in this business';
  end if;
  perform set_config('app.active_business_id', p_business_id::text, true);
  return public.confirm_my_production_order(
    p_business_category, p_order_id, p_business_id::text || ':' || p_idempotency_key
  );
end;
$$;

create or replace function public.transition_my_business_production_order(
  p_business_id uuid,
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
begin
  perform public.assert_my_business(p_business_id, p_business_category);
  if not exists (
    select 1 from public.production_orders
    where owner_id = auth.uid() and business_id = p_business_id
      and business_category = p_business_category and id = p_order_id
  ) then
    raise exception 'Production order was not found in this business';
  end if;
  perform set_config('app.active_business_id', p_business_id::text, true);
  return public.transition_my_production_order(
    p_business_category, p_order_id, p_action, p_actual_usage,
    p_business_id::text || ':' || p_idempotency_key
  );
end;
$$;

revoke all on function public.record_my_inventory_movement(text, text, numeric, text, text, date, text, text) from public, anon, authenticated;
revoke all on function public.save_my_sales_order(text, jsonb, text) from public, anon, authenticated;
revoke all on function public.record_my_sales_return(text, jsonb, text) from public, anon, authenticated;
revoke all on function public.save_my_purchase_order(text, jsonb, text) from public, anon, authenticated;
revoke all on function public.save_my_production_order(text, jsonb, text) from public, anon, authenticated;
revoke all on function public.confirm_my_production_order(text, text, text) from public, anon, authenticated;
revoke all on function public.transition_my_production_order(text, text, text, jsonb, text) from public, anon, authenticated;

revoke all on function public.assert_my_business(uuid, text) from public, anon, authenticated;
revoke all on function public.set_normalized_business_scope() from public, anon, authenticated;
revoke all on function public.create_my_business(text, text, jsonb) from public, anon;
revoke all on function public.update_my_business(uuid, text, text, jsonb) from public, anon;
revoke all on function public.archive_my_business(uuid) from public, anon;
revoke all on function public.restore_my_business(uuid) from public, anon;
revoke all on function public.save_my_business_inventory_item(uuid, text, jsonb, text) from public, anon;
revoke all on function public.archive_my_business_inventory_item(uuid, text, text) from public, anon;
revoke all on function public.save_my_business_expense(uuid, text, jsonb) from public, anon;
revoke all on function public.delete_my_business_expense(uuid, text, text) from public, anon;
revoke all on function public.save_my_business_recipe(uuid, text, text, jsonb) from public, anon;
revoke all on function public.delete_my_business_recipe(uuid, text, text) from public, anon;
revoke all on function public.append_my_business_activity_event(uuid, text, jsonb) from public, anon;
revoke all on function public.delete_my_business_production_order(uuid, text, text) from public, anon;
revoke all on function public.record_my_business_inventory_movement(uuid, text, text, numeric, text, text, date, text, text) from public, anon;
revoke all on function public.record_my_business_stock_in(uuid, text, jsonb, numeric, text, date, text, text, text) from public, anon;
revoke all on function public.record_my_business_inventory_transfer(uuid, text, text, text, text, numeric, date, text, text) from public, anon;
revoke all on function public.save_my_business_sales_order(uuid, text, jsonb, text) from public, anon;
revoke all on function public.record_my_business_sales_return(uuid, text, jsonb, text) from public, anon;
revoke all on function public.save_my_business_purchase_order(uuid, text, jsonb, text) from public, anon;
revoke all on function public.save_my_business_production_order(uuid, text, jsonb, text) from public, anon;
revoke all on function public.confirm_my_business_production_order(uuid, text, text, text) from public, anon;
revoke all on function public.transition_my_business_production_order(uuid, text, text, text, jsonb, text) from public, anon;

grant execute on function public.create_my_business(text, text, jsonb) to authenticated;
grant execute on function public.update_my_business(uuid, text, text, jsonb) to authenticated;
grant execute on function public.archive_my_business(uuid) to authenticated;
grant execute on function public.restore_my_business(uuid) to authenticated;
grant execute on function public.save_my_business_inventory_item(uuid, text, jsonb, text) to authenticated;
grant execute on function public.archive_my_business_inventory_item(uuid, text, text) to authenticated;
grant execute on function public.save_my_business_expense(uuid, text, jsonb) to authenticated;
grant execute on function public.delete_my_business_expense(uuid, text, text) to authenticated;
grant execute on function public.save_my_business_recipe(uuid, text, text, jsonb) to authenticated;
grant execute on function public.delete_my_business_recipe(uuid, text, text) to authenticated;
grant execute on function public.append_my_business_activity_event(uuid, text, jsonb) to authenticated;
grant execute on function public.delete_my_business_production_order(uuid, text, text) to authenticated;
grant execute on function public.record_my_business_inventory_movement(uuid, text, text, numeric, text, text, date, text, text) to authenticated;
grant execute on function public.record_my_business_stock_in(uuid, text, jsonb, numeric, text, date, text, text, text) to authenticated;
grant execute on function public.record_my_business_inventory_transfer(uuid, text, text, text, text, numeric, date, text, text) to authenticated;
grant execute on function public.save_my_business_sales_order(uuid, text, jsonb, text) to authenticated;
grant execute on function public.record_my_business_sales_return(uuid, text, jsonb, text) to authenticated;
grant execute on function public.save_my_business_purchase_order(uuid, text, jsonb, text) to authenticated;
grant execute on function public.save_my_business_production_order(uuid, text, jsonb, text) to authenticated;
grant execute on function public.confirm_my_business_production_order(uuid, text, text, text) to authenticated;
grant execute on function public.transition_my_business_production_order(uuid, text, text, text, jsonb, text) to authenticated;

grant insert, update, delete on public.inventory_categories, public.customers, public.suppliers, public.locations to authenticated;
