const BUSINESS_CATEGORIES = new Set([
  'home-foods',
  'pencil-arts',
  'clays-handicrafts',
  'kids-toys',
  'supermarket',
  'all-businesses',
])

function isRecord(value) {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value)
}

export async function recordCloudInventoryMovement(client, movement) {
  if (!client || typeof client.rpc !== 'function') {
    throw new TypeError('A configured Supabase client is required to record cloud inventory movements.')
  }
  if (!isRecord(movement)
    || !BUSINESS_CATEGORIES.has(movement.businessCategory)
    || typeof movement.businessId !== 'string' || !movement.businessId.trim()
    || typeof movement.itemId !== 'string' || !movement.itemId.trim()
    || !Number.isFinite(movement.delta) || movement.delta === 0
    || typeof movement.type !== 'string' || !movement.type.trim()
    || typeof movement.date !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(movement.date)
    || typeof movement.idempotencyKey !== 'string' || !movement.idempotencyKey.trim()) {
    throw new TypeError('Inventory movement request is invalid.')
  }

  const { data, error } = await client.rpc('record_my_business_inventory_movement', {
    p_business_id: movement.businessId,
    p_business_category: movement.businessCategory,
    p_item_id: movement.itemId,
    p_delta: movement.delta,
    p_movement_type: movement.type,
    p_reason: movement.reason ?? '',
    p_movement_date: movement.date,
    p_idempotency_key: movement.idempotencyKey,
    p_notes: movement.notes ?? '',
  })

  if (error) throw new Error(`Could not record inventory movement: ${error.message}`)
  if (!isRecord(data)
    || typeof data.movement_id !== 'string'
    || data.item_id !== movement.itemId
    || !Number.isFinite(data.balance)
    || !Number.isFinite(data.delta)
    || data.delta !== movement.delta) {
    throw new Error('Inventory movement response from the server was invalid.')
  }
  return data
}
