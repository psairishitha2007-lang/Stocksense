import assert from 'node:assert/strict'
import test from 'node:test'
import { loadNormalizedBusinessApplication } from './cloudBusinessAdapter.js'
import { createEmptyWorkspaces } from './categoryInventoryData.js'

function createClient(rows) {
  const calls = []
  return {
    calls,
    auth: {
      async getUser() {
        return { data: { user: { id: 'user-1' } }, error: null }
      },
    },
    from(table) {
      const call = { table, filters: [] }
      calls.push(call)
      const query = {
        select() { return query },
        eq(column, value) { call.filters.push([column, value]); return query },
        is(column, value) { call.filters.push([column, value]); return query },
        in(column, value) { call.filters.push([column, value]); return query },
        order() { return query },
        range() { return query },
        then(resolve, reject) {
          const businessId = call.filters.find(([column]) => column === 'business_id')?.[1]
          const data = (rows[table] ?? []).filter((row) =>
            row.business_id === undefined || row.business_id === businessId)
          return Promise.resolve({ data, error: null }).then(resolve, reject)
        },
      }
      return query
    },
    async rpc() {
      return { data: null, error: null }
    },
  }
}

const business = (id) => ({
  id,
  name: `Business ${id}`,
  business_type: 'Custom business',
  profile: { category: 'all-businesses' },
  is_default: false,
})

test('normalized hydration isolates businesses and does not seed a new business from legacy demos', async () => {
  const client = createClient({
    inventory_items: [
      {
        owner_id: 'user-1',
        business_id: 'business-A',
        business_category: 'all-businesses',
        id: 'item-A',
        name: 'Business A item',
        sku: 'A-1',
        category: 'A',
        item_type: 'Resale Product',
        quantity: 3,
        unit: 'pieces',
        reorder_level: 1,
        item_data: {},
      },
      {
        owner_id: 'user-1',
        business_id: 'business-B',
        business_category: 'all-businesses',
        id: 'item-B',
        name: 'Business B item',
        sku: 'B-1',
        category: 'B',
        item_type: 'Resale Product',
        quantity: 8,
        unit: 'pieces',
        reorder_level: 1,
        item_data: {},
      },
    ],
  })
  const legacyApplication = {
    businessCategory: 'all-businesses',
    workspaces: createEmptyWorkspaces(),
  }
  legacyApplication.workspaces['all-businesses'].items = [{ id: 'legacy-example', name: 'Legacy example' }]

  const [businessA, businessB] = await Promise.all([
    loadNormalizedBusinessApplication(client, business('business-A'), legacyApplication),
    loadNormalizedBusinessApplication(client, business('business-B'), legacyApplication),
  ])

  assert.deepEqual(businessA.workspaces['all-businesses'].items.map(({ id }) => id), ['item-A'])
  assert.deepEqual(businessB.workspaces['all-businesses'].items.map(({ id }) => id), ['item-B'])
  assert.ok(client.calls.every((call) =>
    call.filters.some(([column, value]) => column === 'business_id' && ['business-A', 'business-B'].includes(value))))
  assert.deepEqual(businessA.workspaces['all-businesses'].salesOrders, [])
  assert.deepEqual(businessA.workspaces['all-businesses'].customers, [])
})

test('new normalized businesses hydrate as empty without legacy fallback records', async () => {
  const client = createClient({})
  const legacyApplication = {
    businessCategory: 'all-businesses',
    workspaces: createEmptyWorkspaces(),
  }
  legacyApplication.workspaces['all-businesses'].items = [{ id: 'legacy-example', name: 'Legacy example' }]

  const application = await loadNormalizedBusinessApplication(client, business('business-new'), legacyApplication)

  for (const workspace of Object.values(application.workspaces)) {
    assert.deepEqual(workspace.items, [])
    assert.deepEqual(workspace.salesOrders, [])
    assert.deepEqual(workspace.purchaseOrders, [])
    assert.deepEqual(workspace.customers, [])
    assert.deepEqual(workspace.suppliers, [])
    assert.deepEqual(workspace.expenses, [])
  }
})
