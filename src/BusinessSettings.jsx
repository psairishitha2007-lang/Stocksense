import { useState } from 'react'
import { CategoryBranding } from './CategoryBranding.jsx'
import { COUNTRIES, CURRENCIES } from './businessData.js'
import { useCurrency } from './currencyContext.js'
import BackupRecovery from './BackupRecovery.jsx'

export default function BusinessSettings({
  category,
  organization,
  cloudSession = false,
  normalizedBackend = false,
  onBusinessTypeChange,
  applicationData,
  currencySettings,
  onRestoreBackup,
  onBackupExport,
  onCountryChange,
  onCurrencyChange,
  onLocaleChange,
  cloudBusiness,
  cloudBusinesses = [],
  cloudActionLoading = false,
  onCreateCloudBusiness,
  onUpdateCloudBusiness,
  onArchiveCloudBusiness,
  onSelectCloudBusiness,
}) {
  const {
    country,
    currency,
    locale,
    formatMoney,
  } = useCurrency()
  const [countrySearch, setCountrySearch] = useState(country ? `${country.name} (${country.iso2})` : '')
  const [localeError, setLocaleError] = useState('')
  const [businessTypeDraft, setBusinessTypeDraft] = useState(null)
  const [businessTypeError, setBusinessTypeError] = useState('')
  const [businessName, setBusinessName] = useState(cloudBusiness?.name ?? '')
  const [businessManageError, setBusinessManageError] = useState('')
  const [businessManageNotice, setBusinessManageNotice] = useState('')
  const [newBusinessName, setNewBusinessName] = useState('')
  const selectedCategory = category
  const businessType = businessTypeDraft ?? organization?.businessType ?? ''

  function selectCountry(event) {
    const value = event.target.value.trim()
    const matchingCountry = COUNTRIES.find((entry) => value === `${entry.name} (${entry.iso2})`)
    setCountrySearch(value)
    if (matchingCountry) onCountryChange(matchingCountry.code)
  }

  function changeLocale(event) {
    const value = event.target.value.trim()
    try {
      const normalized = new Intl.Locale(value).toString()
      onLocaleChange(normalized)
      setLocaleError('')
    } catch {
      setLocaleError('Enter a valid locale such as en-GB, hi-IN, or ja-JP.')
    }
  }

  function saveBusinessType(event) {
    event.preventDefault()
    if (!businessType.trim()) {
      setBusinessTypeError('Enter the kind of business you run.')
      return
    }
    onBusinessTypeChange(businessType.trim())
    setBusinessTypeDraft(null)
    setBusinessTypeError('')
  }

  async function saveBusinessName(event) {
      event.preventDefault()
      if (!businessName.trim() || !cloudBusiness) {
        setBusinessManageError('Enter your business name.')
        return
      }
      setBusinessManageError('')
      setBusinessManageNotice('')
      try {
        await onUpdateCloudBusiness({
          businessId: cloudBusiness.id,
          name: businessName.trim(),
          businessType: cloudBusiness.business_type ?? businessType,
          profile: cloudBusiness.profile ?? {},
        })
        setBusinessManageNotice('Business name saved.')
      } catch (error) {
        setBusinessManageError(error.message)
      }
  }

  async function addBusiness(event) {
      event.preventDefault()
      if (!newBusinessName.trim()) {
        setBusinessManageError('Enter a business name.')
        return
      }
      setBusinessManageError('')
      setBusinessManageNotice('')
      try {
        const created = await onCreateCloudBusiness({ name: newBusinessName.trim() })
        if (!created) throw new Error('The business was not created. Try again.')
        setNewBusinessName('')
        setBusinessManageNotice('New empty business created and selected.')
      } catch (error) {
        setBusinessManageError(error.message)
      }
  }

  async function archiveBusiness() {
      if (!cloudBusiness || !window.confirm(`Archive "${cloudBusiness.name}"? Its records will be retained and it can be restored by support.`)) return
      setBusinessManageError('')
      setBusinessManageNotice('')
      try {
        await onArchiveCloudBusiness(cloudBusiness.id)
        setBusinessManageNotice('Business archived. Its records were retained.')
      } catch (error) {
        setBusinessManageError(error.message)
      }
  }

  return (
    <section className="page-content management-page business-settings-page">
      <div className="page-title-row">
        <div>
          <div className="eyebrow">YOUR BUSINESS PROFILE</div>
          <h1>Business settings</h1>
          <p className="welcome-subtitle">Shape your workspace for the business you run and the region you work in.</p>
        </div>
      </div>
      <div className="demo-banner"><span>{cloudSession ? 'BUSINESS SETTINGS' : 'LOCAL SETTINGS'}</span> {cloudSession ? 'Business profile changes are saved with the selected business. Regional preferences stay associated with this workspace.' : 'Settings are saved in this browser when available. They are not linked to a secure account, database, or cross-device sync.'}</div>

      <CategoryBranding
        category={selectedCategory}
        title={organization?.businessType || organization?.organizationName}
        subtitle={organization?.organizationName ? `Inventory for ${organization.organizationName}` : undefined}
      />
      {cloudBusiness && <article className="panel business-settings-panel">
        <div className="management-toolbar"><div><h2>Businesses</h2><p>Each business has its own records. Switching businesses never merges their data.</p></div></div>
        <label className="form-field"><span>Selected business</span><select value={cloudBusiness.id} onChange={(event) => onSelectCloudBusiness(event.target.value)} disabled={cloudActionLoading}>{cloudBusinesses.map((business) => <option key={business.id} value={business.id}>{business.name}</option>)}</select></label>
        <form className="management-form" onSubmit={saveBusinessName} noValidate>
          <label className="form-field"><span>Business name</span><input value={businessName} onChange={(event) => setBusinessName(event.target.value)} disabled={cloudActionLoading} /></label>
          {businessManageError && <p className="form-error-message" role="alert">{businessManageError}</p>}
          {businessManageNotice && <p className="commerce-help" role="status">{businessManageNotice}</p>}
          <div className="form-actions"><button className="primary-button" type="submit" disabled={cloudActionLoading}>Save business name</button><button className="secondary-button danger-button" type="button" onClick={archiveBusiness} disabled={cloudActionLoading}>Archive business</button></div>
        </form>
        <form className="management-form" onSubmit={addBusiness} noValidate>
          <label className="form-field"><span>Create another empty business</span><input value={newBusinessName} onChange={(event) => setNewBusinessName(event.target.value)} placeholder="Enter any business name" disabled={cloudActionLoading} /></label>
          <button className="secondary-button" type="submit" disabled={cloudActionLoading}>{cloudActionLoading ? 'Working…' : '＋ Create business'}</button>
        </form>
      </article>}
      <article className="panel business-settings-panel">
        <div className="management-toolbar">
          <div><h2>Tell us about your business</h2><p>Use your own words to describe what you do. Your workspace stays flexible and is not limited to preset business categories.</p></div>
        </div>
        <form className="management-form entry-form" onSubmit={saveBusinessType} noValidate>
          <label className="form-field">
            <span>What kind of business do you run?</span>
            <input value={businessType} onChange={(event) => { setBusinessTypeDraft(event.target.value); setBusinessTypeError('') }} placeholder="e.g. Handmade candles, tailoring, online shop" aria-invalid={Boolean(businessTypeError)} disabled={!organization} />
            {businessTypeError && <small className="field-error" role="alert">{businessTypeError}</small>}
          </label>
          {!organization && <p className="commerce-help">Create your business profile during workspace setup before changing this field.</p>}
          <div className="form-actions"><button className="primary-button" type="submit" disabled={!organization}>Save business type</button></div>
        </form>
      </article>

      <article className="panel business-settings-panel regional-settings-panel">
        <div className="management-toolbar">
          <div><h2>Country, locale & currency</h2><p>Country selection suggests regional settings. You can choose another currency manually.</p></div>
        </div>
        <div className="regional-settings-grid">
          <label className="form-field">
            <span>Country or region</span>
            <input
              list="kosthagara-country-options"
              value={countrySearch}
              onChange={selectCountry}
              placeholder="Search countries..."
              autoComplete="country-name"
            />
            <datalist id="kosthagara-country-options">
              {COUNTRIES.map((entry) => <option key={entry.code} value={`${entry.name} (${entry.iso2})`} />)}
            </datalist>
          </label>
          <label className="form-field">
            <span>Default currency</span>
            <select value={currency} onChange={(event) => onCurrencyChange(event.target.value)}>
              {CURRENCIES.map((entry) => <option key={entry.code} value={entry.code}>{entry.code} — {entry.name}</option>)}
            </select>
          </label>
          <label className="form-field">
            <span>Number and date locale</span>
            <input value={locale} onChange={changeLocale} placeholder="e.g. en-IN" aria-invalid={Boolean(localeError)} />
            {localeError && <small className="field-error" role="alert">{localeError}</small>}
          </label>
          <div className="currency-preview">
            <span>Formatting preview</span>
            <strong>{formatMoney(123456.78)}</strong>
            <small>{country?.name ?? 'Country'} · {currency} · {locale}</small>
          </div>
        </div>
        <div className="currency-safety-note" role="note">
          <strong>Currency safety</strong>
          <p>Changing the display currency does not convert, recalculate, or change any stored amount or stock quantity. No exchange rates are applied. Existing financial records keep their original currency.</p>
        </div>
        <p className="country-data-credit">Country and currency suggestions use the world-countries dataset. Verify local accounting and currency requirements before relying on suggested values.</p>
      </article>

      <BackupRecovery
        applicationData={applicationData}
        currencySettings={currencySettings}
        onRestore={onRestoreBackup}
        onExportSuccess={onBackupExport}
        cloudManaged={normalizedBackend}
      />
    </section>
  )
}
