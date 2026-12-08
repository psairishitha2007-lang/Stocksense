function isRecord(value) {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value)
}

export async function backfillCloudWorkspace(client) {
  if (!client || typeof client.rpc !== 'function') {
    throw new TypeError('A configured Supabase client is required to backfill a cloud workspace.')
  }

  const { data, error } = await client.rpc('backfill_my_legacy_workspace')
  if (error) {
    const failure = new Error(`Could not import legacy workspace data: ${error.message}`)
    failure.code = error.code
    throw failure
  }
  if (!isRecord(data)
    || !['complete', 'partial'].includes(data.status)
    || !Number.isInteger(data.sourceRevision)
    || !Number.isInteger(data.importedRecords)
    || !Number.isInteger(data.alreadyPresentRecords)
    || !Number.isInteger(data.failureCount)
    || !Array.isArray(data.failures)
    || data.failureCount !== data.failures.length
    || !Array.isArray(data.retainedInLegacyOnly)
    || !Array.isArray(data.warnings)
    || typeof data.legacyWorkspaceRetained !== 'boolean'
    || data.legacyWorkspaceRetained !== true) {
    throw new Error('Legacy workspace backfill returned an invalid report.')
  }
  return data
}
