create table if not exists public.business_profiles (
  owner_id uuid primary key references auth.users (id) on delete cascade,
  profile jsonb not null default '{}'::jsonb check (jsonb_typeof(profile) = 'object'),
  updated_at timestamptz not null default now()
);

create table if not exists public.inventory_items (
  owner_id uuid not null references auth.users (id) on delete cascade,
  business_category text not null check (business_category in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  )),
  id text not null,
  name text not null check (length(btrim(name)) > 0),
  sku text not null check (length(btrim(sku)) > 0),
  item_type text not null check (item_type in (
    'Raw Material', 'Finished Product', 'Resale Product', 'Packaging & Supplies'
  )),
  category text not null default '',
  quantity numeric(20, 6) not null default 0 check (quantity >= 0),
  unit text not null check (unit in (
    'pieces', 'packets', 'packs', 'kg', 'g', 'litre', 'ml', 'sets', 'books', 'sheets', 'boxes'
  )),
  cost_per_unit numeric(20, 6) check (cost_per_unit is null or cost_per_unit >= 0),
  currency_code text,
  selling_price numeric(20, 6) check (selling_price is null or selling_price >= 0),
  selling_price_currency_code text,
  reorder_level numeric(20, 6) not null default 0 check (reorder_level >= 0),
  item_data jsonb not null default '{}'::jsonb check (jsonb_typeof(item_data) = 'object'),
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_id, business_category, id),
  unique (owner_id, business_category, id, unit)
);

create unique index if not exists inventory_items_owner_sku_unique
  on public.inventory_items (owner_id, business_category, lower(btrim(sku)))
  where archived_at is null;

create index if not exists inventory_items_owner_category_stock_idx
  on public.inventory_items (owner_id, business_category, quantity, reorder_level)
  where archived_at is null;

create table if not exists public.customers (
  owner_id uuid not null references auth.users (id) on delete cascade,
  business_category text not null check (business_category in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  )),
  id text not null,
  name text not null check (length(btrim(name)) > 0),
  customer_data jsonb not null default '{}'::jsonb check (jsonb_typeof(customer_data) = 'object'),
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_id, business_category, id)
);

create unique index if not exists customers_owner_name_unique
  on public.customers (owner_id, business_category, lower(btrim(name)))
  where archived_at is null;

create table if not exists public.suppliers (
  owner_id uuid not null references auth.users (id) on delete cascade,
  business_category text not null check (business_category in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  )),
  id text not null,
  name text not null check (length(btrim(name)) > 0),
  supplier_data jsonb not null default '{}'::jsonb check (jsonb_typeof(supplier_data) = 'object'),
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_id, business_category, id)
);

create unique index if not exists suppliers_owner_name_unique
  on public.suppliers (owner_id, business_category, lower(btrim(name)))
  where archived_at is null;

create table if not exists public.locations (
  owner_id uuid not null references auth.users (id) on delete cascade,
  business_category text not null check (business_category in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  )),
  id text not null,
  name text not null check (length(btrim(name)) > 0),
  address text not null default '',
  is_default boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_id, business_category, id)
);

create unique index if not exists locations_owner_name_unique
  on public.locations (owner_id, business_category, lower(btrim(name)));

create table if not exists public.sales_orders (
  owner_id uuid not null references auth.users (id) on delete cascade,
  business_category text not null check (business_category in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  )),
  id text not null,
  customer_id text,
  customer_name text not null check (length(btrim(customer_name)) > 0),
  order_date date not null,
  status text not null check (status in ('Pending', 'Confirmed', 'Completed', 'Cancelled')),
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  source text,
  order_data jsonb not null default '{}'::jsonb check (jsonb_typeof(order_data) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_id, business_category, id),
  foreign key (owner_id, business_category, customer_id)
    references public.customers (owner_id, business_category, id)
    on delete restrict
);

create index if not exists sales_orders_owner_date_idx
  on public.sales_orders (owner_id, business_category, order_date desc);

create index if not exists sales_orders_owner_status_idx
  on public.sales_orders (owner_id, business_category, status);

create table if not exists public.sales_order_lines (
  owner_id uuid not null,
  business_category text not null,
  order_id text not null,
  item_id text not null,
  quantity numeric(20, 6) not null check (quantity > 0),
  unit_price numeric(20, 6) not null check (unit_price >= 0),
  item_name_snapshot text not null,
  sku_snapshot text not null default '',
  unit_snapshot text not null,
  primary key (owner_id, business_category, order_id, item_id),
  foreign key (owner_id, business_category, order_id)
    references public.sales_orders (owner_id, business_category, id)
    on delete restrict,
  foreign key (owner_id, business_category, item_id)
    references public.inventory_items (owner_id, business_category, id)
    on delete restrict
);

create table if not exists public.sales_returns (
  owner_id uuid not null,
  business_category text not null,
  id text not null,
  order_id text not null,
  return_date date not null,
  notes text not null default '',
  return_data jsonb not null default '{}'::jsonb check (jsonb_typeof(return_data) = 'object'),
  created_at timestamptz not null default now(),
  primary key (owner_id, business_category, id),
  foreign key (owner_id, business_category, order_id)
    references public.sales_orders (owner_id, business_category, id)
    on delete restrict
);

create table if not exists public.sales_return_lines (
  owner_id uuid not null,
  business_category text not null,
  return_id text not null,
  item_id text not null,
  quantity numeric(20, 6) not null check (quantity > 0),
  unit_price numeric(20, 6) not null check (unit_price >= 0),
  primary key (owner_id, business_category, return_id, item_id),
  foreign key (owner_id, business_category, return_id)
    references public.sales_returns (owner_id, business_category, id)
    on delete restrict,
  foreign key (owner_id, business_category, item_id)
    references public.inventory_items (owner_id, business_category, id)
    on delete restrict
);

create table if not exists public.purchase_orders (
  owner_id uuid not null references auth.users (id) on delete cascade,
  business_category text not null check (business_category in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  )),
  id text not null,
  supplier_id text not null,
  order_date date not null,
  expected_date date,
  status text not null check (status in ('Draft', 'Ordered', 'Partially Received', 'Received', 'Cancelled')),
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  order_data jsonb not null default '{}'::jsonb check (jsonb_typeof(order_data) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_id, business_category, id),
  foreign key (owner_id, business_category, supplier_id)
    references public.suppliers (owner_id, business_category, id)
    on delete restrict,
  check (expected_date is null or expected_date >= order_date)
);

create table if not exists public.purchase_order_lines (
  owner_id uuid not null,
  business_category text not null,
  order_id text not null,
  item_id text not null,
  unit text not null check (unit in (
    'g', 'kg', 'ml', 'litre', 'pieces', 'packets', 'packs', 'boxes', 'sets', 'books', 'sheets'
  )),
  quantity numeric(20, 6) not null check (quantity > 0),
  unit_cost numeric(20, 6) not null check (unit_cost >= 0),
  received_quantity numeric(20, 6) not null default 0 check (
    received_quantity >= 0 and received_quantity <= quantity
  ),
  item_name_snapshot text not null,
  primary key (owner_id, business_category, order_id, item_id),
  foreign key (owner_id, business_category, order_id)
    references public.purchase_orders (owner_id, business_category, id)
    on delete restrict,
  foreign key (owner_id, business_category, item_id, unit)
    references public.inventory_items (owner_id, business_category, id, unit)
    on update restrict
    on delete restrict
);

create table if not exists public.recipes (
  owner_id uuid not null references auth.users (id) on delete cascade,
  business_category text not null check (business_category in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  )),
  product_item_id text not null,
  updated_at timestamptz not null default now(),
  primary key (owner_id, business_category, product_item_id),
  foreign key (owner_id, business_category, product_item_id)
    references public.inventory_items (owner_id, business_category, id)
    on delete restrict
);

create table if not exists public.recipe_components (
  owner_id uuid not null,
  business_category text not null,
  product_item_id text not null,
  id text not null,
  material_item_id text not null,
  quantity numeric(20, 6) not null check (quantity > 0),
  unit text not null,
  component_data jsonb not null default '{}'::jsonb check (jsonb_typeof(component_data) = 'object'),
  primary key (owner_id, business_category, product_item_id, id),
  foreign key (owner_id, business_category, product_item_id)
    references public.recipes (owner_id, business_category, product_item_id)
    on delete restrict,
  foreign key (owner_id, business_category, material_item_id)
    references public.inventory_items (owner_id, business_category, id)
    on delete restrict
);

create table if not exists public.production_orders (
  owner_id uuid not null references auth.users (id) on delete cascade,
  business_category text not null check (business_category in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  )),
  id text not null,
  customer_name text not null check (length(btrim(customer_name)) > 0),
  order_date date not null,
  delivery_date date not null,
  status text not null check (status in ('Pending', 'In Progress', 'Ready', 'Completed', 'Cancelled')),
  confirmed boolean not null default false,
  production_recorded boolean not null default false,
  dispatched boolean not null default false,
  order_data jsonb not null default '{}'::jsonb check (jsonb_typeof(order_data) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_id, business_category, id),
  check (delivery_date >= order_date)
);

create table if not exists public.production_order_lines (
  owner_id uuid not null,
  business_category text not null,
  order_id text not null,
  product_item_id text not null,
  quantity numeric(20, 6) not null check (quantity > 0),
  product_name_snapshot text not null,
  unit_snapshot text not null,
  primary key (owner_id, business_category, order_id, product_item_id),
  foreign key (owner_id, business_category, order_id)
    references public.production_orders (owner_id, business_category, id)
    on delete restrict,
  foreign key (owner_id, business_category, product_item_id)
    references public.inventory_items (owner_id, business_category, id)
    on delete restrict
);

create table if not exists public.production_material_requirements (
  owner_id uuid not null,
  business_category text not null,
  order_id text not null,
  material_item_id text not null,
  quantity numeric(20, 6) not null check (quantity > 0),
  unit text not null,
  material_name_snapshot text not null,
  primary key (owner_id, business_category, order_id, material_item_id),
  foreign key (owner_id, business_category, order_id)
    references public.production_orders (owner_id, business_category, id)
    on delete restrict,
  foreign key (owner_id, business_category, material_item_id)
    references public.inventory_items (owner_id, business_category, id)
    on delete restrict
);

create table if not exists public.inventory_reservations (
  owner_id uuid not null,
  business_category text not null,
  source_type text not null check (source_type = 'production'),
  source_id text not null,
  item_id text not null,
  quantity numeric(20, 6) not null check (quantity > 0),
  created_at timestamptz not null default now(),
  primary key (owner_id, business_category, source_type, source_id, item_id),
  foreign key (owner_id, business_category, source_id)
    references public.production_orders (owner_id, business_category, id)
    on delete restrict,
  foreign key (owner_id, business_category, item_id)
    references public.inventory_items (owner_id, business_category, id)
    on delete restrict
);

create index if not exists inventory_reservations_item_idx
  on public.inventory_reservations (owner_id, business_category, item_id);

create table if not exists public.production_material_usages (
  owner_id uuid not null,
  business_category text not null,
  order_id text not null,
  material_item_id text not null,
  quantity numeric(20, 6) not null check (quantity >= 0),
  unit text not null,
  created_at timestamptz not null default now(),
  primary key (owner_id, business_category, order_id, material_item_id),
  foreign key (owner_id, business_category, order_id)
    references public.production_orders (owner_id, business_category, id)
    on delete restrict,
  foreign key (owner_id, business_category, material_item_id)
    references public.inventory_items (owner_id, business_category, id)
    on delete restrict
);

create table if not exists public.inventory_movements (
  owner_id uuid not null,
  business_category text not null,
  id uuid not null default gen_random_uuid(),
  item_id text not null,
  movement_date date not null,
  movement_type text not null check (length(btrim(movement_type)) > 0),
  delta numeric(20, 6) not null check (delta <> 0),
  quantity numeric(20, 6) generated always as (abs(delta)) stored,
  reason text not null default '',
  balance_after numeric(20, 6) not null check (balance_after >= 0),
  item_name_snapshot text not null,
  sku_snapshot text not null default '',
  unit_snapshot text not null,
  currency_code text,
  unit_cost numeric(20, 6) check (unit_cost is null or unit_cost >= 0),
  movement_data jsonb not null default '{}'::jsonb check (jsonb_typeof(movement_data) = 'object'),
  created_at timestamptz not null default now(),
  primary key (owner_id, business_category, id),
  foreign key (owner_id, business_category, item_id)
    references public.inventory_items (owner_id, business_category, id)
    on delete restrict
);

create index if not exists inventory_movements_item_date_idx
  on public.inventory_movements (owner_id, business_category, item_id, movement_date desc, created_at desc);

create table if not exists public.inventory_transfers (
  owner_id uuid not null,
  business_category text not null,
  id uuid not null default gen_random_uuid(),
  item_id text not null,
  from_location_id text not null,
  to_location_id text not null,
  quantity numeric(20, 6) not null check (quantity > 0),
  transfer_date date not null,
  notes text not null default '',
  created_at timestamptz not null default now(),
  primary key (owner_id, business_category, id),
  check (from_location_id <> to_location_id),
  foreign key (owner_id, business_category, item_id)
    references public.inventory_items (owner_id, business_category, id)
    on delete restrict,
  foreign key (owner_id, business_category, from_location_id)
    references public.locations (owner_id, business_category, id)
    on delete restrict,
  foreign key (owner_id, business_category, to_location_id)
    references public.locations (owner_id, business_category, id)
    on delete restrict
);

create table if not exists public.expenses (
  owner_id uuid not null references auth.users (id) on delete cascade,
  business_category text not null check (business_category in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  )),
  id text not null,
  description text not null check (length(btrim(description)) > 0),
  expense_category text not null,
  expense_date date not null,
  amount numeric(20, 6) not null check (amount > 0),
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  expense_data jsonb not null default '{}'::jsonb check (jsonb_typeof(expense_data) = 'object'),
  created_at timestamptz not null default now(),
  primary key (owner_id, business_category, id)
);

create table if not exists public.activity_events (
  owner_id uuid not null references auth.users (id) on delete cascade,
  business_category text not null check (business_category in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  )),
  id uuid not null default gen_random_uuid(),
  event_category text not null check (event_category in (
    'inventory', 'sales', 'purchases', 'production', 'recipes', 'planner', 'settings', 'backup'
  )),
  action text not null check (length(btrim(action)) > 0),
  description text not null check (length(btrim(description)) > 0),
  entity_type text,
  entity_id text,
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata) = 'object'),
  occurred_at timestamptz not null default now(),
  primary key (owner_id, business_category, id)
);

create index if not exists activity_events_owner_time_idx
  on public.activity_events (owner_id, business_category, occurred_at desc);

create table if not exists public.idempotency_records (
  owner_id uuid not null references auth.users (id) on delete cascade,
  idempotency_key text not null check (length(btrim(idempotency_key)) > 0),
  operation text not null check (length(btrim(operation)) > 0),
  request_payload jsonb not null check (jsonb_typeof(request_payload) = 'object'),
  response_payload jsonb,
  created_at timestamptz not null default now(),
  primary key (owner_id, idempotency_key)
);

alter table public.business_profiles enable row level security;
drop policy if exists business_profiles_owner_access on public.business_profiles;
create policy business_profiles_owner_access on public.business_profiles
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.business_profiles to authenticated;

alter table public.inventory_items enable row level security;
drop policy if exists inventory_items_owner_access on public.inventory_items;
create policy inventory_items_owner_access on public.inventory_items
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.inventory_items to authenticated;

alter table public.inventory_movements enable row level security;
drop policy if exists inventory_movements_owner_access on public.inventory_movements;
create policy inventory_movements_owner_access on public.inventory_movements
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.inventory_movements to authenticated;

alter table public.inventory_reservations enable row level security;
drop policy if exists inventory_reservations_owner_access on public.inventory_reservations;
create policy inventory_reservations_owner_access on public.inventory_reservations
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.inventory_reservations to authenticated;

alter table public.customers enable row level security;
drop policy if exists customers_owner_access on public.customers;
create policy customers_owner_access on public.customers
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.customers to authenticated;

alter table public.suppliers enable row level security;
drop policy if exists suppliers_owner_access on public.suppliers;
create policy suppliers_owner_access on public.suppliers
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.suppliers to authenticated;

alter table public.locations enable row level security;
drop policy if exists locations_owner_access on public.locations;
create policy locations_owner_access on public.locations
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.locations to authenticated;

alter table public.sales_orders enable row level security;
drop policy if exists sales_orders_owner_access on public.sales_orders;
create policy sales_orders_owner_access on public.sales_orders
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.sales_orders to authenticated;

alter table public.sales_order_lines enable row level security;
drop policy if exists sales_order_lines_owner_access on public.sales_order_lines;
create policy sales_order_lines_owner_access on public.sales_order_lines
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.sales_order_lines to authenticated;

alter table public.sales_returns enable row level security;
drop policy if exists sales_returns_owner_access on public.sales_returns;
create policy sales_returns_owner_access on public.sales_returns
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.sales_returns to authenticated;

alter table public.sales_return_lines enable row level security;
drop policy if exists sales_return_lines_owner_access on public.sales_return_lines;
create policy sales_return_lines_owner_access on public.sales_return_lines
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.sales_return_lines to authenticated;

alter table public.purchase_orders enable row level security;
drop policy if exists purchase_orders_owner_access on public.purchase_orders;
create policy purchase_orders_owner_access on public.purchase_orders
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.purchase_orders to authenticated;

alter table public.purchase_order_lines enable row level security;
drop policy if exists purchase_order_lines_owner_access on public.purchase_order_lines;
create policy purchase_order_lines_owner_access on public.purchase_order_lines
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.purchase_order_lines to authenticated;

alter table public.recipes enable row level security;
drop policy if exists recipes_owner_access on public.recipes;
create policy recipes_owner_access on public.recipes
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.recipes to authenticated;

alter table public.recipe_components enable row level security;
drop policy if exists recipe_components_owner_access on public.recipe_components;
create policy recipe_components_owner_access on public.recipe_components
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.recipe_components to authenticated;

alter table public.production_orders enable row level security;
drop policy if exists production_orders_owner_access on public.production_orders;
create policy production_orders_owner_access on public.production_orders
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.production_orders to authenticated;

alter table public.production_order_lines enable row level security;
drop policy if exists production_order_lines_owner_access on public.production_order_lines;
create policy production_order_lines_owner_access on public.production_order_lines
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.production_order_lines to authenticated;

alter table public.production_material_requirements enable row level security;
drop policy if exists production_material_requirements_owner_access on public.production_material_requirements;
create policy production_material_requirements_owner_access on public.production_material_requirements
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.production_material_requirements to authenticated;

alter table public.production_material_usages enable row level security;
drop policy if exists production_material_usages_owner_access on public.production_material_usages;
create policy production_material_usages_owner_access on public.production_material_usages
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.production_material_usages to authenticated;

alter table public.inventory_transfers enable row level security;
drop policy if exists inventory_transfers_owner_access on public.inventory_transfers;
create policy inventory_transfers_owner_access on public.inventory_transfers
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.inventory_transfers to authenticated;

alter table public.expenses enable row level security;
drop policy if exists expenses_owner_access on public.expenses;
create policy expenses_owner_access on public.expenses
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.expenses to authenticated;

alter table public.activity_events enable row level security;
drop policy if exists activity_events_owner_access on public.activity_events;
create policy activity_events_owner_access on public.activity_events
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.activity_events to authenticated;

alter table public.idempotency_records enable row level security;
drop policy if exists idempotency_records_owner_access on public.idempotency_records;
create policy idempotency_records_owner_access on public.idempotency_records
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
grant select on public.idempotency_records to authenticated;

create or replace function public.apply_my_item_location_delta(
  p_item_data jsonb,
  p_delta numeric
)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  stock_by_location jsonb;
  default_location text;
  location_name text;
  old_quantity numeric(20, 6);
  location_total numeric(20, 6);
  location_quantity numeric(20, 6);
  remaining_delta numeric(20, 6);
  applied_delta numeric(20, 6);
begin
  if jsonb_typeof(p_item_data) is distinct from 'object' or p_delta is null then
    raise exception 'Inventory location update is invalid';
  end if;

  default_location := coalesce(nullif(btrim(p_item_data->>'location'), ''), 'Main store');
  old_quantity := coalesce(nullif(p_item_data->>'quantity', '')::numeric, 0);
  stock_by_location := p_item_data->'stockByLocation';
  if jsonb_typeof(stock_by_location) is distinct from 'object' then
    stock_by_location := jsonb_build_object(default_location, old_quantity);
  end if;

  select coalesce(sum(value::numeric), 0)
  into location_total
  from jsonb_each_text(stock_by_location);
  location_quantity := coalesce(nullif(stock_by_location->>default_location, '')::numeric, 0)
    + old_quantity - location_total;
  if location_quantity < 0 then
    raise exception 'Inventory location quantities do not match the stock balance';
  end if;
  stock_by_location := jsonb_set(
    stock_by_location,
    array[default_location],
    to_jsonb(location_quantity),
    true
  );

  if p_delta >= 0 then
    location_quantity := coalesce(nullif(stock_by_location->>default_location, '')::numeric, 0)
      + p_delta;
    stock_by_location := jsonb_set(
      stock_by_location,
      array[default_location],
      to_jsonb(location_quantity),
      true
    );
  else
    remaining_delta := -p_delta;
    for location_name in
      select key
      from jsonb_each(stock_by_location)
      order by case when key = default_location then 0 else 1 end, key
    loop
      location_quantity := coalesce(nullif(stock_by_location->>location_name, '')::numeric, 0);
      applied_delta := least(location_quantity, remaining_delta);
      stock_by_location := jsonb_set(
        stock_by_location,
        array[location_name],
        to_jsonb(location_quantity - applied_delta),
        true
      );
      remaining_delta := remaining_delta - applied_delta;
      exit when remaining_delta = 0;
    end loop;
    if remaining_delta > 0 then
      raise exception 'Inventory locations do not contain enough stock for this movement';
    end if;
  end if;

  return jsonb_set(p_item_data, '{stockByLocation}', stock_by_location, true);
end;
$$;

create or replace function public.record_my_inventory_movement(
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
declare
  current_owner uuid := auth.uid();
  item_row public.inventory_items%rowtype;
  next_balance numeric(20, 6);
  reserved_quantity numeric(20, 6);
  request_payload jsonb;
  previous_request jsonb;
  previous_response jsonb;
  movement_id uuid;
  result_payload jsonb;
  inserted_key text;
begin
  if current_owner is null then
    raise exception 'Authentication is required';
  end if;

  if p_business_category is null or p_business_category not in (
    'home-foods', 'pencil-arts', 'clays-handicrafts', 'kids-toys', 'supermarket', 'all-businesses'
  ) or p_item_id is null or length(btrim(p_item_id)) = 0
    or p_delta is null or p_delta = 0
    or p_movement_type is null or length(btrim(p_movement_type)) = 0
    or p_movement_date is null
    or p_idempotency_key is null or length(btrim(p_idempotency_key)) = 0
  then
    raise exception 'Inventory movement is invalid';
  end if;

  request_payload := jsonb_build_object(
    'business_category', p_business_category,
    'item_id', p_item_id,
    'delta', p_delta,
    'movement_type', btrim(p_movement_type),
    'reason', coalesce(p_reason, ''),
    'movement_date', p_movement_date,
    'notes', coalesce(p_notes, '')
  );

  insert into public.idempotency_records (
    owner_id, idempotency_key, operation, request_payload
  )
  values (current_owner, p_idempotency_key, 'inventory_movement', request_payload)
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
  into item_row
  from public.inventory_items
  where owner_id = current_owner
    and business_category = p_business_category
    and id = p_item_id
    and archived_at is null
  for update;

  if not found then
    raise exception 'Inventory item was not found';
  end if;

  select coalesce(sum(quantity), 0)
  into reserved_quantity
  from public.inventory_reservations
  where owner_id = current_owner
    and business_category = p_business_category
    and item_id = p_item_id;

  next_balance := item_row.quantity + p_delta;
  if next_balance < greatest(reserved_quantity, 0) then
    raise exception 'Insufficient unreserved stock for %; % must remain available',
      item_row.name, greatest(reserved_quantity, 0);
  end if;

  update public.inventory_items
  set quantity = next_balance,
      item_data = jsonb_set(
        public.apply_my_item_location_delta(item_data, p_delta),
        '{quantity}',
        to_jsonb(next_balance),
        true
      ),
      updated_at = now()
  where owner_id = current_owner
    and business_category = p_business_category
    and id = p_item_id;

  insert into public.inventory_movements (
    owner_id,
    business_category,
    item_id,
    movement_date,
    movement_type,
    delta,
    reason,
    balance_after,
    item_name_snapshot,
    sku_snapshot,
    unit_snapshot,
    currency_code,
    unit_cost,
    movement_data
  )
  values (
    current_owner,
    p_business_category,
    p_item_id,
    p_movement_date,
    btrim(p_movement_type),
    p_delta,
    coalesce(p_reason, ''),
    next_balance,
    item_row.name,
    item_row.sku,
    item_row.unit,
    item_row.currency_code,
    item_row.cost_per_unit,
    jsonb_build_object('notes', coalesce(p_notes, ''))
  )
  returning id into movement_id;

  insert into public.activity_events (
    owner_id, business_category, event_category, action, description, entity_type, entity_id, metadata
  )
  values (
    current_owner,
    p_business_category,
    'inventory',
    'stock-adjusted',
    btrim(p_movement_type) || ' recorded for ' || item_row.name,
    'inventory_item',
    p_item_id,
    jsonb_build_object('quantity', abs(p_delta), 'unit', item_row.unit, 'movement_id', movement_id)
  );

  result_payload := jsonb_build_object(
    'movement_id', movement_id,
    'item_id', p_item_id,
    'quantity', abs(p_delta),
    'delta', p_delta,
    'balance', next_balance,
    'unit', item_row.unit
  );

  update public.idempotency_records
  set response_payload = result_payload
  where owner_id = current_owner
    and idempotency_key = p_idempotency_key;

  return result_payload;
end;
$$;

revoke all on function public.apply_my_item_location_delta(jsonb, numeric)
from public, anon, authenticated;
revoke all on function public.record_my_inventory_movement(
  text, text, numeric, text, text, date, text, text
) from public, anon;
grant execute on function public.record_my_inventory_movement(
  text, text, numeric, text, text, date, text, text
) to authenticated;
