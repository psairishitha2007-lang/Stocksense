import assert from 'node:assert/strict'
import test from 'node:test'
import {
  createAuthProvider,
  getConfirmationRedirectError,
  isEmailNotConfirmedError,
  isEmailVerified,
} from './authProvider.js'

const confirmedUser = { id: 'user-1', email: 'maker@example.com', email_confirmed_at: '2026-01-01T00:00:00Z' }
const confirmedSession = { access_token: 'access-token', user: confirmedUser }

function createMockClient(overrides = {}) {
  const calls = []
  let authChangeCallback
  let unsubscribed = false
  const auth = {
    signUp: async (input) => {
      calls.push(['signUp', input])
      return { data: { user: { ...confirmedUser, email_confirmed_at: null }, session: null }, error: null }
    },
    resend: async (input) => {
      calls.push(['resend', input])
      return { data: {}, error: null }
    },
    signInWithPassword: async (input) => {
      calls.push(['signInWithPassword', input])
      return { data: { user: confirmedUser, session: confirmedSession }, error: null }
    },
    getSession: async () => ({ data: { session: confirmedSession }, error: null }),
    onAuthStateChange: (callback) => {
      authChangeCallback = callback
      return { data: { subscription: { unsubscribe: () => { unsubscribed = true } } } }
    },
    signOut: async () => {
      calls.push(['signOut'])
      return { error: null }
    },
    ...overrides,
  }

  return {
    client: { auth },
    calls,
    emitAuthChange(event, session) {
      authChangeCallback(event, session)
    },
    wasUnsubscribed() {
      return unsubscribed
    },
  }
}

test('signup requests an email/password account without treating it as authenticated', async () => {
  const mock = createMockClient()
  const provider = createAuthProvider(mock.client)

  await provider.signUp({ email: ' maker@example.com ', password: 'a-secure-password' })

  assert.deepEqual(mock.calls[0], ['signUp', { email: 'maker@example.com', password: 'a-secure-password' }])
})

test('signup rejects and clears sessions returned before email confirmation', async () => {
  const mock = createMockClient({
    signUp: async () => ({ data: { user: confirmedUser, session: confirmedSession }, error: null }),
  })
  const provider = createAuthProvider(mock.client)

  await assert.rejects(
    provider.signUp({ email: confirmedUser.email, password: 'a-secure-password' }),
    /Enable email confirmation/,
  )
  assert.deepEqual(mock.calls, [['signOut']])
})

test('resend asks Supabase to send a signup confirmation email', async () => {
  const mock = createMockClient()
  const provider = createAuthProvider(mock.client)

  await provider.resendSignupConfirmation(' maker@example.com ')

  assert.deepEqual(mock.calls[0], ['resend', { type: 'signup', email: 'maker@example.com' }])
})

test('resend converts Supabase rate limits into a retry message', async () => {
  const mock = createMockClient({
    resend: async () => ({
      data: {},
      error: { code: 'over_email_send_rate_limit', message: 'Email rate limit exceeded' },
    }),
  })
  const provider = createAuthProvider(mock.client)

  await assert.rejects(
    provider.resendSignupConfirmation('maker@example.com'),
    /confirmation email was requested too recently/,
  )
})

test('invalid and expired confirmation redirects provide a resend-friendly message', () => {
  assert.match(
    getConfirmationRedirectError('?error=access_denied&error_code=otp_expired&error_description=Email+link+has+expired', ''),
    /invalid or has expired.*request a new link/i,
  )
  assert.match(
    getConfirmationRedirectError('', '#error=access_denied&error_description=Invalid+email+link'),
    /invalid or has expired.*request a new link/i,
  )
  assert.match(
    getConfirmationRedirectError('', '', { code: 'otp_expired', message: 'Email link has expired' }),
    /invalid or has expired.*request a new link/i,
  )
  assert.equal(getConfirmationRedirectError('', ''), '')
  assert.equal(getConfirmationRedirectError('', '', new Error('Failed to fetch')), '')
})

test('password login returns a confirmed session', async () => {
  const mock = createMockClient()
  const provider = createAuthProvider(mock.client)

  const session = await provider.signInWithPassword({
    email: ' maker@example.com ',
    password: 'a-secure-password',
  })

  assert.equal(session, confirmedSession)
  assert.deepEqual(mock.calls[0], ['signInWithPassword', {
    email: 'maker@example.com',
    password: 'a-secure-password',
  }])
})

test('unconfirmed password login is rejected and any returned session is cleared', async () => {
  const mock = createMockClient({
    signInWithPassword: async () => ({
      data: {
        user: { id: 'user-1', email: confirmedUser.email },
        session: { access_token: 'unverified', user: { id: 'user-1', email: confirmedUser.email } },
      },
      error: null,
    }),
  })
  const provider = createAuthProvider(mock.client)

  await assert.rejects(
    provider.signInWithPassword({ email: confirmedUser.email, password: 'a-secure-password' }),
    (error) => isEmailNotConfirmedError(error),
  )
  assert.deepEqual(mock.calls, [['signOut']])
})

test('logout and session restoration use Supabase auth state', async () => {
  const mock = createMockClient()
  const provider = createAuthProvider(mock.client)

  assert.equal(await provider.getSession(), confirmedSession)
  await provider.signOut()
  const unsubscribe = provider.onAuthStateChange(() => {})
  mock.emitAuthChange('SIGNED_OUT', null)
  unsubscribe()

  assert.deepEqual(mock.calls, [['signOut']])
  assert.equal(mock.wasUnsubscribed(), true)
})

test('auth state subscription forwards INITIAL_SESSION and SIGNED_IN events', () => {
  const mock = createMockClient()
  const provider = createAuthProvider(mock.client)
  const received = []
  const unsubscribe = provider.onAuthStateChange((event, session) => received.push([event, session]))

  mock.emitAuthChange('INITIAL_SESSION', null)
  mock.emitAuthChange('SIGNED_IN', confirmedSession)
  unsubscribe()

  assert.deepEqual(received, [
    ['INITIAL_SESSION', null],
    ['SIGNED_IN', confirmedSession],
  ])
})

test('email verification state recognizes Supabase confirmation timestamps', () => {
  assert.equal(isEmailVerified(confirmedUser), true)
  assert.equal(isEmailVerified({ confirmed_at: '2026-01-01T00:00:00Z' }), true)
  assert.equal(isEmailVerified({ email: confirmedUser.email }), false)
})
