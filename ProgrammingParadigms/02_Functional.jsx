/*
 * VIVA REFERENCE ONLY — this file is not imported by the application.
 * The copied source excerpts are study material enclosed in comments.
 *
 * Paradigm: functional programming.
 * Kosthagara uses ordinary functions to calculate and transform business
 * data. It also uses immutable updates when changing React state. This is a
 * functional style within a React application, not a claim that the entire
 * project is a purely functional program.
 */

/*
 * EXAMPLE 1 — Convert inventory items into opening transactions.
 *
 * Original source: src\inventoryData.js, lines 39-58.
 *
 * Simple explanation: map creates one opening-transaction record for each
 * inventory item. The result is reversed before it is returned.
 *
 * Why it is functional: the function transforms the supplied list and returns
 * a new list rather than changing the input items.
 *
 * Viva explanation: "The map operation transforms each inventory item into an
 * opening transaction and returns a new array."
 *
 * Copied source:
export function createOpeningTransactions(items) {
  const today = new Date().toISOString().slice(0, 10)
  return items.map((item) => ({
    id: `opening-${item.id}`,
    date: today,
    createdAt: new Date().toISOString(),
    itemId: item.id,
    itemName: item.name,
    sku: item.sku,
    type: 'Opening stock',
    quantity: item.quantity,
    reason: 'Opening balance',
    balance: item.quantity,
    unit: item.unit,
    supplier: item.supplier,
    cost: item.costPerUnit,
    currencyCode: item.currencyCode ?? 'USD',
    notes: 'Initial inventory',
  })).reverse()
}
*/

/*
 * EXAMPLE 2 — Calculate inventory value with reduce.
 *
 * Original source: src\inventoryData.js, lines 60-62.
 *
 * Simple explanation: reduce accumulates each item's quantity multiplied by
 * its unit cost into one total.
 *
 * Why it is functional: a list is folded into a calculated value without
 * modifying the inventory records.
 *
 * Viva explanation: "Reduce combines the item values into one inventory total."
 *
 * Copied source:
export function getInventoryValue(items) {
  return items.reduce((total, item) => total + item.quantity * item.costPerUnit, 0)
}
*/

/*
 * EXAMPLE 3 — Derive raw-material requirements from specifications.
 *
 * Original source: src\orderData.js, lines 71-95.
 *
 * Simple explanation: the function looks up finished products and materials,
 * converts specification quantities into each material's stock unit, and accumulates
 * the amount needed for the order.
 *
 * Dependencies: convertQuantity, isFinishedProduct, and isRecipeMaterial are
 * imported by orderData.js from the inventory data modules.
 *
 * Why it is functional: this is a calculation that returns a new array of
 * requirements. It does not update inventory stock.
 *
 * Viva explanation: "This function transforms order lines and specifications into a
 * list of material quantities needed, while leaving stock changes to a
 * separate transaction."
 *
 * Copied source:
export function calculateOrderRequirements(lines, recipes, items) {
  const requirements = new Map()
  const finishedById = new Map(items.map((item) => [item.id, item]))

  for (const line of lines) {
    const product = finishedById.get(line.productId)
    if (!product || !isFinishedProduct(product)) continue
    for (const component of recipes[product.id] ?? []) {
      const material = finishedById.get(component.materialId)
      if (!material || !isRecipeMaterial(material)) continue
      const needed = convertQuantity(component.quantity * line.quantity, component.unit, material.unit)
      if (needed === null) continue
      const current = requirements.get(material.id)
      requirements.set(material.id, {
        materialId: material.id,
        materialName: material.name,
        sku: material.sku,
        quantity: (current?.quantity ?? 0) + needed,
        unit: material.unit,
      })
    }
  }

  return [...requirements.values()]
}
*/

/*
 * EXAMPLE 4 — Derive reserved stock with reduce.
 *
 * Original source: src\orderData.js, lines 107-115.
 *
 * Simple explanation: confirmed orders reserve materials until production is
 * recorded. Cancelled or already-produced orders are skipped.
 *
 * Why it is functional: a list of orders is summarized into a new reservation
 * object. The orders themselves are not changed.
 *
 * Viva explanation: "Reduce folds eligible production orders into totals of
 * materials that are currently reserved."
 *
 * Copied source:
export function getReservations(orders) {
  return orders.reduce((reserved, order) => {
    if (!order.confirmed || order.productionRecorded || order.status === 'Cancelled') return reserved
    for (const requirement of order.requirements ?? []) {
      reserved[requirement.materialId] = (reserved[requirement.materialId] ?? 0) + requirement.quantity
    }
    return reserved
  }, {})
}
*/

/*
 * EXAMPLE 5 — Immutable React state update.
 *
 * Original source: src\Inventory.jsx, lines 73-79.
 *
 * Simple explanation: the setter receives the previous state and creates a
 * shallow copy with just the edited field changed.
 *
 * Why it is functional: the updater is a function of previous state, and it
 * returns a new object instead of mutating the old state object.
 *
 * Viva explanation: "React state is updated immutably by copying the previous
 * values and returning a new object with the edited field."
 *
 * Copied source:
function change(event) {
  const { name, value } = event.target
  setValues((current) => ({ ...current, [name]: value }))
  if (name === 'costPerUnit') setCostCurrencyCode(currency)
  if (name === 'sellingPrice') setSellingPriceCurrencyCode(currency)
  setErrors((current) => ({ ...current, [name]: '' }))
}
*/

export default function FunctionalReference() {
  return (
    <main>
      <h1>Functional programming in Kosthagara</h1>
      <p>These real data transformations and immutable-update examples are documented in the comments above.</p>
      <p>The excerpts are for viva study and are not imported into the application.</p>
    </main>
  )
}
