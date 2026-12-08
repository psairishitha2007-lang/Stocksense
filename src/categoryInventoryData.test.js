import assert from 'node:assert/strict'
import test from 'node:test'
import { createDemoWorkspaces, createEmptyWorkspaces, getCategoryDemoItems } from './categoryInventoryData.js'
import { shouldShowItemThumbnail } from './inventoryData.js'

test('Create Business starts empty instead of mixing unrelated sample products', () => {
  const workspace = createDemoWorkspaces()['all-businesses']

  assert.deepEqual(getCategoryDemoItems('all-businesses'), [])
  assert.deepEqual(workspace.items, [])
  assert.deepEqual(workspace.transactions, [])
  assert.deepEqual(workspace.recipes, {})
  assert.deepEqual(workspace.orders, [])
  assert.deepEqual(workspace.suppliers, [])
})

test('preset business categories keep their example inventory', () => {
  assert.ok(getCategoryDemoItems('home-foods').length > 0)
})

test('example inventory thumbnails are hidden while user-record thumbnails are preserved', () => {
  const demoItems = Object.values(createDemoWorkspaces()).flatMap(({ items }) => items)
  assert.ok(demoItems.every((item) => !shouldShowItemThumbnail(item)))
  assert.ok(getCategoryDemoItems('home-foods').every((item) => !item.initials))
  assert.equal(shouldShowItemThumbnail({ dataSource: 'user', initials: 'USER' }), true)
  assert.equal(shouldShowItemThumbnail({ initials: '' }), false)
})

test('new cloud businesses initialize every module with zero records', () => {
  const workspaces = createEmptyWorkspaces()

  for (const workspace of Object.values(workspaces)) {
    assert.deepEqual(workspace.items, [])
    assert.deepEqual(workspace.transactions, [])
    assert.deepEqual(workspace.recipes, {})
    assert.deepEqual(workspace.orders, [])
    assert.deepEqual(workspace.salesOrders, [])
    assert.deepEqual(workspace.salesReturns, [])
    assert.deepEqual(workspace.customers, [])
    assert.deepEqual(workspace.locations, [])
    assert.deepEqual(workspace.stockTransfers, [])
    assert.deepEqual(workspace.suppliers, [])
    assert.deepEqual(workspace.purchaseOrders, [])
    assert.deepEqual(workspace.expenses, [])
    assert.deepEqual(workspace.plannerScenarios, [])
    assert.deepEqual(workspace.activityHistory, [])
  }
})
