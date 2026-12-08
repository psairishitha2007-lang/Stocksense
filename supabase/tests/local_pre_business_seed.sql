insert into auth.users (id)
values ('00000000-0000-0000-0000-000000000004');

insert into public.business_workspaces (owner_id, application_data, revision)
values (
  '00000000-0000-0000-0000-000000000004',
  '{
    "organization": {
      "organizationName": "Legacy Wholesale",
      "businessType": "Specialty retail"
    },
    "workspaces": {
      "all-businesses": {
        "items": [
          {
            "id": "legacy-existing",
            "name": "Legacy stock",
            "sku": "OLD-1",
            "type": "Raw Material",
            "category": "Legacy",
            "quantity": 7,
            "unit": "kg",
            "costPerUnit": 2,
            "currencyCode": "USD",
            "reorderLevel": 1
          }
        ]
      }
    }
  }'::jsonb,
  1
);

insert into public.business_profiles (owner_id, profile)
values (
  '00000000-0000-0000-0000-000000000004',
  '{"retainedMarker":"legacy-profile"}'::jsonb
);

insert into public.inventory_items (
  owner_id, business_category, id, name, sku, item_type, category,
  quantity, unit, cost_per_unit, currency_code, selling_price,
  selling_price_currency_code, reorder_level, item_data
)
values (
  '00000000-0000-0000-0000-000000000004',
  'all-businesses',
  'legacy-existing',
  'Legacy stock',
  'OLD-1',
  'Raw Material',
  'Legacy',
  7,
  'kg',
  2,
  'USD',
  null,
  null,
  1,
  '{"id":"legacy-existing","name":"Legacy stock","quantity":7,"unit":"kg"}'::jsonb
);
