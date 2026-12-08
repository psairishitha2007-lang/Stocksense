import { useEffect, useMemo, useRef, useState } from 'react'
import { BUSINESS_CATEGORIES } from './businessData.js'
import { createDemoWorkspaces, createEmptyWorkspaces } from './categoryInventoryData.js'
import { loadApplicationDataSnapshot } from './applicationStorage.js'
import {
  createAuthProvider,
  getConfirmationRedirectError,
  isEmailNotConfirmedError,
  isEmailVerified,
} from './authProvider.js'
import CloudAccountAccess from './CloudAccountAccess.jsx'
import { backfillCloudWorkspace } from './cloudBackfillStorage.js'
import { createBusinessDataRepository, createBusinessRepository } from './cloudBusinessRepository.js'
import { loadNormalizedBusinessApplication } from './cloudBusinessAdapter.js'
import { loadCloudWorkspace, saveCloudWorkspace } from './cloudWorkspaceStorage.js'

const ACTIVE_BUSINESS_KEY = 'kosthagara-active-business-v1'
const MISSING_NORMALIZED_MIGRATION_CODES = new Set(['PGRST202', 'PGRST205', '42P01', '42883'])
const AUTH_REDIRECT_ERROR_PARAMS = ['error', 'error_code', 'error_description']

function clearAuthRedirectErrors() {
  const url = new URL(window.location.href)
  let changed = false

  for (const key of AUTH_REDIRECT_ERROR_PARAMS) {
    if (url.searchParams.has(key)) {
      url.searchParams.delete(key)
      changed = true
    }
  }

  if (url.hash.startsWith('#') && url.hash.includes('=')) {
    const hashParams = new URLSearchParams(url.hash.slice(1))
    for (const key of AUTH_REDIRECT_ERROR_PARAMS) {
      if (hashParams.has(key)) {
        hashParams.delete(key)
        changed = true
      }
    }
    if (changed) url.hash = hashParams.toString() ? `#${hashParams}` : ''
  }

  if (changed) {
    window.history.replaceState(window.history.state, '', `${url.pathname}${url.search}${url.hash}`)
  }
}

function createInitialApplication() {
  return {
    version: 1,
    workspaces: createEmptyWorkspaces(),
    businessCategory: 'all-businesses',
    organization: null,
    workspaceEntered: false,
  }
}

function CloudLoading({ message }) {
  return <main className="entry-page form-entry cloud-entry"><section className="entry-card cloud-entry-card"><p role="status">{message}</p></section></main>
}

function CloudBusinessSetup({ onCreate, error, loading }) {
  const [name, setName] = useState('')
  const [businessType, setBusinessType] = useState('')
  const [formError, setFormError] = useState('')

  async function submit(event) {
    event.preventDefault()
    if (!name.trim()) {
      setFormError('Enter your business name.')
      return
    }
    setFormError('')
    await onCreate({ name: name.trim(), businessType: businessType.trim() })
  }

  return (
    <main className="entry-page form-entry cloud-entry">
      <section className="entry-card onboarding-card">
        <div className="entry-card-heading">
          <span className="entry-eyebrow">YOUR BUSINESS, YOUR WAY</span>
          <h1>Create your business</h1>
          <p>Use any name you like. Your new business starts with no sample records.</p>
        </div>
        <form className="management-form entry-form" onSubmit={submit} noValidate>
          <label className="form-field">
            <span>Business name *</span>
            <input autoFocus value={name} onChange={(event) => setName(event.target.value)} disabled={loading} />
          </label>
          <label className="form-field">
            <span>Business type (optional)</span>
            <input value={businessType} onChange={(event) => setBusinessType(event.target.value)} placeholder="e.g. Tailoring, handmade candles, online shop" disabled={loading} />
          </label>
          {(formError || error) && <p className="form-error-message" role="alert">{formError || error}</p>}
          <div className="form-actions"><button className="primary-button" type="submit" disabled={loading}>{loading ? 'Creating business…' : 'Create empty business'}</button></div>
        </form>
        <p className="entry-demo-note">No inventory, categories, specifications, customers, suppliers, orders, purchases, expenses, production, or transactions will be preloaded.</p>
      </section>
    </main>
  )
}

function readSelectedBusinessId(userId) {
  try {
    return window.localStorage.getItem(`${ACTIVE_BUSINESS_KEY}:${userId}`)
  } catch {
    return null
  }
}

function saveSelectedBusinessId(userId, businessId) {
  try {
    window.localStorage.setItem(`${ACTIVE_BUSINESS_KEY}:${userId}`, businessId)
    return ''
  } catch (error) {
    return `Business selection could not be remembered on this device (${error.message}).`
  }
}

function makeDefaultProfile(name, businessType) {
  const category = BUSINESS_CATEGORIES.find(({ id }) => id === 'all-businesses')
  const today = new Date().toISOString().slice(0, 10)
  return {
    organizationName: name,
    businessType,
    category: category.id,
    countryCode: 'USA',
    countryName: 'United States',
    region: 'Not specified',
    city: 'Not specified',
    startDate: today,
    language: 'en-US',
    currency: 'USD',
    ownerName: '',
  }
}

export default function CloudApp({ client, AppContent }) {
  const auth = useMemo(() => createAuthProvider(client), [client])
  const signupInProgress = useRef(false)
  const [session, setSession] = useState(null)
  const [authLoading, setAuthLoading] = useState(true)
  const [authError, setAuthError] = useState('')
  const [authNotice, setAuthNotice] = useState('')
  const [confirmationEmail, setConfirmationEmail] = useState('')
  const [confirmationError, setConfirmationError] = useState('')
  const [workspaceState, setWorkspaceState] = useState({
    userId: null,
    legacyWorkspace: null,
    backfillReport: null,
    backfillWarning: '',
    businesses: [],
    businessRepository: null,
    legacyMode: false,
    error: '',
  })
  const [normalizedState, setNormalizedState] = useState({
    userId: null,
    businessId: null,
    application: null,
    repositories: null,
    error: '',
  })
  const [selectedBusinessId, setSelectedBusinessId] = useState(null)
  const [businessActionLoading, setBusinessActionLoading] = useState(false)
  const [businessActionError, setBusinessActionError] = useState('')
  const [selectionNotice, setSelectionNotice] = useState('')
  const [useDemo, setUseDemo] = useState(false)

  useEffect(() => {
    let active = true
    let authEventHandled = false
    let latestAuthEvent = ''
    let latestAuthEventSession = null
    const confirmationRedirectError = getConfirmationRedirectError(
      window.location.search,
      window.location.hash,
    )
    const unsubscribe = auth.onAuthStateChange((event, nextSession) => {
      if (!active) return
      if (event === 'INITIAL_SESSION' || event === 'SIGNED_IN' || event === 'SIGNED_OUT') {
        authEventHandled = true
        latestAuthEvent = event
        latestAuthEventSession = nextSession
      }
      if (signupInProgress.current && nextSession) return
      if (event === 'INITIAL_SESSION' && !nextSession && confirmationRedirectError) {
        setSession(null)
        setConfirmationEmail('')
        setConfirmationError(confirmationRedirectError)
        setAuthError('')
        setAuthNotice('')
        setAuthLoading(false)
        clearAuthRedirectErrors()
        return
      }
      if (nextSession && !isEmailVerified(nextSession.user)) {
        setSession(null)
        setConfirmationEmail(nextSession.user.email ?? '')
        setConfirmationError('')
        setAuthError('')
        setAuthNotice('Your email still needs confirmation. Click the link in your email or request a new one.')
        setAuthLoading(false)
        return
      }
      if (event === 'INITIAL_SESSION' || event === 'SIGNED_IN' || nextSession) {
        setAuthError('')
        setAuthNotice('')
        setConfirmationError('')
        setConfirmationEmail('')
        setSession(nextSession)
        setAuthLoading(false)
      } else if (event === 'SIGNED_OUT') {
        setSession(null)
        setConfirmationEmail('')
        setConfirmationError('')
        setAuthLoading(false)
      }
    })

    auth.getSession().then(async (restoredSession) => {
      if (!active) return
      if (authEventHandled) {
        if ((latestAuthEvent === 'INITIAL_SESSION' || latestAuthEvent === 'SIGNED_IN')
          && latestAuthEventSession
          && !isEmailVerified(latestAuthEventSession.user)) {
          await auth.signOut()
          if (!active) return
          setSession(null)
          setConfirmationEmail(latestAuthEventSession.user.email ?? '')
          setConfirmationError(confirmationRedirectError)
          setAuthNotice(confirmationRedirectError
            ? ''
            : 'Your email still needs confirmation. Click the link in your email or request a new one.')
          if (confirmationRedirectError) clearAuthRedirectErrors()
        }
        setAuthLoading(false)
        return
      }
      if (restoredSession && !isEmailVerified(restoredSession.user)) {
        await auth.signOut()
        if (!active) return
        setSession(null)
        setConfirmationEmail(restoredSession.user.email ?? '')
        setConfirmationError(confirmationRedirectError)
        setAuthError('')
        setAuthNotice(confirmationRedirectError
          ? ''
          : 'Your email still needs confirmation. Click the link in your email or request a new one.')
        if (confirmationRedirectError) clearAuthRedirectErrors()
      } else {
        setSession(restoredSession)
        if (restoredSession) {
          setAuthError('')
          setAuthNotice('')
          setConfirmationEmail('')
          setConfirmationError('')
        } else if (confirmationRedirectError) {
          setSession(null)
          setConfirmationEmail('')
          setConfirmationError(confirmationRedirectError)
          setAuthError('')
          setAuthNotice('')
          clearAuthRedirectErrors()
        }
      }
      setAuthLoading(false)
    }).catch((error) => {
      if (!active) return
      const linkError = confirmationRedirectError || getConfirmationRedirectError('', '', error)
      if (linkError) {
        setAuthError('')
        setConfirmationEmail('')
        setConfirmationError(linkError)
        setAuthNotice('')
        clearAuthRedirectErrors()
      } else {
        setAuthError(`Could not restore your sign-in session: ${error.message}`)
      }
      setAuthLoading(false)
    })

    return () => {
      active = false
      unsubscribe()
    }
  }, [auth])

  useEffect(() => {
    if (!session?.user?.id) {
      setWorkspaceState({
        userId: null,
        legacyWorkspace: null,
        backfillReport: null,
        backfillWarning: '',
        businesses: [],
        businessRepository: null,
        legacyMode: false,
        error: '',
      })
      setNormalizedState({ userId: null, businessId: null, application: null, repositories: null, error: '' })
      setSelectedBusinessId(null)
      return
    }

    let active = true
    const userId = session.user.id

    async function loadAccount() {
      try {
        let legacyWorkspace = await loadCloudWorkspace(client, userId)
        if (!legacyWorkspace) {
          const application = createInitialApplication()
          let revision
          try {
            revision = await saveCloudWorkspace(client, application, 0)
          } catch (error) {
            legacyWorkspace = await loadCloudWorkspace(client, userId)
            if (!legacyWorkspace) throw error
          }
          if (!legacyWorkspace) legacyWorkspace = { application_data: application, revision }
        }

        let backfillReport = null
        let backfillWarning = ''
        try {
          backfillReport = await backfillCloudWorkspace(client)
        } catch (error) {
          if (MISSING_NORMALIZED_MIGRATION_CODES.has(error.code)) {
            backfillWarning = 'The normalized-data backfill migration is not installed. Account mode is using the retained JSON workspace.'
          } else {
            throw error
          }
        }

        let businessRepository
        let businesses
        let legacyMode = false
        try {
          businessRepository = createBusinessRepository(client)
          businesses = await businessRepository.list()
        } catch (error) {
          if (!MISSING_NORMALIZED_MIGRATION_CODES.has(error.code)) throw error
          legacyMode = true
          businesses = []
          businessRepository = null
          backfillWarning = 'The business registry migration is not installed. Account mode is using the retained JSON workspace.'
        }

        if (!active) return
        setWorkspaceState({
          userId,
          legacyWorkspace,
          backfillReport,
          backfillWarning,
          businesses,
          businessRepository,
          legacyMode,
          error: '',
        })
        if (!legacyMode && businesses.length) {
          const storedId = readSelectedBusinessId(userId)
          const selected = businesses.find(({ id }) => id === storedId)
            ?? businesses.find(({ is_default: isDefault }) => isDefault)
            ?? businesses[0]
          setSelectedBusinessId(selected.id)
          setSelectionNotice(storedId && selected.id !== storedId
            ? 'The previously selected business is unavailable. Opened an active business instead.'
            : '')
        } else {
          setSelectedBusinessId(null)
        }
      } catch (error) {
        if (active) setWorkspaceState((current) => ({ ...current, userId, legacyWorkspace: null, error: error.message }))
      }
    }

    loadAccount()
    return () => { active = false }
  }, [client, session?.user?.id])

  const accountReady = workspaceState.userId === session?.user?.id && workspaceState.legacyWorkspace
  const selectedBusiness = workspaceState.businesses.find(({ id }) => id === selectedBusinessId) ?? null

  useEffect(() => {
    if (!accountReady || workspaceState.legacyMode || !selectedBusiness) return
    let active = true
    const userId = session.user.id
    const businessId = selectedBusiness.id
    setNormalizedState({ userId, businessId, application: null, repositories: null, error: '' })

    async function loadBusiness() {
      try {
        const repositories = Object.fromEntries(BUSINESS_CATEGORIES.map(({ id: businessCategory }) => [
          businessCategory,
          createBusinessDataRepository(client, { businessId, businessCategory }),
        ]))
        const legacyApplication = loadApplicationDataSnapshot(
          workspaceState.legacyWorkspace.application_data,
          createDemoWorkspaces(),
        )
        const application = await loadNormalizedBusinessApplication(
          client,
          selectedBusiness,
          legacyApplication,
        )
        if (active) setNormalizedState({ userId, businessId, application, repositories, error: '' })
      } catch (error) {
        if (active) setNormalizedState({ userId, businessId, application: null, repositories: null, error: error.message })
      }
    }

    loadBusiness()
    return () => { active = false }
  }, [accountReady, client, selectedBusiness, session?.user?.id, workspaceState.legacyMode, workspaceState.legacyWorkspace])

  async function submitAuth({ mode, email, password }) {
    setAuthError('')
    setAuthNotice('')
    if (mode === 'signup') {
      signupInProgress.current = true
      try {
        await auth.signUp({ email, password })
      } finally {
        signupInProgress.current = false
      }
      setConfirmationEmail(email.trim())
      setConfirmationError('')
      setAuthNotice('Signup was accepted by Supabase. Check your email and click the confirmation link to finish creating your account.')
      return
    }

    try {
      const nextSession = await auth.signInWithPassword({ email, password })
      setConfirmationEmail('')
      setConfirmationError('')
      setSession(nextSession)
    } catch (error) {
      if (!isEmailNotConfirmedError(error)) throw error
      setConfirmationEmail(email.trim())
      setConfirmationError('')
      setAuthNotice('This account still needs email confirmation. Click the link in your email or request a new one.')
    }
  }

  async function resendConfirmation(email) {
    setAuthError('')
    await auth.resendSignupConfirmation(email)
    setConfirmationEmail(email.trim())
    setConfirmationError('')
    setAuthNotice('If this signup is still pending, a new confirmation email has been requested. Check your inbox and spam folder.')
  }

  function cancelEmailConfirmation() {
    setConfirmationEmail('')
    setConfirmationError('')
    setAuthError('')
    setAuthNotice('')
  }

  async function signOut() {
    await auth.signOut()
    setSession(null)
    setConfirmationEmail('')
    setConfirmationError('')
  }

  async function selectBusiness(businessId) {
    if (!workspaceState.businesses.some(({ id }) => id === businessId)) {
      setBusinessActionError('That business is not available in this account.')
      return
    }
    setBusinessActionError('')
    setSelectionNotice(saveSelectedBusinessId(session.user.id, businessId))
    setSelectedBusinessId(businessId)
  }

  async function createBusiness({ name, businessType = '', profile }) {
    if (!workspaceState.businessRepository) throw new Error('The normalized business registry is unavailable.')
    setBusinessActionLoading(true)
    setBusinessActionError('')
    try {
      const nextProfile = profile ?? makeDefaultProfile(name, businessType)
      const created = await workspaceState.businessRepository.create({
        name,
        businessType,
        profile: nextProfile,
      })
      const businesses = await workspaceState.businessRepository.list()
      setWorkspaceState((current) => ({ ...current, businesses }))
      setSelectedBusinessId(created.id)
      setSelectionNotice(saveSelectedBusinessId(session.user.id, created.id))
      return created
    } catch (error) {
      setBusinessActionError(error.message)
      return false
    } finally {
      setBusinessActionLoading(false)
    }
  }

  async function updateBusiness({ businessId, name, businessType, profile }) {
    const updated = await workspaceState.businessRepository.update({ businessId, name, businessType, profile })
    setWorkspaceState((current) => ({
      ...current,
      businesses: current.businesses.map((business) => business.id === businessId ? updated : business),
    }))
    return updated
  }

  async function archiveBusiness(businessId) {
    await workspaceState.businessRepository.archive(businessId)
    const businesses = await workspaceState.businessRepository.list()
    setWorkspaceState((current) => ({ ...current, businesses }))
    if (selectedBusinessId === businessId) {
      const next = businesses.find(({ is_default: isDefault }) => isDefault) ?? businesses[0]
      if (next) await selectBusiness(next.id)
    }
  }

  if (useDemo) return <AppContent />
  if (authLoading) return <CloudLoading message="Checking your sign-in session…" />
  if (!session) {
    return (
      <CloudAccountAccess
        onSubmit={submitAuth}
        onUseDemo={() => setUseDemo(true)}
        onResendConfirmation={resendConfirmation}
        onCancelConfirmation={cancelEmailConfirmation}
        confirmationEmail={confirmationEmail}
        confirmationError={confirmationError}
        notice={authNotice}
        error={authError}
        loading={authLoading}
      />
    )
  }
  if (!accountReady || workspaceState.error) {
    if (workspaceState.error) {
      return (
        <CloudAccountAccess
          onSubmit={submitAuth}
          onSignOut={signOut}
          canSignOut
          onUseDemo={() => setUseDemo(true)}
          onResendConfirmation={resendConfirmation}
          onCancelConfirmation={cancelEmailConfirmation}
          confirmationEmail={confirmationEmail}
          confirmationError={confirmationError}
          notice=""
          error={`${workspaceState.error} Sign out and try again, or check the Supabase setup.`}
          loading={false}
        />
      )
    }
    return <CloudLoading message="Loading your private business account…" />
  }
  if (workspaceState.legacyMode) {
    return (
      <AppContent
        cloudWorkspace={workspaceState.legacyWorkspace}
        cloudBackfillReport={workspaceState.backfillReport}
        cloudBackfillWarning={workspaceState.backfillWarning}
        cloudSession={session}
        cloudClient={client}
        onCloudSignOut={signOut}
      />
    )
  }
  if (!workspaceState.businesses.length) {
    return <CloudBusinessSetup onCreate={createBusiness} error={businessActionError} loading={businessActionLoading} />
  }
  if (!selectedBusiness || normalizedState.userId !== session.user.id
    || normalizedState.businessId !== selectedBusiness.id || !normalizedState.application) {
    if (normalizedState.error) {
      return <CloudAccountAccess
        onSubmit={submitAuth}
        onSignOut={signOut}
        canSignOut
        onUseDemo={() => setUseDemo(true)}
        onResendConfirmation={resendConfirmation}
        onCancelConfirmation={cancelEmailConfirmation}
        confirmationEmail={confirmationEmail}
        confirmationError={confirmationError}
        error={normalizedState.error}
        loading={false}
      />
    }
    return <CloudLoading message="Loading records for the selected business…" />
  }

  const normalizedWorkspace = {
    ...workspaceState.legacyWorkspace,
    application_data: normalizedState.application,
  }
  return (
    <AppContent
      key={`${session.user.id}:${selectedBusiness.id}`}
      cloudWorkspace={normalizedWorkspace}
      cloudBackfillReport={workspaceState.backfillReport}
      cloudBackfillWarning={workspaceState.backfillWarning}
      cloudSession={session}
      cloudClient={client}
      normalizedRepositories={normalizedState.repositories}
      cloudBusiness={selectedBusiness}
      cloudBusinesses={workspaceState.businesses}
      cloudActionLoading={businessActionLoading}
      cloudActionError={businessActionError}
      cloudSelectionNotice={selectionNotice}
      onSelectCloudBusiness={selectBusiness}
      onCreateCloudBusiness={createBusiness}
      onUpdateCloudBusiness={updateBusiness}
      onArchiveCloudBusiness={archiveBusiness}
      onCloudSignOut={signOut}
    />
  )
}
