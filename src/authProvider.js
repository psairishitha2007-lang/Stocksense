function throwIfError(error) {
  if (error) throw error
}

export function isEmailVerified(user) {
  return Boolean(user?.email_confirmed_at || user?.confirmed_at)
}

export function isEmailNotConfirmedError(error) {
  return error?.code === 'email_not_confirmed'
    || /email not confirmed/i.test(error?.message ?? '')
}

export function getConfirmationRedirectError(search, hash, authError) {
  const searchParams = new URLSearchParams(search)
  const hashParams = new URLSearchParams(hash.startsWith('#') ? hash.slice(1) : hash)
  let code = searchParams.get('error_code')
    ?? hashParams.get('error_code')
    ?? searchParams.get('error')
    ?? hashParams.get('error')
  let description = searchParams.get('error_description')
    ?? hashParams.get('error_description')

  if (!code && !description) {
    const authErrorDetails = `${authError?.code ?? ''} ${authError?.message ?? ''}`
    if (!/otp|email link|confirmation link/i.test(authErrorDetails)) return ''
    code = authError?.code
    description = authError?.message
  }

  const errorDetails = `${code ?? ''} ${description ?? ''}`.toLowerCase()
  if (/otp_expired|expired|invalid.*link|link.*invalid/.test(errorDetails)) {
    return 'This confirmation link is invalid or has expired. Enter the signup email below to request a new link.'
  }
  return 'Supabase could not confirm this email. Enter the signup email below to request a new confirmation link.'
}

export function createAuthProvider(client) {
  const auth = client?.auth
  if (!auth) throw new Error('A Supabase authentication client is required.')

  return {
    async signUp({ email, password }) {
      const { data, error } = await auth.signUp({ email: email.trim(), password })
      throwIfError(error)

      if (data?.session) {
        const { error: signOutError } = await auth.signOut()
        if (signOutError) {
          throw new Error(`Email confirmation is required, but the unverified session could not be cleared: ${signOutError.message}`)
        }
        throw new Error('Supabase returned a session before email verification. Enable email confirmation in Supabase Auth.')
      }

      return data
    },

    async resendSignupConfirmation(email) {
      const { error } = await auth.resend({
        type: 'signup',
        email: email.trim(),
      })
      if (!error) return
      if (error.code === 'over_email_send_rate_limit'
        || /rate limit|too many/i.test(error.message ?? '')) {
        throw new Error('A confirmation email was requested too recently. Wait one minute, then try again.')
      }
      throwIfError(error)
    },

    async signInWithPassword({ email, password }) {
      const { data, error } = await auth.signInWithPassword({
        email: email.trim(),
        password,
      })
      throwIfError(error)

      const session = data?.session
      const user = data?.user ?? session?.user
      if (!session) throw new Error('Supabase did not return an authenticated session.')
      if (!isEmailVerified(user)) {
        const { error: signOutError } = await auth.signOut()
        const message = 'Your email is not confirmed. Use the confirmation link in your email or request a new one.'
        const confirmationError = new Error(signOutError
          ? `${message} The unverified session could not be cleared: ${signOutError.message}`
          : message)
        confirmationError.code = 'email_not_confirmed'
        throw confirmationError
      }

      return session
    },

    async getSession() {
      const { data, error } = await auth.getSession()
      throwIfError(error)
      return data.session
    },

    onAuthStateChange(callback) {
      const { data, error } = auth.onAuthStateChange(callback)
      throwIfError(error)
      return () => data.subscription.unsubscribe()
    },

    async signOut() {
      const { error } = await auth.signOut()
      throwIfError(error)
    },
  }
}
