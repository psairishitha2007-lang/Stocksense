\set ON_ERROR_STOP on

create function pg_temp.assert_true(p_condition boolean, p_message text)
returns void
language plpgsql
as $$
begin
  if p_condition is distinct from true then
    raise exception 'Integration assertion failed: %', p_message;
  end if;
end;
$$;

create function pg_temp.expect_error(
  p_statement text,
  p_expected_state text,
  p_message text
)
returns void
language plpgsql
as $$
declare
  actual_state text;
begin
  begin
    execute p_statement;
  exception when others then
    get stacked diagnostics actual_state = returned_sqlstate;
    if actual_state = p_expected_state then
      return;
    end if;
    raise exception 'Assertion "%" expected SQLSTATE %, got %',
      p_message, p_expected_state, actual_state;
  end;
  raise exception 'Assertion "%" expected SQLSTATE %, but no error was raised',
    p_message, p_expected_state;
end;
$$;

insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000001'),
  ('00000000-0000-0000-0000-000000000002'),
  ('00000000-0000-0000-0000-000000000003');

insert into public.business_profiles (owner_id, profile) values
  ('00000000-0000-0000-0000-000000000001', '{"testOwner":"user-1"}'),
  ('00000000-0000-0000-0000-000000000002', '{"testOwner":"user-2"}');
select pg_temp.assert_true(
  (select relrowsecurity from pg_class where oid = 'public.business_profiles'::regclass)
  and has_table_privilege('authenticated', 'public.business_profiles', 'select')
  and not has_table_privilege('anon', 'public.business_profiles', 'select')
  and not has_table_privilege('authenticated', 'public.business_profiles', 'insert')
  and not has_table_privilege('authenticated', 'public.business_profiles', 'update')
  and not has_table_privilege('authenticated', 'public.business_profiles', 'delete')
  and (select count(*) = 1 from pg_policies
    where schemaname = 'public' and tablename = 'business_profiles' and cmd = 'SELECT')
  and not exists (select 1 from pg_policies
    where schemaname = 'public' and tablename = 'business_profiles' and cmd <> 'SELECT')
  and (select profile->>'retainedMarker' = 'legacy-profile'
    from public.business_profiles
    where owner_id = '00000000-0000-0000-0000-000000000004'),
  'legacy profile data is preserved, RLS is enabled, and direct writes are revoked'
);
set role anon;
select pg_temp.expect_error(
  'select * from public.business_profiles',
  '42501',
  'anonymous users cannot read legacy business profiles'
);
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
set role authenticated;
select pg_temp.assert_true(
  (select count(*) = 1 and bool_and(profile->>'testOwner' = 'user-1')
    from public.business_profiles),
  'business profile RLS limits reads to the authenticated owner'
);
select pg_temp.expect_error(
  $$update public.business_profiles set profile = '{"testOwner":"tampered"}'
    where owner_id = '00000000-0000-0000-0000-000000000002'$$,
  '42501',
  'one authenticated owner cannot modify another owner profile'
);
select pg_temp.expect_error(
  $$delete from public.business_profiles
    where owner_id = '00000000-0000-0000-0000-000000000002'$$,
  '42501',
  'one authenticated owner cannot delete another owner profile'
);
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000002';
set role authenticated;
select pg_temp.assert_true(
  (select count(*) = 1 and bool_and(profile->>'testOwner' = 'user-2')
    from public.business_profiles),
  'business profile RLS isolates a second authenticated owner'
);
reset role;

set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000004';
set role authenticated;
select id as legacy_business
from public.businesses
where owner_id = auth.uid() and is_default \gset
select pg_temp.assert_true(
  (select count(*) = 1 from public.businesses
    where id = :'legacy_business' and name = 'Legacy Wholesale' and is_default)
  and (select count(*) = 1 from public.inventory_items
    where business_id = :'legacy_business' and id = 'legacy-existing' and quantity = 7),
  'business migration preserves existing normalized records and derives a custom default name'
);
reset role;

set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
set role authenticated;
select (public.create_my_business(
  'Custom A & B Trading',
  'not-a-template',
  '{"organizationName":"Custom A & B Trading","app_marker":"created-through-owner-rpc"}'::jsonb
)->>'id') as biz_a1 \gset
select (public.create_my_business('A second custom business', '', '{}'::jsonb)->>'id') as biz_a2 \gset
select pg_temp.assert_true(
  (select count(*) = 1 from public.businesses
    where id = :'biz_a1' and name = 'Custom A & B Trading'
      and profile->>'app_marker' = 'created-through-owner-rpc')
  and (select count(*) = 1 from public.businesses where id = :'biz_a2' and name = 'A second custom business'),
  'custom business names and profiles are initialized through the owner-checked RPC'
);
select pg_temp.assert_true(
  (select count(*) = 0 from public.inventory_categories where business_id = :'biz_a1')
  and (select count(*) = 0 from public.inventory_items where business_id = :'biz_a1')
  and (select count(*) = 0 from public.inventory_movements where business_id = :'biz_a1')
  and (select count(*) = 0 from public.inventory_reservations where business_id = :'biz_a1')
  and (select count(*) = 0 from public.sales_order_lines where business_id = :'biz_a1')
  and (select count(*) = 0 from public.sales_return_lines where business_id = :'biz_a1')
  and (select count(*) = 0 from public.customers where business_id = :'biz_a1')
  and (select count(*) = 0 from public.suppliers where business_id = :'biz_a1')
  and (select count(*) = 0 from public.locations where business_id = :'biz_a1')
  and (select count(*) = 0 from public.recipes where business_id = :'biz_a1')
  and (select count(*) = 0 from public.recipe_components where business_id = :'biz_a1')
  and (select count(*) = 0 from public.sales_orders where business_id = :'biz_a1')
  and (select count(*) = 0 from public.sales_returns where business_id = :'biz_a1')
  and (select count(*) = 0 from public.purchase_orders where business_id = :'biz_a1')
  and (select count(*) = 0 from public.purchase_order_lines where business_id = :'biz_a1')
  and (select count(*) = 0 from public.production_orders where business_id = :'biz_a1')
  and (select count(*) = 0 from public.production_order_lines where business_id = :'biz_a1')
  and (select count(*) = 0 from public.production_material_requirements where business_id = :'biz_a1')
  and (select count(*) = 0 from public.production_material_usages where business_id = :'biz_a1')
  and (select count(*) = 0 from public.inventory_transfers where business_id = :'biz_a1')
  and (select count(*) = 0 from public.expenses where business_id = :'biz_a1')
  and (select count(*) = 0 from public.activity_events where business_id = :'biz_a1')
  and (select count(*) = 0 from public.idempotency_records where business_id = :'biz_a1'),
  'new business modules initialize with no records'
);

select set_config('app.active_business_id', :'biz_a1', false);
insert into public.locations (
  owner_id, business_category, id, name, address
) values
  (auth.uid(), 'all-businesses', 'warehouse', 'Warehouse', ''),
  (auth.uid(), 'all-businesses', 'shop', 'Shop', '');

select public.save_my_business_inventory_item(
  :'biz_a1'::uuid, 'all-businesses',
  jsonb_build_object('id','flour-1','name','Flour','sku','FL-1','type','Raw Material',
    'category','Ingredients','quantity',20,'unit','kg','costPerUnit',1.5,
    'currencyCode','USD','sellingPrice',null,'sellingPriceCurrencyCode','USD',
    'reorderLevel',2,'location','Warehouse'),
  'item-flour'
);
select public.save_my_business_inventory_item(
  :'biz_a1'::uuid, 'all-businesses',
  jsonb_build_object('id','bread-1','name','Bread','sku','BR-1','type','Finished Product',
    'category','Bakery','quantity',5,'unit','pieces','costPerUnit',2,
    'currencyCode','USD','sellingPrice',8,'sellingPriceCurrencyCode','USD',
    'reorderLevel',1,'location','Warehouse'),
  'item-bread'
);

select public.record_my_business_stock_in(
  :'biz_a1'::uuid, 'all-businesses',
  jsonb_build_object('id','flour-1','name','Flour','sku','FL-1','type','Raw Material',
    'category','Ingredients','quantity',20,'unit','kg','costPerUnit',1.75,
    'currencyCode','USD','sellingPrice',null,'sellingPriceCurrencyCode','USD',
    'reorderLevel',2,'location','Warehouse','supplier','Mill Co','batchNumber','LOT-1'),
  4, 'Received delivery', current_date, 'stock-in-1', 'invoice INV-1', 'Warehouse'
);
select public.record_my_business_stock_in(
  :'biz_a1'::uuid, 'all-businesses',
  jsonb_build_object('id','flour-1','name','Flour','sku','FL-1','type','Raw Material',
    'category','Ingredients','quantity',20,'unit','kg','costPerUnit',1.75,
    'currencyCode','USD','sellingPrice',null,'sellingPriceCurrencyCode','USD',
    'reorderLevel',2,'location','Warehouse','supplier','Mill Co','batchNumber','LOT-1'),
  4, 'Received delivery', current_date, 'stock-in-1', 'invoice INV-1', 'Warehouse'
);
select pg_temp.assert_true(
  (select quantity = 24 and cost_per_unit = 1.75
    and item_data->>'supplier' = 'Mill Co'
    and item_data->>'batchNumber' = 'LOT-1'
    and (item_data->'stockByLocation'->>'Warehouse')::numeric = 24
    from public.inventory_items where business_id = :'biz_a1' and id = 'flour-1')
  and (select count(*) = 1 from public.inventory_movements
    where business_id = :'biz_a1' and movement_type = 'Stock In' and reason = 'Received delivery')
  and (select count(*) = 1 from public.inventory_movements
    where business_id = :'biz_a1' and movement_type = 'Stock In'
      and movement_data->>'batchNumber' = 'LOT-1'),
  'stock-in applies quantity, movement, location and metadata once'
);
select pg_temp.expect_error(
  format(
    'select public.record_my_business_stock_in(%L::uuid,%L,%L::jsonb,4,%L,current_date,%L,%L,%L)',
    :'biz_a1', 'all-businesses',
    '{"id":"flour-1","name":"Flour","sku":"FL-1","type":"Raw Material","category":"Ingredients","quantity":20,"unit":"kg","costPerUnit":"not-a-number","currencyCode":"USD","reorderLevel":2,"location":"Warehouse"}',
    'Metadata failure', 'stock-in-metadata-failure', '', 'Warehouse'
  ),
  '22P02',
  'stock-in metadata failure rolls back every related write'
);
select pg_temp.assert_true(
  (select quantity = 24 from public.inventory_items where business_id = :'biz_a1' and id = 'flour-1'),
  'failed stock-in rolls back its quantity change'
);
select pg_temp.assert_true(
  (select count(*) = 1 from public.inventory_movements
    where business_id = :'biz_a1' and reason = 'Received delivery')
  and (select count(*) = 0 from public.inventory_movements
    where business_id = :'biz_a1' and reason = 'Metadata failure'),
  'failed stock-in rolls back its movement'
);
select pg_temp.assert_true(
  (select count(*) = 0 from public.idempotency_records
    where owner_id = auth.uid() and idempotency_key = :'biz_a1' || ':stock-in:stock-in-metadata-failure'),
  'failed stock-in rolls back its idempotency record'
);
select pg_temp.assert_true(
  (select count(*) = 1 from public.activity_events
    where business_id = :'biz_a1' and description = 'Stock In recorded for Flour'),
  'failed stock-in rolls back its activity event'
);
select pg_temp.expect_error(
  format(
    'select public.record_my_business_stock_in(%L::uuid,%L,%L::jsonb,5,%L,current_date,%L,%L,%L)',
    :'biz_a1', 'all-businesses',
    '{"id":"flour-1","name":"Flour","sku":"FL-1","type":"Raw Material","category":"Ingredients","quantity":20,"unit":"kg","costPerUnit":1.75,"currencyCode":"USD","reorderLevel":2,"location":"Warehouse"}',
    'Different request', 'stock-in-1', '', 'Warehouse'
  ),
  'P0001',
  'stock-in rejects an idempotency key reused for a different request'
);
select pg_temp.expect_error(
  format(
    'select public.record_my_business_inventory_movement(%L::uuid,%L,%L,-1000,%L,%L,current_date,%L,%L)',
    :'biz_a1', 'all-businesses', 'bread-1', 'Stock Out',
    'Insufficient stock test', 'insufficient-stock', ''
  ),
  'P0001',
  'stock-out rejects a movement that would create a negative balance'
);
select pg_temp.assert_true(
  (select quantity = 5 from public.inventory_items where business_id = :'biz_a1' and id = 'bread-1')
  and (select count(*) = 0 from public.inventory_movements
    where business_id = :'biz_a1' and reason = 'Insufficient stock test'),
  'insufficient stock failure leaves inventory and movement history unchanged'
);

select public.record_my_business_inventory_movement(
  :'biz_a1'::uuid, 'all-businesses', 'flour-1', -2,
  'Stock Out', 'Kitchen use', current_date, 'stock-out-1', 'Test consumption'
);
select pg_temp.assert_true(
  (select quantity = 22 from public.inventory_items where business_id = :'biz_a1' and id = 'flour-1'),
  'stock-out commits inventory movement and updated balance'
);

select public.record_my_business_inventory_transfer(
  :'biz_a1'::uuid, 'all-businesses', 'flour-1', 'warehouse', 'shop', 2,
  current_date, 'Restock shop', 'transfer-1'
);
select public.record_my_business_inventory_transfer(
  :'biz_a1'::uuid, 'all-businesses', 'flour-1', 'warehouse', 'shop', 2,
  current_date, 'Restock shop', 'transfer-1'
);
select pg_temp.assert_true(
  (select count(*) = 1 from public.inventory_transfers
    where business_id = :'biz_a1' and item_id = 'flour-1')
  and (select (item_data->'stockByLocation'->>'Warehouse')::numeric = 20
    and (item_data->'stockByLocation'->>'Shop')::numeric = 2
    from public.inventory_items where business_id = :'biz_a1' and id = 'flour-1'),
  'transfer is idempotent and preserves its source/destination quantities'
);

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (public.create_my_business('User B custom business', '', '{}'::jsonb)->>'id') as biz_b1 \gset
select pg_temp.assert_true(
  (select count(*) = 0 from public.inventory_items where business_id = :'biz_a1')
  and (select count(*) = 0 from public.inventory_items where business_id = :'biz_b1'),
  'RLS hides user A records and user B business starts empty'
);
select pg_temp.expect_error(
  format(
    'select public.record_my_business_stock_in(%L::uuid,%L,%L::jsonb,1,%L,current_date,%L,%L,%L)',
    :'biz_a1', 'all-businesses',
    '{"id":"flour-1","name":"Flour","sku":"FL-1","type":"Raw Material","category":"Ingredients","quantity":1,"unit":"kg","costPerUnit":1,"currencyCode":"USD","reorderLevel":0}',
    'Unauthorized', 'cross-owner-stock-in', '', 'Warehouse'
  ),
  'P0001',
  'an authenticated user cannot mutate another owner business'
);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select set_config('app.active_business_id', :'biz_a2', false);
select public.save_my_business_inventory_item(
  :'biz_a2'::uuid, 'all-businesses',
  jsonb_build_object('id','flour-a2','name','Other Flour','sku','FL-A2','type','Raw Material',
    'category','Ingredients','quantity',1,'unit','kg','costPerUnit',1,
    'currencyCode','USD','sellingPrice',null,'sellingPriceCurrencyCode','USD',
    'reorderLevel',0,'location','Back Room'),
  'item-flour-a2'
);
select pg_temp.expect_error(
  format(
    'select public.record_my_business_stock_in(%L::uuid,%L,%L::jsonb,1,%L,current_date,%L,%L,%L)',
    :'biz_a1', 'all-businesses',
    '{"id":"flour-a2","name":"Other Flour","sku":"FL-A2","type":"Raw Material","category":"Ingredients","quantity":1,"unit":"kg","costPerUnit":1,"currencyCode":"USD","reorderLevel":0}',
    'Wrong business', 'cross-business-stock-in', '', 'Warehouse'
  ),
  'P0001',
  'an item in another business cannot be used in a stock transaction'
);

select set_config('app.active_business_id', :'biz_a1', false);
insert into public.customers (owner_id, business_category, id, name, customer_data)
values (auth.uid(), 'all-businesses', 'customer-1', 'Cafe', '{}'::jsonb);
insert into public.suppliers (owner_id, business_category, id, name, supplier_data)
values (auth.uid(), 'all-businesses', 'supplier-1', 'Mill Co', '{}'::jsonb);

select public.save_my_business_sales_order(
  :'biz_a1'::uuid, 'all-businesses',
  jsonb_build_object('id','sale-1','customerId','customer-1','customer','Cafe',
    'orderDate',current_date::text,'status','Completed','currencyCode','USD',
    'lines',jsonb_build_array(jsonb_build_object('itemId','bread-1','quantity',2,'unitPrice',8))),
  'sale-1'
);
select public.save_my_business_sales_order(
  :'biz_a1'::uuid, 'all-businesses',
  jsonb_build_object('id','sale-1','customerId','customer-1','customer','Cafe',
    'orderDate',current_date::text,'status','Completed','currencyCode','USD',
    'lines',jsonb_build_array(jsonb_build_object('itemId','bread-1','quantity',2,'unitPrice',8))),
  'sale-1'
);
select pg_temp.assert_true(
  (select quantity = 3 from public.inventory_items where business_id = :'biz_a1' and id = 'bread-1')
  and (select count(*) = 1 from public.sales_orders where business_id = :'biz_a1' and id = 'sale-1'),
  'sale commits once and duplicate request does not deduct stock twice'
);
select public.record_my_business_sales_return(
  :'biz_a1'::uuid, 'all-businesses',
  jsonb_build_object('id','return-1','orderId','sale-1','date',current_date::text,
    'notes','Customer return',
    'lines',jsonb_build_array(jsonb_build_object('itemId','bread-1','quantity',1))),
  'return-1'
);
select public.record_my_business_sales_return(
  :'biz_a1'::uuid, 'all-businesses',
  jsonb_build_object('id','return-1','orderId','sale-1','date',current_date::text,
    'notes','Customer return',
    'lines',jsonb_build_array(jsonb_build_object('itemId','bread-1','quantity',1))),
  'return-1'
);
select pg_temp.assert_true(
  (select quantity = 4 from public.inventory_items where business_id = :'biz_a1' and id = 'bread-1')
  and (select count(*) = 1 from public.sales_returns where business_id = :'biz_a1' and id = 'return-1'),
  'return restores stock and records the return atomically'
);
reset role;
select pg_temp.expect_error(
  format(
    'insert into public.sales_order_lines(owner_id,business_category,business_id,order_id,item_id,quantity,unit_price,item_name_snapshot,sku_snapshot,unit_snapshot) values (%L::uuid,%L,%L::uuid,%L,%L,1,1,%L,%L,%L)',
    '00000000-0000-0000-0000-000000000001','all-businesses',:'biz_a1','sale-1',
    'flour-a2','Other Flour','FL-A2','kg'
  ),
  '23503',
  'composite business foreign key prevents a line from using another business item'
);
set role authenticated;

select public.save_my_business_purchase_order(
  :'biz_a1'::uuid, 'all-businesses',
  jsonb_build_object('id','purchase-1','supplierId','supplier-1',
    'orderDate',current_date::text,'expectedDate',current_date::text,
    'status','Ordered','currencyCode','USD',
    'lines',jsonb_build_array(jsonb_build_object('itemId','flour-1','unit','kg',
      'quantity',5,'unitCost',2,'receivedQuantity',0))),
  'purchase-1'
);
select public.save_my_business_purchase_order(
  :'biz_a1'::uuid, 'all-businesses',
  jsonb_build_object('id','purchase-1','supplierId','supplier-1',
    'orderDate',current_date::text,'expectedDate',current_date::text,
    'status','Partially Received','currencyCode','USD',
    'lines',jsonb_build_array(jsonb_build_object('itemId','flour-1','unit','kg',
      'quantity',5,'unitCost',2,'receivedQuantity',3))),
  'purchase-1-receipt'
);
select public.save_my_business_purchase_order(
  :'biz_a1'::uuid, 'all-businesses',
  jsonb_build_object('id','purchase-1','supplierId','supplier-1',
    'orderDate',current_date::text,'expectedDate',current_date::text,
    'status','Partially Received','currencyCode','USD',
    'lines',jsonb_build_array(jsonb_build_object('itemId','flour-1','unit','kg',
      'quantity',5,'unitCost',2,'receivedQuantity',3))),
  'purchase-1-receipt'
);
select pg_temp.assert_true(
  (select quantity = 25 from public.inventory_items where business_id = :'biz_a1' and id = 'flour-1')
  and (select count(*) = 1 from public.purchase_orders where business_id = :'biz_a1' and id = 'purchase-1')
  and (select count(*) = 1 from public.inventory_movements
    where business_id = :'biz_a1' and movement_type = 'Purchase receipt'),
  'purchase receipt updates inventory once and stores its order'
);

select public.save_my_business_recipe(
  :'biz_a1'::uuid, 'all-businesses', 'bread-1',
  jsonb_build_array(jsonb_build_object('id','bread-flour','materialId','flour-1',
    'quantity',1,'unit','kg'))
);
select public.save_my_business_production_order(
  :'biz_a1'::uuid, 'all-businesses',
  jsonb_build_object('id','production-1','customer','Cafe',
    'orderDate',current_date::text,'deliveryDate',current_date::text,
    'lines',jsonb_build_array(jsonb_build_object('productId','bread-1','quantity',2))),
  'production-order-1'
);
select public.confirm_my_business_production_order(
  :'biz_a1'::uuid, 'all-businesses', 'production-1', 'production-confirm-1'
);
select pg_temp.assert_true(
  (select count(*) = 1 from public.inventory_reservations
    where business_id = :'biz_a1' and source_type = 'production' and source_id = 'production-1'
      and quantity = 2),
  'production confirmation reserves materials'
);
select pg_temp.expect_error(
  format(
    'select public.record_my_business_inventory_movement(%L::uuid,%L,%L,-24,%L,%L,current_date,%L,%L)',
    :'biz_a1','all-businesses','flour-1','Stock Out','Reserved stock test','reserved-stockout',''
  ),
  'P0001',
  'stock-out cannot consume inventory reserved for production'
);
select public.transition_my_business_production_order(
  :'biz_a1'::uuid, 'all-businesses', 'production-1', 'start', null, 'production-start-1'
);
select public.transition_my_business_production_order(
  :'biz_a1'::uuid, 'all-businesses', 'production-1', 'produce',
  jsonb_build_array(jsonb_build_object('materialId','flour-1','quantity',1.5)),
  'production-produce-1'
);
select public.transition_my_business_production_order(
  :'biz_a1'::uuid, 'all-businesses', 'production-1', 'produce',
  jsonb_build_array(jsonb_build_object('materialId','flour-1','quantity',1.5)),
  'production-produce-1'
);
select pg_temp.assert_true(
  (select quantity = 23.5 from public.inventory_items where business_id = :'biz_a1' and id = 'flour-1')
  and (select quantity = 6 from public.inventory_items where business_id = :'biz_a1' and id = 'bread-1')
  and (select count(*) = 0 from public.inventory_reservations
    where business_id = :'biz_a1' and source_type = 'production' and source_id = 'production-1')
  and (select count(*) = 1 from public.production_material_usages
    where business_id = :'biz_a1' and order_id = 'production-1'),
  'production consumes material, creates output and releases reservation once'
);
select pg_temp.assert_true(
  (select (item_data->'stockByLocation'->>'Warehouse')::numeric = 21.5
    and (item_data->'stockByLocation'->>'Shop')::numeric = 2
    from public.inventory_items where business_id = :'biz_a1' and id = 'flour-1'),
  'purchases and production consumption update material location balances'
);
select pg_temp.assert_true(
  (select (item_data->'stockByLocation'->>'Warehouse')::numeric = 6
    from public.inventory_items where business_id = :'biz_a1' and id = 'bread-1'),
  'sales, returns and production output update finished-product location balances'
);
select public.transition_my_business_production_order(
  :'biz_a1'::uuid, 'all-businesses', 'production-1', 'complete', null, 'production-complete-1'
);
select pg_temp.assert_true(
  (select (item_data->'stockByLocation'->>'Warehouse')::numeric = 4
    from public.inventory_items where business_id = :'biz_a1' and id = 'bread-1'),
  'production dispatch updates the finished-product location balance'
);

select set_config('request.jwt.claim.sub', '', false);
select pg_temp.assert_true(
  auth.uid() is null
  and (select count(*) = 0 from public.inventory_items where business_id = :'biz_a1'),
  'unauthenticated session cannot read persisted records'
);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select pg_temp.assert_true(
  (select count(*) = 1 from public.inventory_items
    where business_id = :'biz_a1' and id = 'flour-1' and quantity = 23.5)
  and (select count(*) = 0 from public.inventory_items where business_id = :'biz_a2' and id = 'flour-1'),
  're-authentication and business switching retain only the selected business records'
);

reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000003';
set role authenticated;
select (public.create_my_business('Backfill Business', '', '{}'::jsonb)->>'id') as biz_c1 \gset
select set_config('app.active_business_id', '', false);
insert into public.business_workspaces (owner_id, application_data, revision)
values (
  auth.uid(),
  jsonb_build_object(
    'businessCategory','all-businesses',
    'workspaces',jsonb_build_object('all-businesses',jsonb_build_object(
      'items',jsonb_build_array(
        jsonb_build_object('id','legacy-good','name','Legacy Flour','sku','LEG-1',
          'type','Raw Material','category','Ingredients','quantity',5,'unit','kg',
          'costPerUnit',1.2,'currencyCode','USD','reorderLevel',0),
        jsonb_build_object('id','legacy-bad','name','Legacy Bad','sku','LEG-2',
          'type','Raw Material','category','Ingredients','quantity',1,'unit','','reorderLevel',0)
      )
    ))
  ),
  1
);
select public.backfill_my_legacy_workspace() as partial_report \gset
select pg_temp.assert_true(
  :'partial_report'::jsonb->>'status' = 'partial'
  and (:'partial_report'::jsonb->>'failureCount')::integer > 0
  and (select count(*) = 1 from public.inventory_items
    where business_id = :'biz_c1' and id = 'legacy-good')
  and (select count(*) = 0 from public.inventory_items
    where business_id = :'biz_c1' and id = 'legacy-bad'),
  'legacy backfill imports valid records and reports invalid records'
);
update public.business_workspaces
set application_data = jsonb_set(
  application_data, '{workspaces,all-businesses,items,1,unit}', '"kg"'::jsonb
), revision = revision + 1
where owner_id = auth.uid();
select public.backfill_my_legacy_workspace() as completed_report \gset
select :'completed_report'::jsonb as backfill_retry_report;
select pg_temp.assert_true(
  :'completed_report'::jsonb->>'status' = 'complete'
  and (:'completed_report'::jsonb->>'importedRecords')::integer >= 1
  and (select count(*) = 1 from public.inventory_items
    where business_id = :'biz_c1' and id = 'legacy-bad')
  and (select count(*) = 1 from public.business_workspaces where owner_id = auth.uid()),
  'legacy backfill retry imports repaired records and retains the original JSON workspace'
);
select public.backfill_my_legacy_workspace() as repeated_report \gset
select pg_temp.assert_true(
  :'repeated_report'::jsonb->>'status' = 'complete'
  and (select attempts = 2 from public.normalized_backfill_runs where owner_id = auth.uid()),
  'completed backfill requests are idempotent'
);

reset role;
select 'PASS: local PostgreSQL integration scenarios completed' as result;
