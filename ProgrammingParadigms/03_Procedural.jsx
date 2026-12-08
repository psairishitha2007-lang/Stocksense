/*
 * VIVA REFERENCE ONLY — this file is not imported by the application.
 * The copied functions are enclosed in comments; they are not duplicate
 * implementations of inventory, commerce, production, or authentication.
 *
 * Paradigm: procedural programming.
 * These examples show explicit sequences of checks, calculations, branches,
 * calls, and result handling. Several routines also use functional techniques,
 * so paradigms can overlap in real application code.
 */

/*
 * EXAMPLE 1 — Record a stock movement.
 *
 * Original source: src\App.jsx, lines 915-1035.
 *
 * Simple explanation: this function checks the item, quantity, unit, cost,
 * reservations, and resulting balance. It then either calls the normalized
 * cloud repository or updates browser-local state and transaction history.
 *
 * Dependencies: recordMovement is nested in AppContent. It uses state and
 * values from that component, including items, reservations, normalizedMode,
 * activeRepository, reloadNormalizedData, setItems, setTransactions,
 * setModal, setNotice, formatNumber, and recordActivity.
 *
 * Why it is procedural: it presents the workflow as an ordered set of
 * validation steps, branches, persistence operations, and UI notifications.
 *
 * Viva explanation: "The stock movement routine follows a sequence: validate
 * the request, calculate the balance, persist it using cloud or local mode,
 * then record the result and notify the user."
 *
 * Copied source:
async function recordMovement(type, movement) {
  const item = items.find((candidate) => candidate.id === movement.item.id)
  if (!item) {
    setNotice('That item no longer exists. Refresh your item list and try again.')
    return
  }
  if (!Number.isFinite(movement.quantity) || movement.quantity <= 0 || (movement.unit && movement.unit !== item.unit)) {
    setNotice('Stock movement is invalid. Enter a positive quantity using the item’s current unit.')
    return
  }
  if (type === 'Stock In' && (!Number.isFinite(movement.cost) || movement.cost < 0 || !movement.currencyCode)) {
    setNotice('Stock-in cost is invalid. Enter a finite cost of zero or more and select a currency.')
    return
  }
  const movementLocation = movement.location || item.location || 'Main store'
  const locationQuantity = item.stockByLocation?.[movementLocation]
  const available = movement.location && Number.isFinite(locationQuantity)
    ? Math.max(0, locationQuantity - (reservations[item.id] ?? 0))
    : Math.max(0, item.quantity - (reservations[item.id] ?? 0))
  if (type === 'Stock Out' && movement.quantity > available) {
    setNotice(`Not enough unreserved stock. ${formatNumber(available, { maximumFractionDigits: 2 })} ${item.unit} are available; ${formatNumber(reservations[item.id] ?? 0, { maximumFractionDigits: 2 })} ${item.unit} are reserved.`)
    return
  }
  const balance = type === 'Stock In' ? item.quantity + movement.quantity : item.quantity - movement.quantity
  if (!Number.isFinite(balance) || balance < 0) {
    setNotice(`This stock movement would create an invalid balance for ${item.name}.`)
    return
  }
  if (normalizedMode) {
    const delta = type === 'Stock In' ? movement.quantity : -movement.quantity
    let committedBalance = balance
    try {
      if (type === 'Stock In') {
        const result = await activeRepository.inventory.stockIn({
          item: {
            ...item,
            quantity: balance,
            costPerUnit: movement.cost,
            currencyCode: movement.currencyCode,
            supplier: movement.supplier || item.supplier,
            ...(movement.batchNumber ? { batchNumber: movement.batchNumber } : {}),
            ...(movement.serialNumber ? { serialNumber: movement.serialNumber } : {}),
            ...(movement.location ? { location: movement.location } : {}),
          },
          delta,
          reason: movement.reason,
          date: movement.date,
          notes: movement.notes,
          location: movementLocation,
          idempotencyKey: movement.idempotencyKey,
        })
        const resultBalance = Number(result?.movement?.balance)
        if (Number.isFinite(resultBalance)) committedBalance = resultBalance
      } else {
        const result = await activeRepository.inventory.recordMovement({
          itemId: item.id,
          delta,
          type,
          reason: movement.reason,
          date: movement.date,
          notes: movement.notes,
          idempotencyKey: movement.idempotencyKey,
        })
        const resultBalance = Number(result?.balance)
        if (Number.isFinite(resultBalance)) committedBalance = resultBalance
      }
      await reloadNormalizedData()
    } catch (error) {
      setNotice(`Stock movement was not saved: ${error.message}. Refresh to verify the recorded balance before retrying.`)
      return false
    }
    setModal(null)
    setNotice(`${type} recorded for ${item.name}. New balance: ${formatNumber(committedBalance, { maximumFractionDigits: 2 })} ${item.unit}.`)
    return true
  }
  const locationName = movement.location || item.location || 'Main store'
  const stockByLocation = { ...(item.stockByLocation ?? {}) }
  if (Object.keys(stockByLocation).length === 0) stockByLocation[item.location || 'Main store'] = item.quantity
  stockByLocation[locationName] = Math.max(0, (stockByLocation[locationName] ?? 0) + (type === 'Stock In' ? movement.quantity : -movement.quantity))
  const updatedItem = {
    ...item,
    quantity: balance,
    stockByLocation,
    location: movement.location || item.location,
    ...(movement.batchNumber ? { batchNumber: movement.batchNumber } : {}),
    ...(movement.serialNumber ? { serialNumber: movement.serialNumber } : {}),
    ...(type === 'Stock In' && movement.supplier ? { supplier: movement.supplier } : {}),
    ...(type === 'Stock In' ? { costPerUnit: movement.cost, currencyCode: movement.currencyCode } : {}),
  }
  setItems((current) => current.map((candidate) => candidate.id === item.id ? updatedItem : candidate))
  setTransactions((current) => [{
    id: `transaction-${crypto.randomUUID()}`,
    date: movement.date,
    createdAt: new Date(`${movement.date}T${new Date().toTimeString().slice(0, 8)}`).toISOString(),
    itemId: item.id,
    itemName: item.name,
    sku: item.sku,
    type,
    quantity: movement.quantity,
    reason: movement.reason,
    balance,
    unit: item.unit,
    supplier: movement.supplier,
    location: movement.location,
    batchNumber: movement.batchNumber,
    serialNumber: movement.serialNumber,
    cost: movement.cost,
    currencyCode: movement.currencyCode,
    notes: movement.notes,
  }, ...current])
  setModal(null)
  setNotice(`${type} recorded for ${item.name}. New balance: ${formatNumber(balance, { maximumFractionDigits: 2 })} ${item.unit}.`)
  recordActivity({
    category: 'inventory',
    action: 'stock-adjusted',
    description: `${type} recorded for ${item.name}`,
    itemName: item.name,
    quantity: movement.quantity,
    unit: item.unit,
  })
}
*/

/*
 * EXAMPLE 2 — Save and reconcile a sales order.
 *
 * Original source: src\businessTransactions.js, lines 51-133.
 *
 * Simple explanation: it validates the order and return quantities, calculates
 * stock deltas, applies those deltas, creates movement history, then returns
 * the updated collections. The caller decides when to commit the result.
 *
 * Dependencies: validDate, CURRENCY_CODES, SALES_ORDER_STATUSES,
 * getSalesQuantities, getStockDeltas, adjustStock, createMovement, and the
 * inputs passed to this function. Helpers are defined in this module or
 * imported from commerceData.js and businessData.js.
 *
 * Why it is procedural: the code follows the sales transaction from input
 * validation through stock reconciliation and result construction.
 *
 * Viva explanation: "A completed sales order changes inventory through stock
 * deltas. The function validates first and returns an explicit failure instead
 * of saving invalid or insufficient stock."
 *
 * Copied source:
export function saveSalesOrderTransaction({
  items,
  transactions,
  orders,
  returns = [],
  nextOrder,
  reservations = {},
  now = new Date(),
  idFactory = defaultId,
}) {
  if (!nextOrder || typeof nextOrder !== 'object') {
    return { success: false, error: 'Sales order is invalid. Check the customer, date, products, quantities, and prices.' }
  }
  const existing = orders.find((order) => order.id === nextOrder.id)
  const status = nextOrder.status ?? 'Pending'
  const returnedQuantities = returns
    .filter((entry) => entry.orderId === existing?.id)
    .flatMap((entry) => entry.lines)
    .reduce((totals, line) => {
      totals[line.itemId] = (totals[line.itemId] ?? 0) + line.quantity
      return totals
    }, {})
  const salesTotal = Array.isArray(nextOrder.lines)
    ? nextOrder.lines.reduce((sum, line) => sum + Number(line?.quantity) * Number(line?.unitPrice), 0)
    : Number.NaN
  const returnedItemIds = Object.keys(returnedQuantities)
  const invalidReturnedSaleEdit = existing?.status === 'Completed' && returnedItemIds.length > 0
    && (status !== 'Completed' || returnedItemIds.some((itemId) =>
      getSalesQuantities(existing.lines)[itemId] !== getSalesQuantities(nextOrder.lines)[itemId]))
  if (!SALES_ORDER_STATUSES.includes(status)
    || typeof nextOrder.customer !== 'string' || !nextOrder.customer.trim()
    || !validDate(nextOrder.orderDate)
    || !CURRENCY_CODES.has(nextOrder.currencyCode)
    || !Array.isArray(nextOrder.lines) || !nextOrder.lines.length
    || new Set(nextOrder.lines.map((line) => line?.itemId)).size !== nextOrder.lines.length
    || !Number.isFinite(salesTotal)
    || nextOrder.lines.some((line) => !line || !items.some((item) => item.id === line.itemId)
      || !Number.isFinite(line.quantity) || line.quantity <= 0
      || !Number.isFinite(line.unitPrice) || line.unitPrice < 0
      || !Number.isFinite(line.quantity * line.unitPrice)
      || line.quantity < (returnedQuantities[line.itemId] ?? 0))
    || invalidReturnedSaleEdit) {
    return { success: false, error: 'Sales order is invalid. Check the customer, date, products, quantities, and prices.' }
  }

  const order = { ...nextOrder, status }
  const deltas = getStockDeltas(
    getSalesQuantities(existing?.lines),
    getSalesQuantities(order.lines),
    existing?.status === 'Completed',
    order.status === 'Completed',
  )
  let changedItems
  try {
    changedItems = adjustStock(items, deltas, reservations)
  } catch (error) {
    return { success: false, error: error.message }
  }
  const movements = Object.entries(deltas).map(([itemId, delta]) => {
    const item = changedItems.find((entry) => entry.id === itemId)
    const isRestore = delta > 0
    return createMovement(item, delta, {
      type: isRestore ? 'Sales cancellation reversal' : 'Sales fulfillment',
      reason: isRestore ? `Stock restored for ${order.id}` : `Fulfillment for ${order.id}`,
      currencyCode: order.currencyCode,
      idFactory,
      now,
      notes: isRestore ? 'Previously deducted sales stock was restored once.' : 'Stock deducted when the sales order was completed.',
    })
  })
  const nextOrders = existing
    ? orders.map((entry) => entry.id === order.id ? order : entry)
    : [order, ...orders]
  return {
    success: true,
    order,
    existing,
    deltas,
    items: changedItems,
    transactions: [...movements, ...transactions],
    orders: nextOrders,
  }
}
*/

/*
 * EXAMPLE 3 — Record a purchase order and received-stock changes.
 *
 * Original source: src\businessTransactions.js, lines 200-291.
 *
 * Simple explanation: the function validates supplier, status, units,
 * quantities, costs, and received amounts. It detects new receipts, applies
 * stock deltas, creates purchase movement records, and returns new order and
 * inventory collections.
 *
 * Dependencies: validDate, CURRENCY_CODES, PURCHASE_ORDER_STATUSES,
 * getPurchaseStatus, getReceivedQuantities, getStockDeltas, adjustStock, and
 * createMovement are imported or defined in businessTransactions.js.
 *
 * Why it is procedural: it performs the purchase workflow in clear stages:
 * validation, receipt detection, balance reconciliation, history creation,
 * and result return.
 *
 * Viva explanation: "A purchase order does not automatically add stock. The
 * receipt quantity is validated, and only the received delta is applied."
 *
 * Copied source:
export function savePurchaseOrderTransaction({
  items,
  transactions,
  orders,
  suppliers,
  nextOrder,
  reservations = {},
  now = new Date(),
  idFactory = defaultId,
}) {
  if (!nextOrder || typeof nextOrder !== 'object') {
    return { success: false, error: 'Purchase order is invalid. Check its supplier, dates, item units, quantities, and costs.' }
  }
  const existing = orders.find((order) => order.id === nextOrder.id)
  const orderTotal = Array.isArray(nextOrder.lines)
    ? nextOrder.lines.reduce((sum, line) => sum + Number(line?.quantity) * Number(line?.unitCost), 0)
    : Number.NaN
  const receivedTotal = Array.isArray(nextOrder.lines)
    ? nextOrder.lines.reduce((sum, line) => sum + Number(line?.receivedQuantity ?? 0) * Number(line?.unitCost), 0)
    : Number.NaN
  if (!PURCHASE_ORDER_STATUSES.includes(nextOrder.status)
    || !suppliers.some((supplier) => supplier?.id === nextOrder.supplierId)
    || !validDate(nextOrder.orderDate)
    || !CURRENCY_CODES.has(nextOrder.currencyCode)
    || !Array.isArray(nextOrder.lines) || !nextOrder.lines.length
    || new Set(nextOrder.lines.map((line) => line?.itemId)).size !== nextOrder.lines.length
    || !Number.isFinite(orderTotal) || !Number.isFinite(receivedTotal)
    || nextOrder.lines.some((line) => !line || !items.some((item) => item.id === line.itemId)
      || !Number.isFinite(line.quantity) || line.quantity <= 0
      || !Number.isFinite(line.unitCost) || line.unitCost < 0
      || !Number.isFinite(line.quantity * line.unitCost)
      || !Number.isFinite(line.receivedQuantity ?? 0) || (line.receivedQuantity ?? 0) < 0
      || !Number.isFinite((line.receivedQuantity ?? 0) * line.unitCost)
      || (line.receivedQuantity ?? 0) > line.quantity
      || items.find((item) => item.id === line.itemId)?.unit !== line.unit)
    || (nextOrder.status === 'Draft' && nextOrder.lines.some((line) => Number(line.receivedQuantity ?? 0) > 0))) {
    return { success: false, error: 'Purchase order is invalid. Check its supplier, dates, item units, quantities, and costs.' }
  }
  const isReceiving = nextOrder.lines.some((line) => {
    const oldLine = existing?.lines.find((entry) => entry.itemId === line.itemId)
    return Number(line.receivedQuantity ?? 0) > Number(oldLine?.receivedQuantity ?? 0)
  })
  if (isReceiving && !['Ordered', 'Partially Received'].includes(existing?.status ?? nextOrder.status)) {
    return { success: false, error: 'Mark the purchase order Ordered before recording a delivery.' }
  }

  const order = {
    ...nextOrder,
    status: nextOrder.status === 'Cancelled'
      ? 'Cancelled'
      : getPurchaseStatus(nextOrder.lines, nextOrder.status),
  }
  const deltas = getStockDeltas(
    getReceivedQuantities(order.lines),
    getReceivedQuantities(existing?.lines),
    order.status !== 'Cancelled',
    Boolean(existing && existing.status !== 'Cancelled'),
  )
  let changedItems
  try {
    changedItems = adjustStock(items, deltas, reservations)
  } catch (error) {
    return { success: false, error: error.message }
  }
  const supplierName = suppliers.find((supplier) => supplier.id === order.supplierId)?.name ?? ''
  const movements = Object.entries(deltas).map(([itemId, delta]) => {
    const item = changedItems.find((entry) => entry.id === itemId)
    const isReceipt = delta > 0
    return createMovement(item, delta, {
      type: isReceipt ? 'Purchase receipt' : 'Purchase cancellation reversal',
      reason: isReceipt ? `Receipt for ${order.id}` : `Stock reversal for ${order.id}`,
      supplier: supplierName,
      cost: order.lines.find((line) => line.itemId === itemId)?.unitCost,
      currencyCode: order.currencyCode,
      idFactory,
      now,
      notes: isReceipt ? 'Received quantity added once to inventory.' : 'Previously received stock removed on purchase cancellation.',
    })
  })
  const nextOrders = existing
    ? orders.map((entry) => entry.id === order.id ? order : entry)
    : [order, ...orders]
  return {
    success: true,
    order,
    existing,
    deltas,
    items: changedItems,
    transactions: [...movements, ...transactions],
    orders: nextOrders,
  }
}
*/

/*
 * EXAMPLE 4 — Confirm production only after requirements are valid and covered.
 *
 * Original source: src\businessTransactions.js, lines 293-334.
 *
 * Simple explanation: it checks the order state, finished products, specifications,
 * units, requirement quantities, and material shortages. Only then does it
 * mark the order confirmed and return the updated orders.
 *
 * Dependencies: calculateOrderRequirements, getRecipeUnitIssues,
 * getRequirementShortages, and isFinishedProduct are imported helpers.
 *
 * Why it is procedural: the order proceeds through a clear validation
 * sequence, and each failed condition returns a specific error.
 *
 * Viva explanation: "Production confirmation first validates the products and
 * specification, then checks available unreserved materials. It confirms only if all
 * checks pass."
 *
 * Copied source:
export function confirmProductionOrder({
  orders,
  orderId,
  items,
  recipes,
  reservations = {},
  now = new Date(),
}) {
  const order = orders.find((entry) => entry.id === orderId)
  if (!order || order.confirmed || order.status !== 'Pending') {
    return { success: false, error: 'This production order is no longer available to confirm.' }
  }
  if (!Array.isArray(order.lines) || order.lines.length === 0
    || order.lines.some((line) => !line
      || !Number.isFinite(line.quantity) || line.quantity <= 0
      || !isFinishedProduct(items.find((item) => item.id === line.productId)))) {
    return { success: false, error: 'Production order products and quantities are invalid.' }
  }
  const requirements = calculateOrderRequirements(order.lines, recipes, items)
  if (requirements.some((requirement) => !Number.isFinite(requirement.quantity) || requirement.quantity <= 0)) {
    return { success: false, error: 'The specification requirements exceed the supported quantity range.' }
  }
  const missingRecipe = order.lines.some((line) => !recipes[line.productId]?.length)
  const issues = getRecipeUnitIssues(order.lines, recipes, items)
  if (issues.length) return { success: false, error: `Cannot confirm this order: ${issues.join(' ')}` }
  if (missingRecipe || !requirements.length) {
    return { success: false, error: 'Cannot confirm this order until every finished product has a saved specification.' }
  }
  const shortages = getRequirementShortages(requirements, items, reservations)
  if (shortages.length) {
    return {
      success: false,
      error: `Cannot confirm: shortage of ${shortages.map((part) => `${part.materialName} (${part.shortage} ${part.unit})`).join(', ')}.`,
    }
  }
  const updatedOrder = { ...order, confirmed: true, requirements, confirmedAt: now.toISOString() }
  return {
    success: true,
    order: updatedOrder,
    orders: orders.map((entry) => entry.id === orderId ? updatedOrder : entry),
  }
}
*/

/*
 * EXAMPLE 5 — Run production, then dispatch the completed goods.
 *
 * Original source: src\businessTransactions.js, lines 336-490.
 *
 * Simple explanation: transitionProductionOrder handles cancel, start,
 * produce, and complete actions. It checks allowed transitions, validates
 * actual material usage, adjusts stock, records movements, then returns the
 * updated order and collections.
 *
 * Dependencies: getProductionProductTotals, adjustStock, createMovement,
 * defaultId, idFactory, and the provided order, inventory, reservation, and
 * transaction values. The helper is defined in businessTransactions.js.
 *
 * Why it is procedural: this is a multi-step state machine implemented with
 * branches, guards, try/catch, and explicit success/failure return values.
 *
 * Viva explanation: "Production follows controlled stages. The function
 * rejects invalid transitions, consumes actual materials when production is
 * recorded, and deducts finished products once when dispatched."
 *
 * Copied source:
export function transitionProductionOrder({
  orders,
  orderId,
  action,
  actualUsage = [],
  items,
  transactions,
  reservations = {},
  now = new Date(),
  idFactory = defaultId,
}) {
  const order = orders.find((entry) => entry.id === orderId)
  if (!order) return { success: false, error: 'Production order no longer exists.' }

  if (action === 'cancel') {
    if (order.productionRecorded || order.status === 'Completed') {
      return { success: false, error: 'Production has already been recorded; this order cannot be cancelled without a manual stock adjustment.' }
    }
    const updatedOrder = { ...order, status: 'Cancelled', reservationReleased: true }
    return {
      success: true,
      order: updatedOrder,
      orders: orders.map((entry) => entry.id === orderId ? updatedOrder : entry),
    }
  }

  if (action === 'start') {
    if (!order.confirmed || order.status !== 'Pending') {
      return { success: false, error: 'Only confirmed pending production orders can be started.' }
    }
    const updatedOrder = { ...order, status: 'In Progress' }
    return {
      success: true,
      order: updatedOrder,
      orders: orders.map((entry) => entry.id === orderId ? updatedOrder : entry),
    }
  }

  if (action !== 'produce' && action !== 'complete') {
    return { success: false, error: 'Unsupported production order action.' }
  }
  if (action === 'produce' && (order.status !== 'In Progress' || order.productionRecorded)) {
    return { success: false, error: 'Only in-progress production orders can be recorded once.' }
  }
  if (action === 'complete' && (order.status !== 'Ready' || order.dispatched)) {
    return { success: false, error: 'Only ready production orders can be dispatched once.' }
  }

  let deltas
  let nextStatus
  let movements
  if (action === 'produce') {
    const requirements = order.requirements ?? []
    if (!Array.isArray(actualUsage)) {
      return { success: false, error: 'Production usage is invalid. Review the actual quantities and try again.' }
    }
    const usageIds = new Set(actualUsage.map((usage) => usage?.materialId))
    if (!Array.isArray(requirements)
      || actualUsage.length !== requirements.length
      || usageIds.size !== actualUsage.length
      || actualUsage.some((usage) => !usage || !requirements.some((requirement) => requirement.materialId === usage.materialId)
        || !Number.isFinite(usage.quantity) || usage.quantity < 0)) {
      return { success: false, error: 'Production usage is invalid. Review the actual quantities and try again.' }
    }
    const productTotals = getProductionProductTotals(order)
    if (!productTotals) return { success: false, error: 'Production output is invalid. Review the product quantities and try again.' }
    const changes = new Map()
    for (const usage of actualUsage) changes.set(usage.materialId, (changes.get(usage.materialId) ?? 0) - usage.quantity)
    for (const [productId, quantity] of Object.entries(productTotals)) changes.set(productId, (changes.get(productId) ?? 0) + quantity)
    const otherReservations = { ...reservations }
    for (const requirement of requirements) {
      otherReservations[requirement.materialId] = Math.max(
        0,
        (otherReservations[requirement.materialId] ?? 0) - requirement.quantity,
      )
    }
    deltas = Object.fromEntries(changes)
    nextStatus = 'Ready'
    try {
      const changedItems = adjustStock(items, deltas, otherReservations)
      movements = [
        ...actualUsage.flatMap((usage) => {
          if (usage.quantity === 0) return []
          const item = changedItems.find((entry) => entry.id === usage.materialId)
          return [createMovement(item, -usage.quantity, {
            type: 'Production usage',
            reason: `Production for ${order.id}`,
            idFactory,
            now,
            notes: 'Reserved specification materials issued to production.',
          })]
        }),
        ...Object.entries(productTotals).map(([productId, quantity]) => {
          const item = changedItems.find((entry) => entry.id === productId)
          return createMovement(item, quantity, {
            type: 'Production output',
            reason: `Production for ${order.id}`,
            idFactory,
            now,
            notes: 'Finished products added to available stock.',
          })
        }),
      ]
      const updatedOrder = {
        ...order,
        status: nextStatus,
        productionRecorded: true,
        productionRecordedAt: now.toISOString(),
      }
      return {
        success: true,
        order: updatedOrder,
        orders: orders.map((entry) => entry.id === orderId ? updatedOrder : entry),
        items: changedItems,
        transactions: [...movements, ...transactions],
        deltas,
      }
    } catch (error) {
      return { success: false, error: `Production could not be recorded: ${error.message}` }
    }
  }

  const productTotals = getProductionProductTotals(order)
  if (!productTotals) return { success: false, error: 'Dispatch quantities are invalid. Review the order and try again.' }
  deltas = Object.fromEntries(Object.entries(productTotals).map(([id, quantity]) => [id, -quantity]))
  try {
    const changedItems = adjustStock(items, deltas, reservations)
    movements = Object.entries(productTotals).map(([productId, quantity]) => {
      const item = changedItems.find((entry) => entry.id === productId)
      return createMovement(item, -quantity, {
        type: 'Order dispatch',
        reason: `Dispatch for ${order.id}`,
        idFactory,
        now,
        notes: 'Finished goods deducted once on order completion.',
      })
    })
    const updatedOrder = {
      ...order,
      status: 'Completed',
      dispatched: true,
      dispatchedAt: now.toISOString(),
    }
    return {
      success: true,
      order: updatedOrder,
      orders: orders.map((entry) => entry.id === orderId ? updatedOrder : entry),
      items: changedItems,
      transactions: [...movements, ...transactions],
      deltas,
    }
  } catch (error) {
    return { success: false, error: `Dispatch could not be completed: ${error.message}` }
  }
}
*/

/*
 * EXAMPLE 6 — Authenticate a user with Supabase.
 *
 * Original source: src\authProvider.js, lines 71-92.
 *
 * Simple explanation: this provider method submits email and password,
 * surfaces Supabase errors, requires a returned session, checks email
 * verification, and signs out an unverified session.
 *
 * Dependencies: auth is the Supabase auth client captured by
 * createAuthProvider; throwIfError and isEmailVerified are module helpers.
 *
 * Why it is procedural: authentication is carried out in explicit ordered
 * steps with validation and failure handling.
 *
 * Viva explanation: "The method asks Supabase to sign in, checks that a
 * session exists and the email is verified, and rejects an unverified session."
 *
 * Copied source:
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
}
*/

export default function ProceduralReference() {
  return (
    <main>
      <h1>Procedural programming in Kosthagara</h1>
      <p>These copied workflows show ordered validation, calculations, branches, and transaction results in the comments above.</p>
      <p>This file is for viva preparation only and is not part of the application runtime.</p>
    </main>
  )
}
