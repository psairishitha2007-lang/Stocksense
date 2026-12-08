import assert from 'node:assert/strict'
import test from 'node:test'
import { backfillCloudWorkspace } from './cloudBackfillStorage.js'

const report = {
  status: 'partial',
  sourceRevision: 4,
  importedRecords: 12,
  alreadyPresentRecords: 2,
  failureCount: 1,
  failures: [{ entity: 'inventory_item', category: 'home-foods', id: 'item-1', message: 'Invalid unit' }],
  warnings: [],
  retainedInLegacyOnly: ['plannerScenarios', 'gstSettings'],
  legacyWorkspaceRetained: true,
}

test('legacy cloud data backfill calls the owner-derived RPC and returns its report', async () => {
  let call
  const client = {
    async rpc(name, parameters) {
      call = { name, parameters }
      return { data: report, error: null }
    },
  }

  assert.equal(await backfillCloudWorkspace(client), report)
  assert.deepEqual(call, {
    name: 'backfill_my_legacy_workspace',
    parameters: undefined,
  })
})

test('legacy backfill errors are surfaced', async () => {
  const client = {
    async rpc() {
      return { data: null, error: { message: 'migration not installed' } }
    },
  }

  await assert.rejects(backfillCloudWorkspace(client), /migration not installed/)
})

test('legacy backfill preserves the Supabase error code for compatibility handling', async () => {
  const client = {
    async rpc() {
      return { data: null, error: { code: 'PGRST202', message: 'migration not installed' } }
    },
  }

  await assert.rejects(backfillCloudWorkspace(client), (error) => error.code === 'PGRST202')
})

test('malformed backfill reports are not accepted as successful imports', async () => {
  const client = {
    async rpc() {
      return { data: { ...report, legacyWorkspaceRetained: false }, error: null }
    },
  }

  await assert.rejects(backfillCloudWorkspace(client), /invalid report/)
})

test('inconsistent failure counts are rejected', async () => {
  const client = {
    async rpc() {
      return { data: { ...report, failureCount: 2 }, error: null }
    },
  }

  await assert.rejects(backfillCloudWorkspace(client), /invalid report/)
})
