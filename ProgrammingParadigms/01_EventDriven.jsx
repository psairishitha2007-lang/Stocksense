/*
 * VIVA REFERENCE ONLY — this file is not imported by the application.
 * The copied source excerpts below are enclosed in comments so they cannot
 * accidentally run as a second implementation.
 *
 * Paradigm: event-driven programming.
 * In the app, browser events (input changes, form submissions, and clicks)
 * call handlers. The handlers validate or update state, then React redraws.
 */

/*
 * EXAMPLE 1 — Inventory form input event and immutable field update.
 *
 * Original source: src\Inventory.jsx, lines 73-79.
 * Original source: src\Inventory.jsx, lines 167-170.
 *
 * Simple explanation: change receives the browser's input event, reads the
 * field name and value, updates that field in React state, and clears that
 * field's validation error. The form attaches this handler to inputs.
 *
 * Why it is event-driven: the function runs in response to onChange; it does
 * not continuously poll the field.
 *
 * Viva explanation: "When a user edits an inventory field, the onChange event
 * calls change. It updates React state and removes the old error for that
 * field."
 *
 * Copied source:
function change(event) {
  const { name, value } = event.target
  setValues((current) => ({ ...current, [name]: value }))
  if (name === 'costPerUnit') setCostCurrencyCode(currency)
  if (name === 'sellingPrice') setSellingPriceCurrencyCode(currency)
  setErrors((current) => ({ ...current, [name]: '' }))
}

<form className="management-form" onSubmit={submit} noValidate>
  <Field label="Product name *" error={errors.name}>
    <input autoFocus name="name" value={values.name} onChange={change} />
  </Field>
*/

/*
 * EXAMPLE 2 — Full inventory form submit handler.
 *
 * Original source: src\Inventory.jsx, lines 81-159.
 * Original source: src\Inventory.jsx, line 167 (form onSubmit binding).
 *
 * Simple explanation: this event handler prevents the browser's default
 * submission, validates every relevant field, then awaits onSave. It reports
 * save errors in the form and always clears the saving state.
 *
 * Dependencies: ITEM_TYPES, values, items, item, businessCategory,
 * availableUnits, onSave, onClose, React state setters, and category flags
 * are provided by the surrounding ItemForm component.
 *
 * Why it is event-driven: the JSX form calls this function on submit. The
 * handler then controls the validation and save sequence.
 *
 * Viva explanation: "Submitting the Add Item form triggers this handler. It
 * checks the inputs first, saves only valid data, and shows an error if saving
 * fails."
 *
 * Copied source:
async function submit(event) {
  event.preventDefault()
  const nextErrors = {}
  if (!values.name.trim()) nextErrors.name = 'Enter a product name.'
  if (businessCategory === 'supermarket' && !values.sku.trim()) nextErrors.sku = 'Enter a SKU.'
  else if (values.sku.trim() && items.some((existing) => existing.sku?.trim().toLowerCase() === values.sku.trim().toLowerCase() && existing.id !== item?.id)) {
    nextErrors.sku = 'This SKU is already used by another item.'
  }
  if (!values.category.trim()) nextErrors.category = 'Enter a category.'
  if (values.productionDate && values.expiryDate && values.expiryDate < values.productionDate) {
    nextErrors.expiryDate = 'Expiry date must be on or after the production date.'
  }
  if (!ITEM_TYPES.includes(values.type)) nextErrors.type = 'Choose a valid item type.'
  if (!availableUnits.includes(values.unit)) nextErrors.unit = 'Choose a valid unit for this business category.'
  for (const field of ['quantity', 'reorderLevel']) {
    const number = Number(values[field])
    if (values[field] === '' || !Number.isFinite(number) || number < 0) {
      nextErrors[field] = 'Enter a valid number of zero or more.'
    }
  }
  if (values.costPerUnit !== '' && (!Number.isFinite(Number(values.costPerUnit)) || Number(values.costPerUnit) < 0)) {
    nextErrors.costPerUnit = 'Enter a valid cost of zero or more.'
  }
  if (values.sellingPrice !== '' && (!Number.isFinite(Number(values.sellingPrice)) || Number(values.sellingPrice) < 0)) {
    nextErrors.sellingPrice = 'Enter a valid selling price of zero or more.'
  }
  if (values.hsnSacCode.trim() && !/^\d{4,8}$/.test(values.hsnSacCode.trim())) {
    nextErrors.hsnSacCode = 'Enter a 4 to 8 digit HSN or SAC code.'
  }
  if (values.gstRate !== '' && (!Number.isFinite(Number(values.gstRate)) || Number(values.gstRate) < 0 || Number(values.gstRate) > 100)) {
    nextErrors.gstRate = 'Enter a GST rate from 0 to 100.'
  }
  setErrors(nextErrors)
  if (Object.keys(nextErrors).length) return

  setIsSaving(true)
  try {
    const saved = await onSave({
      ...item,
      id: item?.id ?? `item-${crypto.randomUUID()}`,
      name: values.name.trim(),
      sku: values.sku.trim() || `SKU-${crypto.randomUUID().slice(0, 8).toUpperCase()}`,
      category: values.category.trim(),
      type: values.type,
      unit: values.unit,
      quantity: Number(values.quantity),
      costPerUnit: values.costPerUnit === '' ? undefined : Number(values.costPerUnit),
      ...(values.sellingPrice === '' ? { sellingPrice: undefined } : { sellingPrice: Number(values.sellingPrice) }),
      ...(values.sellingPrice === '' ? { sellingPriceCurrencyCode: undefined } : { sellingPriceCurrencyCode }),
      currencyCode: costCurrencyCode,
      reorderLevel: Number(values.reorderLevel),
      supplier: values.supplier.trim(),
      location: values.location.trim(),
      batchNumber: values.batchNumber.trim(),
      serialNumber: values.serialNumber.trim(),
      hsnSacCode: values.hsnSacCode.trim(),
      gstRate: values.gstRate === '' ? undefined : Number(values.gstRate),
      metadata: {
        ...(showFoodFields ? {
          ingredients: values.ingredients.trim(),
          productionDate: values.productionDate,
          expiryDate: values.expiryDate,
        } : {}),
        ...(showArtFields ? { size: values.size.trim(), medium: values.medium.trim() } : {}),
        ...(showCraftFields ? { material: values.material.trim(), productionStatus: values.productionStatus } : {}),
        ...(businessCategory === 'supermarket' ? { expiryDate: values.expiryDate } : {}),
        ...(showFlexibleDetails ? { details: values.details.trim() } : {}),
      },
      initials: item?.initials ?? '',
      tone: item?.tone ?? 'wheat',
    })
    if (saved === false) setErrors((current) => ({ ...current, submit: 'The item could not be saved.' }))
    else onClose()
  } catch (error) {
    setErrors((current) => ({ ...current, submit: error.message }))
  } finally {
    setIsSaving(false)
  }
}
*/

/*
 * EXAMPLE 3 — Cloud account form submit event.
 *
 * Original source: src\CloudAccountAccess.jsx, lines 43-56.
 * Original source: src\CloudAccountAccess.jsx, line 144 (form binding).
 *
 * Simple explanation: this handler submits the selected sign-in/sign-up mode
 * and credentials through the onSubmit callback, shows failures, and resets
 * the loading flag in finally.
 *
 * Why it is event-driven: the form's submit event starts this asynchronous
 * callback. The component does not itself call Supabase; its parent callback
 * owns that responsibility.
 *
 * Viva explanation: "The login form reacts to a submit event and delegates
 * authentication to its parent through a callback."
 *
 * Copied source:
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

<form className="management-form entry-form" onSubmit={submit}>
*/

/*
 * EXAMPLE 4 — Click handling and callback-based navigation.
 *
 * Original source: src\App.jsx, lines 90-96.
 * Original source: src\App.jsx, line 1699.
 *
 * Simple explanation: NavItem receives a click callback as a prop. The parent
 * creates a callback for each navigation item; clicking one changes activePage.
 *
 * Why it is event-driven: the user's click invokes onClick, which causes the
 * application state and visible page to change.
 *
 * Viva explanation: "Each navigation button receives a callback. When clicked,
 * it sets the active page and React updates the screen."
 *
 * Copied source:
function NavItem({ item, active, onClick }) {
  return (
    <button className={`nav-item${active ? ' active' : ''}`} type="button" onClick={onClick} aria-current={active ? 'page' : undefined}>
      <Icon name={item.icon} /><span>{item.label}</span>
      {item.count && <span className="nav-count">{item.count}</span>}
    </button>
  )
}

{navigation.map((item) => <NavItem key={item.label} item={item} active={activePage === item.label} onClick={() => setActivePage(item.label)} />)}
*/

export default function EventDrivenReference() {
  return (
    <main>
      <h1>Event-driven programming in Kosthagara</h1>
      <p>Reference excerpts and their original source paths are documented in the comments above.</p>
      <p>These are study notes only; this file is not connected to the application.</p>
    </main>
  )
}
