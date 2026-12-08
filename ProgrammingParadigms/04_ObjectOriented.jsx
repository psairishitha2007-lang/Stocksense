/*
 * VIVA REFERENCE ONLY — this file is not imported by the application.
 * The copied excerpts are study material enclosed in comments.
 *
 * Paradigm finding: class-based object-oriented programming is not genuinely
 * implemented in the inspected src/ code. No application-defined `class`,
 * `constructor`, `extends`, or `.prototype` definitions were found.
 *
 * There are limited object-style features: an auth-provider factory returns an
 * object with methods, and business calculations use built-in Map objects.
 * Those are not evidence of a custom class hierarchy or full OOP design.
 */

/*
 * LIMITED EXAMPLE 1 — A factory returns a method-bearing auth object.
 *
 * Original source: src\authProvider.js, lines 38-42 and 94-110.
 *
 * Simple explanation: createAuthProvider receives a client, keeps its auth
 * service in a local variable, and returns an object whose methods use it.
 *
 * Why this is limited OOP-style organization: the returned object has named
 * operations, but it is created with an object literal. It is not an instance
 * of an application-defined class; no inheritance or overridden methods are
 * present. The closure over `auth` is limited encapsulation through scope.
 *
 * Viva explanation: "There is a factory that returns an object with auth
 * methods, but the app does not define classes or inheritance. I would call
 * this a small object-style API, not a full OOP implementation."
 *
 * Copied source:
export function createAuthProvider(client) {
  const auth = client?.auth
  if (!auth) throw new Error('A Supabase authentication client is required.')

  return {
*/

/*
 * Same original source: src\authProvider.js, lines 94-110.
 *
 * This excerpt shows actual methods on the returned object. They call the
 * captured Supabase `auth` API; they do not belong to a custom class.
 *
 * Copied source:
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
*/

/*
 * LIMITED EXAMPLE 2 — JavaScript built-in Map object.
 *
 * Original source: src\orderData.js, lines 71-95.
 *
 * Simple explanation: Map stores items by ID, and the algorithm calls Map's
 * get and set methods while calculating production-material requirements.
 *
 * Why this is not application-defined OOP: Map is a built-in JavaScript type.
 * Using its methods is object/API usage, but Kosthagara does not define a
 * product, inventory, or order class here.
 *
 * Viva explanation: "The code uses the built-in Map collection and its
 * methods, but it does not create its own classes or demonstrate inheritance."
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
 * COUNTEREXAMPLE — a plain data object is not automatically OOP.
 *
 * Original source: src\businessTransactions.js, lines 31-49.
 *
 * Simple explanation: createMovement returns a record containing transaction
 * fields. It has data but no methods, class, constructor, inheritance, or
 * behavior attached to that record.
 *
 * Viva explanation: "This object literal stores transaction data. I would not
 * call it an OOP class just because JavaScript represents it as an object."
 *
 * Copied source:
function createMovement(item, delta, { type, reason, currencyCode, supplier, cost, idFactory, now, notes }) {
  return {
    id: `transaction-${idFactory()}`,
    date: now.toISOString().slice(0, 10),
    createdAt: now.toISOString(),
    itemId: item.id,
    itemName: item.name,
    sku: item.sku,
    type,
    quantity: Math.abs(delta),
    reason,
    balance: item.quantity,
    unit: item.unit,
    ...(supplier ? { supplier } : {}),
    ...(cost !== undefined ? { cost } : {}),
    ...(currencyCode ? { currencyCode } : {}),
    notes,
  }
}
*/

export default function ObjectOrientedReference() {
  return (
    <main>
      <h1>Object-oriented programming: limited in this project</h1>
      <p>The inspected source contains object literals, factory-returned methods, and built-in Map usage, but no application-defined class hierarchy.</p>
      <p>For viva: do not claim inheritance, polymorphism, or full class-based OOP is implemented.</p>
    </main>
  )
}
