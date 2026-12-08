import { BUSINESS_CATEGORIES, CURRENCIES, getCountry } from './businessData.js'
import { createBusinessDataRepository } from './cloudBusinessRepository.js'
import { createEmptyWorkspaces } from './categoryInventoryData.js'

const isRecord = (value) => Boolean(value) && typeof value === 'object' && !Array.isArray(value)
const numberOr = (value, fallback = 0) => Number.isFinite(Number(value)) ? Number(value) : fallback

function mapInventoryItem(row) {
  const data = isRecord(row.item_data) ? row.item_data : {}
  return {
    ...data,
    id: row.id,
    name: row.name,
    sku: row.sku,
    category: row.category,
    type: row.item_type,
    quantity: numberOr(row.quantity),
    unit: row.unit,
    costPerUnit: row.cost_per_unit == null ? undefined : numberOr(row.cost_per_unit),
    currencyCode: row.currency_code ?? data.currencyCode,
    sellingPrice: row.selling_price == null ? undefined : numberOr(row.selling_price),
    sellingPriceCurrencyCode: row.selling_price_currency_code ?? data.sellingPriceCurrencyCode,
    reorderLevel: numberOr(row.reorder_level),
    dataSource: 'user',
    initials: data.initials ?? row.name.slice(0, 2).toUpperCase(),
    tone: data.tone ?? 'wheat',
  }
}

function mapLines(lines, type) {
  return lines.map((line) => type === 'sales'
    ? {
      itemId: line.item_id,
      quantity: numberOr(line.quantity),
      unitPrice: numberOr(line.unit_price),
    }
    : type === 'purchase'
      ? {
        itemId: line.item_id,
        unit: line.unit,
        quantity: numberOr(line.quantity),
        unitCost: numberOr(line.unit_cost),
        receivedQuantity: numberOr(line.received_quantity),
      }
      : {
        productId: line.product_item_id,
        quantity: numberOr(line.quantity),
      })
}

function mapSalesOrder(row) {
  const data = isRecord(row.order_data) ? row.order_data : {}
  return {
    ...data,
    id: row.id,
    customer: row.customer_name,
    customerId: row.customer_id ?? '',
    orderDate: row.order_date,
    status: row.status,
    currencyCode: row.currency_code,
    lines: mapLines(row.lines, 'sales'),
  }
}

function mapPurchaseOrder(row) {
  const data = isRecord(row.order_data) ? row.order_data : {}
  return {
    ...data,
    id: row.id,
    supplierId: row.supplier_id,
    orderDate: row.order_date,
    expectedDate: row.expected_date,
    status: row.status,
    currencyCode: row.currency_code,
    lines: mapLines(row.lines, 'purchase'),
  }
}

function mapProductionOrder(row, requirementsByOrder, usagesByOrder) {
  const data = isRecord(row.order_data) ? row.order_data : {}
  const requirements = requirementsByOrder.get(row.id) ?? []
  return {
    ...data,
    id: row.id,
    customer: row.customer_name,
    orderDate: row.order_date,
    deliveryDate: row.delivery_date,
    status: row.status,
    confirmed: row.confirmed,
    productionRecorded: row.production_recorded,
    dispatched: row.dispatched,
    lines: mapLines(row.lines, 'production'),
    requirements,
    actualUsage: usagesByOrder.get(row.id) ?? [],
  }
}

function mapSalesReturn(row) {
  const data = isRecord(row.return_data) ? row.return_data : {}
  return {
    ...data,
    id: row.id,
    orderId: row.order_id,
    date: row.return_date,
    notes: row.notes,
    lines: row.lines.map((line) => ({
      itemId: line.item_id,
      quantity: numberOr(line.quantity),
      unitPrice: numberOr(line.unit_price),
    })),
  }
}

function mapMovement(row) {
  const data = isRecord(row.movement_data) ? row.movement_data : {}
  return {
    ...data,
    id: row.id,
    itemId: row.item_id,
    date: row.movement_date,
    createdAt: row.created_at,
    type: row.movement_type,
    quantity: numberOr(row.quantity),
    reason: row.reason,
    balance: numberOr(row.balance_after),
    itemName: row.item_name_snapshot,
    sku: row.sku_snapshot,
    unit: row.unit_snapshot,
    currencyCode: row.currency_code,
    ...(row.unit_cost == null ? {} : { cost: numberOr(row.unit_cost) }),
  }
}

function mapActivity(row) {
  const data = isRecord(row.metadata) ? row.metadata : {}
  return {
    ...data,
    id: row.id,
    category: row.event_category,
    action: row.action,
    description: row.description,
    entityType: row.entity_type,
    entityId: row.entity_id,
    timestamp: row.occurred_at,
  }
}

function mapExpense(row) {
  const data = isRecord(row.expense_data) ? row.expense_data : {}
  return {
    ...data,
    id: row.id,
    description: row.description,
    category: row.expense_category,
    date: row.expense_date,
    amount: numberOr(row.amount),
    currencyCode: row.currency_code,
  }
}

function mapCustomer(row) {
  return { ...(isRecord(row.customer_data) ? row.customer_data : {}), id: row.id, name: row.name }
}

function mapSupplier(row) {
  return { ...(isRecord(row.supplier_data) ? row.supplier_data : {}), id: row.id, name: row.name }
}

function mapLocation(row) {
  return {
    ...row,
    isDefault: Boolean(row.is_default),
  }
}

function mapRecipe(row) {
  return {
    ...(isRecord(row.component_data) ? row.component_data : {}),
    id: row.id,
    materialId: row.material_item_id,
    quantity: numberOr(row.quantity),
    unit: row.unit,
  }
}

function mapTransfer(row, itemById, locationById) {
  return {
    id: row.id,
    itemId: row.item_id,
    itemName: itemById.get(row.item_id)?.name ?? row.item_id,
    sku: itemById.get(row.item_id)?.sku ?? '',
    unit: itemById.get(row.item_id)?.unit ?? '',
    fromName: locationById.get(row.from_location_id)?.name ?? row.from_location_id,
    toName: locationById.get(row.to_location_id)?.name ?? row.to_location_id,
    quantity: numberOr(row.quantity),
    date: row.transfer_date,
    notes: row.notes,
  }
}

function categoryFor(business, fallback) {
  const requested = business.profile?.category ?? fallback
  return BUSINESS_CATEGORIES.some(({ id }) => id === requested) ? requested : 'all-businesses'
}

export async function loadNormalizedBusinessApplication(client, business, legacyApplication) {
  const workspaces = createEmptyWorkspaces()
  const businessCategory = categoryFor(business, legacyApplication?.businessCategory)
  const isLegacyBusiness = Boolean(business.is_default)
  const legacyWorkspaces = isLegacyBusiness && isRecord(legacyApplication?.workspaces)
    ? legacyApplication.workspaces
    : createEmptyWorkspaces()

  await Promise.all(BUSINESS_CATEGORIES.map(async ({ id: category }) => {
    const repository = createBusinessDataRepository(client, {
      businessId: business.id,
      businessCategory: category,
    })
    const [
      itemRows,
      movementRows,
      categoryRows,
      customerRows,
      supplierRows,
      locationRows,
      salesRows,
      returnRows,
      purchaseRows,
      productionRows,
      requirementRows,
      usageRows,
      recipeRows,
      expenseRows,
      activityRows,
      transferRows,
    ] = await Promise.all([
      repository.inventory.list(),
      repository.inventory.movements(),
      repository.inventoryCategories.list(),
      repository.customers.list(),
      repository.suppliers.list(),
      repository.locations.list(),
      repository.sales.listOrders(),
      repository.sales.listReturns(),
      repository.purchases.listOrders(),
      repository.production.listOrders(),
      repository.production.listRequirements(),
      repository.production.listUsages(),
      repository.recipes.list(),
      repository.expenses.list(),
      repository.activity.list(),
      repository.inventory.transfers(),
    ])

    const items = itemRows.map(mapInventoryItem)
    const requirementsByOrder = new Map()
    for (const requirement of requirementRows) {
      const current = requirementsByOrder.get(requirement.order_id) ?? []
      current.push({
        materialId: requirement.material_item_id,
        materialName: requirement.material_name_snapshot,
        quantity: numberOr(requirement.quantity),
        unit: requirement.unit,
      })
      requirementsByOrder.set(requirement.order_id, current)
    }
    const usagesByOrder = new Map()
    for (const usage of usageRows) {
      const current = usagesByOrder.get(usage.order_id) ?? []
      current.push({
        materialId: usage.material_item_id,
        quantity: numberOr(usage.quantity),
        unit: usage.unit,
      })
      usagesByOrder.set(usage.order_id, current)
    }
    const locations = locationRows.map(mapLocation)
    const itemById = new Map(items.map((item) => [item.id, item]))
    const locationById = new Map(locations.map((location) => [location.id, location]))
    const recipes = Object.fromEntries(recipeRows.map((recipe) => [
      recipe.product_item_id,
      recipe.components.map(mapRecipe),
    ]))
    const legacy = legacyWorkspaces[category] ?? {}

    workspaces[category] = {
      ...workspaces[category],
      plannerScenarios: legacy.plannerScenarios ?? business.profile?.plannerScenarios ?? [],
      gstSettings: legacy.gstSettings ?? business.profile?.gstSettings ?? {},
      items,
      transactions: movementRows.map(mapMovement),
      recipes,
      orders: productionRows.map((row) => mapProductionOrder(row, requirementsByOrder, usagesByOrder)),
      salesOrders: salesRows.map(mapSalesOrder),
      salesReturns: returnRows.map(mapSalesReturn),
      customers: customerRows.map(mapCustomer),
      suppliers: supplierRows.map(mapSupplier),
      locations,
      stockTransfers: transferRows.map((row) => mapTransfer(row, itemById, locationById)),
      purchaseOrders: purchaseRows.map(mapPurchaseOrder),
      expenses: expenseRows.map(mapExpense),
      activityHistory: activityRows.map(mapActivity),
      inventoryCategories: categoryRows.map(({ id, name }) => ({ id, name })),
    }
  }))

  const fallbackOrganization = isLegacyBusiness ? legacyApplication?.organization : null
  const profile = isRecord(business.profile) ? business.profile : {}
  const savedCountryCode = profile.countryCode ?? fallbackOrganization?.countryCode
  const countryCode = getCountry(savedCountryCode) ? savedCountryCode : 'USA'
  const savedCurrency = profile.currency ?? fallbackOrganization?.currency
  const currency = CURRENCIES.some(({ code }) => code === savedCurrency) ? savedCurrency : 'USD'
  const organization = {
    ...(isRecord(fallbackOrganization) ? fallbackOrganization : {}),
    ...profile,
    organizationName: business.name,
    businessType: business.business_type ?? profile.businessType ?? '',
    category: businessCategory,
    countryCode,
    countryName: profile.countryName ?? fallbackOrganization?.countryName ?? getCountry(countryCode).name,
    region: profile.region ?? fallbackOrganization?.region ?? 'Not specified',
    city: profile.city ?? fallbackOrganization?.city ?? 'Not specified',
    startDate: profile.startDate ?? fallbackOrganization?.startDate ?? new Date().toISOString().slice(0, 10),
    language: profile.language ?? fallbackOrganization?.language ?? 'en-US',
    currency,
  }
  const currencySettings = profile.currencySettings ?? (organization.countryCode && organization.currency && organization.language
    ? {
      countryCode: organization.countryCode,
      currency: organization.currency,
      locale: organization.language,
    }
    : legacyApplication?.currencySettings)
  const applicationExtras = isLegacyBusiness && isRecord(legacyApplication)
    ? Object.fromEntries(Object.entries(legacyApplication).filter(([key]) =>
      !['version', 'workspaces', 'businessCategory', 'organization', 'workspaceEntered'].includes(key)))
    : {}
  if (currencySettings) applicationExtras.currencySettings = currencySettings

  return {
    version: 1,
    workspaces,
    businessCategory,
    organization,
    workspaceEntered: true,
    ...applicationExtras,
  }
}

export function normalizedBusinessCategory(business, fallback = 'all-businesses') {
  return categoryFor(business, fallback)
}
