import { BUSINESS_CATEGORIES } from './businessData.js'

const BUSINESS_CATEGORY_IDS = new Set(BUSINESS_CATEGORIES.map(({ id }) => id))
const DEFAULT_SELECT = '*'
const QUERY_PAGE_SIZE = 500
const STABLE_ORDER_COLUMNS = {
  production_material_requirements: ['order_id', 'material_item_id'],
  production_material_usages: ['order_id', 'material_item_id'],
  recipe_components: ['product_item_id', 'id'],
}

function isRecord(value) {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value)
}

function requireClient(client) {
  if (!client || typeof client.from !== 'function' || typeof client.rpc !== 'function') {
    throw new TypeError('A configured Supabase client is required for normalized business data.')
  }
}

function requireBusinessContext(context) {
  if (!isRecord(context)
    || typeof context.businessId !== 'string'
    || !context.businessId.trim()
    || !BUSINESS_CATEGORY_IDS.has(context.businessCategory)) {
    throw new TypeError('A business ID and supported workspace category are required.')
  }
}

function requireRecord(value, label) {
  if (!isRecord(value)) throw new TypeError(`${label} must be an object.`)
  return value
}

function requireArray(value, label) {
  if (!Array.isArray(value)) throw new TypeError(`${label} must be an array.`)
  return value
}

function requireId(value, label = 'Record ID') {
  if (typeof value !== 'string' || !value.trim()) throw new TypeError(`${label} is required.`)
  return value.trim()
}

function requireKey(value = globalThis.crypto?.randomUUID?.()) {
  const key = value ?? `request-${Date.now()}-${Math.random().toString(36).slice(2)}`
  if (typeof key !== 'string' || !key.trim()) throw new TypeError('An idempotency key is required.')
  return key
}

function lazyOwnerId(client) {
  let ownerIdPromise
  return () => {
    if (!ownerIdPromise) ownerIdPromise = getOwnerId(client)
    return ownerIdPromise
  }
}

async function getOwnerId(client) {
  if (typeof client.auth?.getUser !== 'function') {
    throw new TypeError('The Supabase client must provide authenticated user access.')
  }
  const { data, error } = await client.auth.getUser()
  if (error) throw new Error(`Could not identify the signed-in account: ${error.message}`)
  const ownerId = data?.user?.id
  if (typeof ownerId !== 'string' || !ownerId) throw new Error('Sign in before accessing business data.')
  return ownerId
}

async function readResult(query, description) {
  const { data, error } = await query
  if (error) {
    const failure = new Error(`${description}: ${error.message}`)
    failure.code = error.code
    throw failure
  }
  return data
}

async function readAllRows(createQuery, description) {
  const rows = []
  for (let offset = 0; ; offset += QUERY_PAGE_SIZE) {
    const page = await readResult(
      createQuery().range(offset, offset + QUERY_PAGE_SIZE - 1),
      description,
    )
    if (!Array.isArray(page)) throw new Error(`${description}: the server response was invalid.`)
    rows.push(...page)
    if (page.length < QUERY_PAGE_SIZE) return rows
  }
}

async function rpcResult(client, name, parameters, description) {
  const { data, error } = await client.rpc(name, parameters)
  if (error) {
    const failure = new Error(`${description}: ${error.message}`)
    failure.code = error.code
    throw failure
  }
  if (!isRecord(data) && data !== null) throw new Error(`${description}: the server response was invalid.`)
  return data
}

function onlyDataFields(record, excludedFields = []) {
  const excluded = new Set([
    'owner_id', 'business_id', 'business_category', 'created_at', 'updated_at',
    'archived_at', ...excludedFields,
  ])
  return Object.fromEntries(Object.entries(record).filter(([key]) => !excluded.has(key)))
}

function simpleRecordPayload(table, record) {
  const data = onlyDataFields(record, ['id'])
  if (table === 'customers') {
    const { name, customer_data, ...details } = data
    return {
      ...(name === undefined ? {} : { name }),
      ...(customer_data === undefined && Object.keys(details).length === 0
        ? {}
        : { customer_data: customer_data ?? details }),
    }
  }
  if (table === 'suppliers') {
    const { name, supplier_data, ...details } = data
    return {
      ...(name === undefined ? {} : { name }),
      ...(supplier_data === undefined && Object.keys(details).length === 0
        ? {}
        : { supplier_data: supplier_data ?? details }),
    }
  }
  if (table === 'locations') {
    const { isDefault, is_default, ...details } = data
    return { ...details, is_default: is_default ?? isDefault ?? false }
  }
  return data
}

function makeScopedQuery(client, ownerId, businessId, businessCategory, table, select = DEFAULT_SELECT) {
  return client.from(table)
    .select(select)
    .eq('owner_id', ownerId)
    .eq('business_id', businessId)
    .eq('business_category', businessCategory)
}

function createSimpleRecords(client, context, ownerId, table) {
  const scope = async (id) => {
    let query = makeScopedQuery(client, await ownerId(), context.businessId, context.businessCategory, table)
    if (id !== undefined) query = query.eq('id', id)
    return query
  }
  return {
    async list() {
      const currentOwnerId = await ownerId()
      return readAllRows(() => makeScopedQuery(
        client, currentOwnerId, context.businessId, context.businessCategory, table,
      )
        .is('archived_at', null)
        .order('created_at', { ascending: false })
        .order('id', { ascending: true }), `Could not load ${table}`)
    },
    async create(record) {
      requireRecord(record, `${table} record`)
      const currentOwnerId = await ownerId()
      const row = {
        ...simpleRecordPayload(table, record),
        owner_id: currentOwnerId,
        business_id: context.businessId,
        business_category: context.businessCategory,
        id: requireId(record.id),
      }
      const data = await readResult(
        client.from(table).insert(row).select(DEFAULT_SELECT).single(),
        `Could not create ${table} record`,
      )
      if (!isRecord(data)) throw new Error(`Could not create ${table} record: the server response was invalid.`)
      return data
    },
    async update(id, changes) {
      requireRecord(changes, `${table} changes`)
      const rowId = requireId(id)
      const query = client.from(table)
        .update(simpleRecordPayload(table, changes))
        .eq('owner_id', await ownerId())
        .eq('business_id', context.businessId)
        .eq('business_category', context.businessCategory)
        .eq('id', rowId)
        .select(DEFAULT_SELECT)
        .maybeSingle()
      const data = await readResult(query, `Could not update ${table} record`)
      if (!isRecord(data)) throw new Error(`${table} record was not found in this business.`)
      return data
    },
    async archive(id) {
      const rowId = requireId(id)
      const query = client.from(table)
        .update({ archived_at: new Date().toISOString() })
        .eq('owner_id', await ownerId())
        .eq('business_id', context.businessId)
        .eq('business_category', context.businessCategory)
        .eq('id', rowId)
        .select(DEFAULT_SELECT)
        .maybeSingle()
      const data = await readResult(query, `Could not archive ${table} record`)
      if (!isRecord(data)) throw new Error(`${table} record was not found in this business.`)
      return data
    },
    async delete(id) {
      const rowId = requireId(id)
      const query = client.from(table)
        .delete()
        .eq('owner_id', await ownerId())
        .eq('business_id', context.businessId)
        .eq('business_category', context.businessCategory)
        .eq('id', rowId)
        .select('id')
        .maybeSingle()
      const data = await readResult(query, `Could not delete ${table} record`)
      if (!isRecord(data)) throw new Error(`${table} record was not found in this business.`)
      return data
    },
    async get(id) {
      const query = await scope(requireId(id))
      const data = await readResult(query.maybeSingle(), `Could not load ${table} record`)
      return data
    },
  }
}

function createOrderReader(client, context, ownerId, parentTable, lineTable, parentKey) {
  return async function list() {
    const currentOwnerId = await ownerId()
    const parents = await readAllRows(() => makeScopedQuery(
      client, currentOwnerId, context.businessId, context.businessCategory, parentTable,
    )
      .order('created_at', { ascending: false })
      .order('id', { ascending: true }), `Could not load ${parentTable}`)
    if (parents.length === 0) return []

    const childSortColumn = lineTable === 'production_order_lines' ? 'product_item_id' : 'item_id'
    const children = []
    for (let index = 0; index < parents.length; index += 100) {
      const parentIds = parents.slice(index, index + 100).map(({ id }) => id)
      const childRows = await readAllRows(() => makeScopedQuery(
        client, currentOwnerId, context.businessId, context.businessCategory, lineTable,
      )
        .in(parentKey, parentIds)
        .order(parentKey, { ascending: true })
        .order(childSortColumn, { ascending: true }), `Could not load ${lineTable}`)
      children.push(...childRows)
    }
    const grouped = new Map()
    for (const child of children) {
      const key = child[parentKey]
      grouped.set(key, [...(grouped.get(key) ?? []), child])
    }
    return parents.map((parent) => ({ ...parent, lines: grouped.get(parent.id) ?? [] }))
  }
}

export function createBusinessRepository(client) {
  requireClient(client)
  const ownerId = lazyOwnerId(client)

  return {
    async list({ includeArchived = false } = {}) {
      const currentOwnerId = await ownerId()
      return readAllRows(() => {
        let query = client.from('businesses')
          .select(DEFAULT_SELECT)
          .eq('owner_id', currentOwnerId)
        if (!includeArchived) query = query.is('archived_at', null)
        return query
          .order('created_at', { ascending: true })
          .order('id', { ascending: true })
      }, 'Could not load businesses')
    },
    async get(businessId) {
      const query = client.from('businesses')
        .select(DEFAULT_SELECT)
        .eq('owner_id', await ownerId())
        .eq('id', requireId(businessId, 'Business ID'))
        .maybeSingle()
      return readResult(query, 'Could not load business')
    },
    async create({ name, businessType = '', profile = {} }) {
      if (typeof name !== 'string' || !name.trim()) throw new TypeError('Business name is required.')
      if (typeof businessType !== 'string') throw new TypeError('Business type must be text.')
      if (!isRecord(profile)) throw new TypeError('Business profile must be an object.')
      const business = await rpcResult(client, 'create_my_business', {
        p_name: name.trim(),
        p_business_type: businessType,
        p_profile: profile,
      }, 'Could not create business')
      if (!isRecord(business) || typeof business.id !== 'string') {
        throw new Error('Could not create business: the server response was invalid.')
      }
      return business
    },
    async update({ businessId, name, businessType = '', profile = {} }) {
      requireId(businessId, 'Business ID')
      if (typeof name !== 'string' || !name.trim()) throw new TypeError('Business name is required.')
      if (typeof businessType !== 'string') throw new TypeError('Business type must be text.')
      if (!isRecord(profile)) throw new TypeError('Business profile must be an object.')
      const business = await rpcResult(client, 'update_my_business', {
        p_business_id: businessId,
        p_name: name.trim(),
        p_business_type: businessType,
        p_profile: profile,
      }, 'Could not update business')
      if (!isRecord(business) || typeof business.id !== 'string') {
        throw new Error('Could not update business: the server response was invalid.')
      }
      return business
    },
    async archive(businessId) {
      requireId(businessId, 'Business ID')
      return rpcResult(client, 'archive_my_business', { p_business_id: businessId }, 'Could not archive business')
    },
    async restore(businessId) {
      requireId(businessId, 'Business ID')
      return rpcResult(client, 'restore_my_business', { p_business_id: businessId }, 'Could not restore business')
    },
  }
}

export function createBusinessDataRepository(client, businessContext) {
  requireClient(client)
  requireBusinessContext(businessContext)
  const context = { ...businessContext }
  const ownerId = lazyOwnerId(client)
  const scopedRpc = (name, data, description) => rpcResult(client, name, {
    p_business_id: context.businessId,
    p_business_category: context.businessCategory,
    ...data,
  }, description)
  const inventoryCategories = createSimpleRecords(client, context, ownerId, 'inventory_categories')
  const customers = createSimpleRecords(client, context, ownerId, 'customers')
  const suppliers = createSimpleRecords(client, context, ownerId, 'suppliers')
  const locations = createSimpleRecords(client, context, ownerId, 'locations')
  const listSalesOrders = createOrderReader(
    client, context, ownerId, 'sales_orders', 'sales_order_lines', 'order_id',
  )
  const listSalesReturns = createOrderReader(
    client, context, ownerId, 'sales_returns', 'sales_return_lines', 'return_id',
  )
  const listPurchaseOrders = createOrderReader(
    client, context, ownerId, 'purchase_orders', 'purchase_order_lines', 'order_id',
  )
  const listProductionOrders = createOrderReader(
    client, context, ownerId, 'production_orders', 'production_order_lines', 'order_id',
  )

  async function listTable(table, { activeOnly = false, orderBy = 'created_at', ascending = false } = {}) {
    const currentOwnerId = await ownerId()
    return readAllRows(() => {
      let query = makeScopedQuery(
        client, currentOwnerId, context.businessId, context.businessCategory, table,
      )
      if (activeOnly) query = query.is('archived_at', null)
      if (orderBy) query = query.order(orderBy, { ascending })
      const stableColumns = STABLE_ORDER_COLUMNS[table] ?? (orderBy ? ['id'] : [])
      for (const column of stableColumns) query = query.order(column, { ascending: true })
      return query
    }, `Could not load ${table}`)
  }

  return {
    businessId: context.businessId,
    businessCategory: context.businessCategory,
    inventoryCategories,
    customers,
    suppliers,
    locations,
    inventory: {
      list: () => listTable('inventory_items', { activeOnly: true, orderBy: 'name', ascending: true }),
      movements: () => listTable('inventory_movements', { orderBy: 'movement_date' }),
      transfers: () => listTable('inventory_transfers', { orderBy: 'transfer_date' }),
      save: (item, idempotencyKey) => scopedRpc('save_my_business_inventory_item', {
        p_item: requireRecord(item, 'Inventory item'),
        p_idempotency_key: requireKey(idempotencyKey),
      }, 'Could not save inventory item'),
      stockIn: (movement) => {
        requireRecord(movement, 'Stock-in request')
        requireRecord(movement.item, 'Stock-in inventory item')
        if (!Number.isFinite(movement.delta) || movement.delta <= 0
          || typeof movement.date !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(movement.date)) {
          throw new TypeError('Stock-in request is invalid.')
        }
        return scopedRpc('record_my_business_stock_in', {
          p_item: movement.item,
          p_delta: movement.delta,
          p_reason: movement.reason ?? 'Received',
          p_movement_date: movement.date,
          p_idempotency_key: requireKey(movement.idempotencyKey),
          p_notes: movement.notes ?? '',
          p_location_name: movement.location ?? movement.item.location ?? null,
        }, 'Could not record stock-in')
      },
      archive: (itemId) => scopedRpc('archive_my_business_inventory_item', { p_item_id: requireId(itemId) }, 'Could not archive inventory item'),
      transfer: (transfer) => {
        requireRecord(transfer, 'Inventory transfer')
        if (!Number.isFinite(transfer.quantity) || transfer.quantity <= 0
          || typeof transfer.date !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(transfer.date)) {
          throw new TypeError('Inventory transfer request is invalid.')
        }
        return scopedRpc('record_my_business_inventory_transfer', {
          p_item_id: requireId(transfer.itemId),
          p_from_location_id: requireId(transfer.fromLocationId, 'Source location ID'),
          p_to_location_id: requireId(transfer.toLocationId, 'Destination location ID'),
          p_quantity: transfer.quantity,
          p_transfer_date: transfer.date,
          p_notes: transfer.notes ?? '',
          p_idempotency_key: requireKey(transfer.idempotencyKey),
        }, 'Could not transfer inventory')
      },
      recordMovement: (movement) => {
        requireRecord(movement, 'Inventory movement')
        if (!Number.isFinite(movement.delta) || movement.delta === 0
          || typeof movement.type !== 'string' || !movement.type.trim()
          || typeof movement.date !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(movement.date)) {
          throw new TypeError('Inventory movement request is invalid.')
        }
        return scopedRpc('record_my_business_inventory_movement', {
          p_item_id: requireId(movement.itemId),
          p_delta: movement.delta,
          p_movement_type: movement.type,
          p_reason: movement.reason ?? '',
          p_movement_date: movement.date,
          p_idempotency_key: requireKey(movement.idempotencyKey),
          p_notes: movement.notes ?? '',
        }, 'Could not record inventory movement')
      },
    },
    sales: {
      listOrders: listSalesOrders,
      listReturns: listSalesReturns,
      saveOrder: (order, key) => scopedRpc('save_my_business_sales_order', {
        p_order: requireRecord(order, 'Sales order'),
        p_idempotency_key: requireKey(key),
      }, 'Could not save sales order'),
      cancelOrder: (order, key) => {
        requireRecord(order, 'Sales order')
        return scopedRpc('save_my_business_sales_order', {
          p_order: { ...order, status: 'Cancelled' },
          p_idempotency_key: requireKey(key),
        }, 'Could not cancel sales order')
      },
      deleteOrder: (order, key) => {
        requireRecord(order, 'Sales order')
        return scopedRpc('save_my_business_sales_order', {
          p_order: { ...order, status: 'Cancelled' },
          p_idempotency_key: requireKey(key),
        }, 'Could not cancel sales order')
      },
      recordReturn: (entry, key) => scopedRpc('record_my_business_sales_return', {
        p_return: requireRecord(entry, 'Sales return'),
        p_idempotency_key: requireKey(key),
      }, 'Could not record sales return'),
    },
    purchases: {
      listOrders: listPurchaseOrders,
      saveOrder: (order, key) => scopedRpc('save_my_business_purchase_order', {
        p_order: requireRecord(order, 'Purchase order'),
        p_idempotency_key: requireKey(key),
      }, 'Could not save purchase order'),
      cancelOrder: (order, key) => {
        requireRecord(order, 'Purchase order')
        return scopedRpc('save_my_business_purchase_order', {
          p_order: { ...order, status: 'Cancelled' },
          p_idempotency_key: requireKey(key),
        }, 'Could not cancel purchase order')
      },
      deleteOrder: (order, key) => {
        requireRecord(order, 'Purchase order')
        return scopedRpc('save_my_business_purchase_order', {
          p_order: { ...order, status: 'Cancelled' },
          p_idempotency_key: requireKey(key),
        }, 'Could not cancel purchase order')
      },
    },
    production: {
      listOrders: listProductionOrders,
      listRequirements: () => listTable('production_material_requirements', { orderBy: null }),
      listUsages: () => listTable('production_material_usages', { orderBy: null }),
      saveOrder: (order, key) => scopedRpc('save_my_business_production_order', {
        p_order: requireRecord(order, 'Production order'),
        p_idempotency_key: requireKey(key),
      }, 'Could not save production order'),
      confirmOrder: (orderId, key) => scopedRpc('confirm_my_business_production_order', {
        p_order_id: requireId(orderId),
        p_idempotency_key: requireKey(key),
      }, 'Could not confirm production order'),
      transitionOrder: ({ orderId, action, actualUsage = null, idempotencyKey }) => scopedRpc(
        'transition_my_business_production_order',
        {
          p_order_id: requireId(orderId),
          p_action: action,
          p_actual_usage: actualUsage,
          p_idempotency_key: requireKey(idempotencyKey),
        },
        'Could not update production order',
      ),
      deleteOrder: (orderId) => scopedRpc('delete_my_business_production_order', {
        p_order_id: requireId(orderId),
      }, 'Could not delete production order'),
    },
    orders: {
      list: listProductionOrders,
      save: (order, key) => scopedRpc('save_my_business_production_order', {
        p_order: requireRecord(order, 'Order'),
        p_idempotency_key: requireKey(key),
      }, 'Could not save order'),
      delete: (orderId) => scopedRpc('delete_my_business_production_order', {
        p_order_id: requireId(orderId),
      }, 'Could not delete order'),
    },
    recipes: {
      async list() {
        const [recipes, components] = await Promise.all([
          listTable('recipes', { orderBy: 'updated_at' }),
          listTable('recipe_components', { orderBy: null }),
        ])
        const grouped = new Map()
        for (const component of components) {
          grouped.set(component.product_item_id, [...(grouped.get(component.product_item_id) ?? []), component])
        }
        return recipes.map((recipe) => ({ ...recipe, components: grouped.get(recipe.product_item_id) ?? [] }))
      },
      save: ({ productItemId, components }) => scopedRpc('save_my_business_recipe', {
        p_product_item_id: requireId(productItemId, 'Specification product ID'),
        p_components: requireArray(components, 'Specification components'),
      }, 'Could not save specification'),
      delete: (productItemId) => scopedRpc('delete_my_business_recipe', {
        p_product_item_id: requireId(productItemId, 'Specification product ID'),
      }, 'Could not delete specification'),
    },
    expenses: {
      list: () => listTable('expenses', { orderBy: 'expense_date' }),
      save: (expense) => scopedRpc('save_my_business_expense', {
        p_expense: requireRecord(expense, 'Expense'),
      }, 'Could not save expense'),
      delete: (expenseId) => scopedRpc('delete_my_business_expense', {
        p_expense_id: requireId(expenseId),
      }, 'Could not delete expense'),
    },
    activity: {
      list: () => listTable('activity_events', { orderBy: 'occurred_at' }),
      append: (event) => scopedRpc('append_my_business_activity_event', {
        p_event: requireRecord(event, 'Activity event'),
      }, 'Could not record activity event'),
    },
  }
}
