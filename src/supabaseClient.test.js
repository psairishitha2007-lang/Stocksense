import assert from 'node:assert/strict'
import test from 'node:test'
import { initializeSupabaseClient } from './supabaseClient.js'

test('missing Supabase environment variables return a clear configuration error', () => {
  const result = initializeSupabaseClient({})

  assert.equal(result.client, null)
  assert.match(result.error, /VITE_SUPABASE_URL and VITE_SUPABASE_ANON_KEY/)
  assert.match(result.error, /\.env\.local/)
})

test('partial Supabase environment config identifies the missing variable', () => {
  const result = initializeSupabaseClient({ VITE_SUPABASE_URL: 'https://example.supabase.co' })

  assert.equal(result.client, null)
  assert.match(result.error, /VITE_SUPABASE_ANON_KEY/)
})

test('Supabase initialization accepts the sb_publishable key format', () => {
  const result = initializeSupabaseClient({
    VITE_SUPABASE_URL: 'https://example.supabase.co',
    VITE_SUPABASE_ANON_KEY: 'sb_publishable_test_key',
  })

  assert.ok(result.client)
  assert.equal(typeof result.client.auth.signUp, 'function')
  assert.equal(typeof result.client.auth.getSession, 'function')
  assert.equal(typeof result.client.auth.onAuthStateChange, 'function')
  assert.equal(result.error, '')
})

test('Supabase initialization enables confirmation redirect handling and session persistence', () => {
  let clientOptions
  initializeSupabaseClient({
    VITE_SUPABASE_URL: 'https://example.supabase.co',
    VITE_SUPABASE_ANON_KEY: 'sb_publishable_test_key',
  }, (_url, _key, options) => {
    clientOptions = options
    return {}
  })

  assert.deepEqual(clientOptions.auth, {
    autoRefreshToken: true,
    detectSessionInUrl: true,
    persistSession: true,
  })
})

test('invalid Supabase URLs do not initialize a client', () => {
  const result = initializeSupabaseClient({
    VITE_SUPABASE_URL: 'not-a-url',
    VITE_SUPABASE_ANON_KEY: 'sb_publishable_test_key',
  })

  assert.equal(result.client, null)
  assert.match(result.error, /Supabase could not be initialized/)
})
