import assert from 'node:assert/strict'
import test from 'node:test'
import {
  createBusinessDataRepository,
  createBusinessRepository,
} from './cloudBusinessRepository.js'

function createClient({ responses = {}, rpcResponses = {} } = {}) {
  const calls = []
  const client = {
    calls,
    auth: {
      async getUser() {
        return { data: { user: { id: 'user-1' } }, error: null }
      },
    },
    from(table) {
      const call = { type: 'query', table, filters: [], action: 'select' }
      calls.push(call)
      const query = {
        select(columns) {
          call.columns = columns
          return query
        },
        eq(column, value) {
          call.filters.push(['eq', column, value])
          return query
        },
        is(column, value) {
          call.filters.push(['is', column, value])
          return query
        },
        in(column, values) {
          call.filters.push(['in', column, values])
          return query
        },
        order(column, options) {
          call.order = [...(call.order ?? []), [column, options]]
          return query
        },
        range(from, to) {
          call.range = [from, to]
          return query
        },
        insert(payload) {
          call.action = 'insert'
          call.payload = payload
          return query
        },
        update(payload) {
          call.action = 'update'
          call.payload = payload
          return query
        },
        delete() {
          call.action = 'delete'
          return query
        },
        maybeSingle() {
          return Promise.resolve(execute())
        },
        single() {
          return Promise.resolve(execute())
        },
        then(resolve, reject) {
          return Promise.resolve(execute()).then(resolve, reject)
        },
      }
      let executed = false
      function execute() {
        if (executed) return call.result
        executed = true
        const configured = responses[table]
        const fallback = call.action === 'select'
          ? { data: [], error: null }
          : { data: call.action === 'delete' ? { id: call.payload?.id } : call.payload, error: null }
        call.result = typeof configured === 'function' ? configured(call) : configured ?? fallback
        if (call.range && Array.isArray(call.result?.data)) {
          call.result = {
            ...call.result,
            data: call.result.data.slice(call.range[0], call.range[1] + 1),
          }
        }
        return call.result
      }
      return query
    },
    async rpc(name, parameters) {
      calls.push({ type: 'rpc', name, parameters })
      const configured = rpcResponses[name]
      if (typeof configured === 'function') return configured(parameters)
      return configured ?? { data: { id: 'business-1', name: 'Custom Business' }, error: null }
    },
  }
  return client
}

const context = { businessId: 'business-1', businessCategory: 'all-businesses' }

test('new business creation does not create sample or module records', async () => {
  const client = createClient()
  const business = await createBusinessRepository(client).create({
    name: 'My Completely Custom Business Name',
    businessType: 'Handmade custom products',
  })

  assert.equal(business.name, 'Custom Business')
  assert.deepEqual(client.calls, [{
    type: 'rpc',
    name: 'create_my_business',
    parameters: {
      p_name: 'My Completely Custom Business Name',
      p_business_type: 'Handmade custom products',
      p_profile: {},
    },
  }])
})

test('business lists return an empty array and are owner scoped', async () => {
  const client = createClient()
  const businesses = await createBusinessRepository(client).list()

  assert.deepEqual(businesses, [])
  assert.deepEqual(client.calls[0].filters, [
    ['eq', 'owner_id', 'user-1'],
    ['is', 'archived_at', null],
  ])
})

test('empty module datasets remain empty and every read is business scoped', async () => {
  const client = createClient()
  const repository = createBusinessDataRepository(client, context)

  const results = await Promise.all([
    repository.inventory.list(),
    repository.inventory.movements(),
    repository.inventoryCategories.list(),
    repository.customers.list(),
    repository.suppliers.list(),
    repository.locations.list(),
    repository.sales.listOrders(),
    repository.sales.listReturns(),
    repository.purchases.listOrders(),
    repository.production.listOrders(),
    repository.orders.list(),
    repository.recipes.list(),
    repository.expenses.list(),
    repository.activity.list(),
  ])

  assert.deepEqual(results, results.map(() => []))
  assert.ok(client.calls.length > 0)
  for (const call of client.calls) {
    if (call.type !== 'query') continue
    assert.ok(call.filters.some(([operator, column, value]) =>
      operator === 'eq' && column === 'business_id' && value === context.businessId), call.table)
    assert.ok(call.filters.some(([operator, column, value]) =>
      operator === 'eq' && column === 'business_category' && value === context.businessCategory), call.table)
  }
})

test('normalized repository reads every page beyond the PostgREST row limit', async () => {
  const rows = Array.from({ length: 501 }, (_, index) => ({
    id: `customer-${index}`,
    name: `Customer ${index}`,
  }))
  const client = createClient({
    responses: {
      customers: () => ({ data: rows, error: null }),
    },
  })
  const result = await createBusinessDataRepository(client, context).customers.list()

  assert.equal(result.length, rows.length)
  assert.deepEqual(client.calls.filter(({ table }) => table === 'customers').map(({ range }) => range), [
    [0, 499],
    [500, 999],
  ])
})

test('switching repositories switches every query to the selected business', async () => {
  const client = createClient()
  await createBusinessDataRepository(client, {
    businessId: 'business-A',
    businessCategory: 'all-businesses',
  }).customers.list()
  await createBusinessDataRepository(client, {
    businessId: 'business-B',
    businessCategory: 'all-businesses',
  }).customers.list()

  assert.deepEqual(client.calls.map((call) =>
    call.filters.find(([operator, column]) => operator === 'eq' && column === 'business_id')[2]), [
    'business-A',
    'business-B',
  ])
})

test('simple record writes cannot override owner or business scope', async () => {
  const client = createClient({
    responses: {
      customers: (call) => ({ data: call.payload, error: null }),
    },
  })
  const repository = createBusinessDataRepository(client, context)
  await repository.customers.create({
    id: 'customer-1',
    name: 'Customer',
    owner_id: 'attacker',
    business_id: 'other-business',
    business_category: 'home-foods',
  })

  const call = client.calls[0]
  assert.equal(call.action, 'insert')
  assert.equal(call.payload.owner_id, 'user-1')
  assert.equal(call.payload.business_id, context.businessId)
  assert.equal(call.payload.business_category, context.businessCategory)
})

test('stock and sales writes call business-aware transactional RPCs', async () => {
  const client = createClient()
  const repository = createBusinessDataRepository(client, context)

  await repository.inventory.recordMovement({
    itemId: 'item-1',
    delta: -2,
    type: 'Stock Out',
    date: '2026-12-03',
    idempotencyKey: 'movement-1',
  })
  await repository.sales.saveOrder({ id: 'sale-1', lines: [] }, 'sale-key-1')

  assert.deepEqual(client.calls.map(({ name, parameters }) => [name, parameters]), [
    ['record_my_business_inventory_movement', {
      p_business_id: context.businessId,
      p_business_category: context.businessCategory,
      p_item_id: 'item-1',
      p_delta: -2,
      p_movement_type: 'Stock Out',
      p_reason: '',
      p_movement_date: '2026-12-03',
      p_idempotency_key: 'movement-1',
      p_notes: '',
    }],
    ['save_my_business_sales_order', {
      p_business_id: context.businessId,
      p_business_category: context.businessCategory,
      p_order: { id: 'sale-1', lines: [] },
      p_idempotency_key: 'sale-key-1',
    }],
  ])
})

test('stock-in sends quantity, movement, metadata, and location through one business RPC', async () => {
  const client = createClient()
  const repository = createBusinessDataRepository(client, context)
  const item = {
    id: 'item-1',
    name: 'Flour',
    sku: 'FLOUR-1',
    type: 'Raw Material',
    unit: 'kg',
    quantity: 8,
    costPerUnit: 2.5,
    currencyCode: 'USD',
    supplier: 'Supplier 1',
    location: 'Warehouse',
    batchNumber: 'B-10',
  }

  await repository.inventory.stockIn({
    item,
    delta: 4,
    reason: 'Received',
    date: '2026-12-03',
    notes: 'Delivery note',
    location: 'Warehouse',
    idempotencyKey: 'stock-in-1',
  })

  assert.deepEqual(client.calls, [{
    type: 'rpc',
    name: 'record_my_business_stock_in',
    parameters: {
      p_business_id: context.businessId,
      p_business_category: context.businessCategory,
      p_item: item,
      p_delta: 4,
      p_reason: 'Received',
      p_movement_date: '2026-12-03',
      p_idempotency_key: 'stock-in-1',
      p_notes: 'Delivery note',
      p_location_name: 'Warehouse',
    },
  }])
})

test('stock-in retries preserve the idempotency key and do not add frontend follow-up writes', async () => {
  const client = createClient()
  const repository = createBusinessDataRepository(client, context)
  const movement = {
    item: { id: 'item-1', name: 'Flour', sku: 'FLOUR-1', type: 'Raw Material', unit: 'kg', quantity: 8 },
    delta: 4,
    date: '2026-12-03',
    idempotencyKey: 'retryable-stock-in',
  }

  await repository.inventory.stockIn(movement)
  await repository.inventory.stockIn(movement)

  assert.equal(client.calls.length, 2)
  assert.ok(client.calls.every(({ name }) => name === 'record_my_business_stock_in'))
  assert.ok(client.calls.every(({ parameters }) => parameters.p_idempotency_key === 'retryable-stock-in'))
})

test('stock-in RPC failures are surfaced without separate inventory writes', async () => {
  const client = createClient({
    rpcResponses: {
      record_my_business_stock_in: { data: null, error: { message: 'metadata constraint failed' } },
    },
  })
  const repository = createBusinessDataRepository(client, context)

  await assert.rejects(repository.inventory.stockIn({
    item: { id: 'item-1' },
    delta: 1,
    date: '2026-12-03',
    idempotencyKey: 'failed-stock-in',
  }), /metadata constraint failed/)
  assert.equal(client.calls.length, 1)
  assert.equal(client.calls[0].name, 'record_my_business_stock_in')
})

test('stock-in rejects zero or negative quantities before making a database request', async () => {
  const client = createClient()
  const repository = createBusinessDataRepository(client, context)
  const request = {
    item: { id: 'item-1' },
    date: '2026-12-03',
    idempotencyKey: 'invalid-stock-in',
  }

  assert.throws(() => repository.inventory.stockIn({ ...request, delta: 0 }), /invalid/i)
  assert.throws(() => repository.inventory.stockIn({ ...request, delta: -1 }), /invalid/i)
  assert.deepEqual(client.calls, [])
})

test('repository refuses reads without an explicit business scope', () => {
  const client = createClient()
  assert.throws(
    () => createBusinessDataRepository(client, { businessCategory: 'all-businesses' }),
    /business ID/i,
  )
})

test('database and authentication errors are surfaced instead of becoming empty records', async () => {
  const client = createClient({
    responses: {
      customers: { data: null, error: { message: 'permission denied' } },
    },
  })
  const repository = createBusinessDataRepository(client, context)
  await assert.rejects(repository.customers.list(), /permission denied/)
})
