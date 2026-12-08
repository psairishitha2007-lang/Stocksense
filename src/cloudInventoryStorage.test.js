import assert from 'node:assert/strict'
import test from 'node:test'
import { recordCloudInventoryMovement } from './cloudInventoryStorage.js'

const movement = {
  businessId: 'business-1',
  businessCategory: 'all-businesses',
  itemId: 'item-1',
  delta: -2,
  type: 'Stock Out',
  reason: 'Damaged',
  date: '2026-12-03',
  idempotencyKey: 'stock-out-once',
  notes: '',
}

test('cloud inventory movement calls the transactional RPC with owner-derived arguments', async () => {
  let call
  const response = {
    movement_id: 'a0d4a9ef-5d49-4c7e-92f6-8a8fa94d1a26',
    item_id: movement.itemId,
    quantity: 2,
    delta: -2,
    balance: 3,
    unit: 'pieces',
  }
  const client = {
    async rpc(name, parameters) {
      call = { name, parameters }
      return { data: response, error: null }
    },
  }

  assert.equal(await recordCloudInventoryMovement(client, movement), response)
  assert.deepEqual(call, {
    name: 'record_my_business_inventory_movement',
    parameters: {
      p_business_id: 'business-1',
      p_business_category: 'all-businesses',
      p_item_id: 'item-1',
      p_delta: -2,
      p_movement_type: 'Stock Out',
      p_reason: 'Damaged',
      p_movement_date: '2026-12-03',
      p_idempotency_key: 'stock-out-once',
      p_notes: '',
    },
  })
})

test('invalid movement requests are rejected before reaching Supabase', async () => {
  let called = false
  const client = {
    async rpc() {
      called = true
      return { data: null, error: null }
    },
  }

  await assert.rejects(
    recordCloudInventoryMovement(client, { ...movement, delta: 0 }),
    /Inventory movement request is invalid/,
  )
  assert.equal(called, false)
})

test('cloud inventory failures are surfaced', async () => {
  const client = {
    async rpc() {
      return { data: null, error: { message: 'insufficient unreserved stock' } }
    },
  }

  await assert.rejects(
    recordCloudInventoryMovement(client, movement),
    /insufficient unreserved stock/,
  )
})

test('invalid server responses are not treated as successful movements', async () => {
  const client = {
    async rpc() {
      return { data: { movement_id: 'movement-1', item_id: movement.itemId, balance: '3', delta: -2 }, error: null }
    },
  }

  await assert.rejects(
    recordCloudInventoryMovement(client, movement),
    /response from the server was invalid/,
  )
})
