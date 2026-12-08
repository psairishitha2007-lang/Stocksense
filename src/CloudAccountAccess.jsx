import { useEffect, useState } from 'react'

export default function CloudAccountAccess({
  onSubmit,
  onUseDemo,
  onSignOut,
  onResendConfirmation,
  onCancelConfirmation,
  confirmationEmail,
  confirmationError,
  canSignOut = false,
  notice,
  error,
  loading,
}) {
  const [mode, setMode] = useState('signin')
  const [email, setEmail] = useState('')
  const [confirmationEmailInput, setConfirmationEmailInput] = useState(confirmationEmail)
  const [password, setPassword] = useState('')
  const [submitting, setSubmitting] = useState(false)
  const [resending, setResending] = useState(false)
  const [formError, setFormError] = useState('')
  const [confirmationActionError, setConfirmationActionError] = useState('')
  const [signOutError, setSignOutError] = useState('')
  const [confirmationNotice, setConfirmationNotice] = useState('')
  const [resendCooldown, setResendCooldown] = useState(0)

  useEffect(() => {
    if (resendCooldown <= 0) return undefined
    const timer = window.setTimeout(() => setResendCooldown((seconds) => seconds - 1), 1000)
    return () => window.clearTimeout(timer)
  }, [resendCooldown])

  async function signOut() {
    setSignOutError('')
    try {
      await onSignOut()
    } catch (signOutFailure) {
      setSignOutError(signOutFailure.message)
    }
  }

  async function submit(event) {
    event.preventDefault()
    setFormError('')
    setSubmitting(true)
    try {
      await onSubmit({ mode, email: email.trim(), password })
      setPassword('')
      setConfirmationEmailInput(email.trim())
    } catch (submitError) {
      setFormError(submitError.message)
    } finally {
      setSubmitting(false)
    }
  }

  async function resend(event) {
    event.preventDefault()
    setConfirmationActionError('')
    setConfirmationNotice('')
    const requestedEmail = confirmationEmailInput.trim()
    if (!requestedEmail) {
      setConfirmationActionError('Enter the email address used to sign up.')
      return
    }
    if (!event.currentTarget.checkValidity()) {
      setConfirmationActionError('Enter a valid email address.')
      return
    }

    setResending(true)
    try {
      await onResendConfirmation(requestedEmail)
      setResendCooldown(60)
      setConfirmationNotice('If this signup is still pending, a new confirmation email has been requested. Check your inbox and spam folder.')
    } catch (resendError) {
      setConfirmationActionError(resendError.message)
    } finally {
      setResending(false)
    }
  }

  const confirmationPending = Boolean(confirmationEmail || confirmationError)
  const visibleError = error || formError || confirmationActionError || signOutError

  return (
    <main className="entry-page form-entry cloud-entry">
      <section className="entry-card cloud-entry-card">
        <div className="entry-card-heading">
          <span className="entry-eyebrow">PRIVATE BUSINESS WORKSPACE</span>
          <h1>{confirmationPending ? 'Confirm your email' : mode === 'signup' ? 'Create your Kosthagara account' : 'Welcome back'}</h1>
          <p>{confirmationPending
            ? confirmationEmail
              ? <>We sent a confirmation link to <strong>{confirmationEmail}</strong>. Open that email and click the link to finish signing in.</>
              : 'Your confirmation link could not be used. Enter the signup email below to request a fresh link.'
            : 'Your account keeps this business workspace separate from other users.'}</p>
        </div>
        {visibleError && <p className="field-error cloud-message" role="alert">{visibleError}</p>}
        {confirmationError && <p className="field-error cloud-message" role="alert">{confirmationError}</p>}
        {notice && <p className="cloud-message" role="status">{notice}</p>}
        {confirmationNotice && <p className="cloud-message" role="status">{confirmationNotice}</p>}
        {confirmationPending ? (
          <>
            <form className="management-form entry-form" onSubmit={resend} noValidate>
              <label className="form-field form-field-full">
                <span>Email address for a new confirmation link *</span>
                <input
                  type="email"
                  autoComplete="email"
                  required
                  value={confirmationEmailInput}
                  onChange={(event) => {
                    setConfirmationEmailInput(event.target.value)
                    setConfirmationActionError('')
                  }}
                  aria-invalid={Boolean(confirmationActionError)}
                />
              </label>
              <div className="form-actions entry-form-actions">
                <button className="primary-button" type="submit" disabled={resending || submitting || loading || resendCooldown > 0}>
                  {resending
                    ? 'Requesting confirmation email…'
                    : resendCooldown > 0
                      ? `Resend link in ${resendCooldown}s`
                      : 'Resend confirmation link'}
                </button>
              </div>
            </form>
            <div className="cloud-entry-links">
              <button className="entry-inline-button" type="button" onClick={() => {
                setConfirmationActionError('')
                setConfirmationNotice('')
                setMode('signin')
                setEmail(confirmationEmailInput)
                onCancelConfirmation()
              }}>
                Back to sign in
              </button>
            </div>
          </>
        ) : (
          <>
            <form className="management-form entry-form" onSubmit={submit}>
              <div className="form-grid">
                <label className="form-field form-field-full">
                  <span>Email address *</span>
                  <input type="email" autoComplete="email" required value={email} onChange={(event) => setEmail(event.target.value)} />
                </label>
                <label className="form-field form-field-full">
                  <span>Password *</span>
                  <input type="password" autoComplete={mode === 'signup' ? 'new-password' : 'current-password'} minLength="8" required value={password} onChange={(event) => setPassword(event.target.value)} />
                </label>
              </div>
              <div className="form-actions entry-form-actions">
                <button className="primary-button" type="submit" disabled={submitting || loading}>
                  {submitting ? 'Please wait…' : mode === 'signup' ? 'Create account' : 'Sign in'}
                </button>
              </div>
            </form>
            <div className="cloud-entry-links">
              {canSignOut && <button className="entry-inline-button" type="button" onClick={signOut}>Sign out and try again</button>}
              <button className="entry-inline-button" type="button" onClick={() => {
                setMode(mode === 'signup' ? 'signin' : 'signup')
                setFormError('')
              }}>
                {mode === 'signup' ? 'Already have an account? Sign in' : 'New to Kosthagara? Create an account'}
              </button>
              <button className="entry-return-link" type="button" onClick={onUseDemo}>Continue with the browser-only workspace</button>
            </div>
          </>
        )}
        {!confirmationPending && <p className="entry-demo-note">Cloud accounts use Supabase email confirmation links. The browser-only workspace is a separate local mode.</p>}
      </section>
    </main>
  )
}
