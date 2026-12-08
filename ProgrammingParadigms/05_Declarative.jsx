/*
 * VIVA REFERENCE ONLY — this file is not imported by the application.
 * The copied JSX is enclosed in comments for study and traceability.
 *
 * Paradigm: declarative programming.
 * React components describe the UI that should exist for current props and
 * state. JSX uses conditions and list mappings to express what to render.
 */

/*
 * EXAMPLE 1 — A full state-driven Items page.
 *
 * Original source: src\Inventory.jsx, lines 475-528.
 *
 * Simple explanation: the page keeps filter state, derives categories and
 * filtered/sorted products, and describes the page layout in JSX. React
 * renders the current state as controls, rows, and empty-state text.
 *
 * Dependencies: React useMemo/useState, ItemTable, ITEM_TYPES, and the props
 * supplied by AppContent.
 *
 * Why it is declarative: the JSX says what the UI looks like for the current
 * values. It does not manually create or update DOM nodes.
 *
 * Viva explanation: "The Items page declares the controls and table based on
 * the current React state. React handles updating the DOM when state changes."
 *
 * Copied source:
export function ItemsPage({ items, search, onSearchChange, onAction, onAdd, cloudSession = false }) {
  const [typeFilter, setTypeFilter] = useState('All types')
  const [categoryFilter, setCategoryFilter] = useState('All categories')
  const [stockFilter, setStockFilter] = useState('All stock')
  const [sortBy, setSortBy] = useState('name')
  const categories = useMemo(() => [...new Set(items.map((item) => item.category))].sort(), [items])
  const filteredItems = useMemo(() => items.filter((item) => {
    const matchesSearch = `${item.name} ${item.sku} ${item.category} ${item.type} ${item.supplier} ${item.hsnSacCode ?? ''} ${item.gstRate ?? ''}`.toLowerCase().includes(search.toLowerCase())
    const matchesType = typeFilter === 'All types' || item.type === typeFilter
    const matchesCategory = categoryFilter === 'All categories' || item.category === categoryFilter
    const matchesStock = stockFilter === 'All stock'
      || (stockFilter === 'Low stock' ? item.quantity > 0 && item.quantity <= item.reorderLevel
        : stockFilter === 'Out of stock' ? item.quantity <= 0 : item.quantity > item.reorderLevel)
    return matchesSearch && matchesType && matchesCategory && matchesStock
  }).sort((a, b) => {
    if (sortBy === 'quantity') return a.quantity - b.quantity || a.name.localeCompare(b.name)
    if (sortBy === 'low-stock') return Number(b.quantity <= b.reorderLevel) - Number(a.quantity <= a.reorderLevel) || a.name.localeCompare(b.name)
    if (sortBy === 'sku') return a.sku.localeCompare(b.sku)
    if (sortBy === 'category') return a.category.localeCompare(b.category) || a.name.localeCompare(b.name)
    return a.name.localeCompare(b.name)
  }), [items, search, typeFilter, categoryFilter, stockFilter, sortBy])

  return (
    <section className="page-content management-page">
      <div className="page-title-row">
        <div><div className="eyebrow">YOUR PRODUCT CATALOG</div><h1>Items</h1><p className="welcome-subtitle">Manage materials, finished products, resale goods, and supplies.</p></div>
        <button type="button" className="primary-button" onClick={onAdd}>＋ Add item</button>
      </div>
      <div className="demo-banner"><span>LOCAL DATA</span> Starting examples are marked “Starting example”; items you add are marked “User-entered”. Changes save in this browser when available, but do not sync to other devices.</div>
      <div className="management-stats">
        <div><span>All items</span><strong>{items.length}</strong></div>
        <div><span>Raw materials</span><strong>{items.filter((item) => item.type === 'Raw Material').length}</strong></div>
        <div><span>Finished / resale</span><strong>{items.filter((item) => item.type === 'Finished Product' || item.type === 'Resale Product').length}</strong></div>
        <div><span>Low stock</span><strong className="metric-alert">{items.filter((item) => item.quantity > 0 && item.quantity <= item.reorderLevel).length}</strong></div>
        <div><span>Out of stock</span><strong className="metric-alert">{items.filter((item) => item.quantity <= 0).length}</strong></div>
      </div>
      <article className="panel management-panel">
        <div className="management-toolbar">
          <div><h2>All items</h2><p>{filteredItems.length} of {items.length} products</p></div>
          <div className="filter-controls">
            <label className="inventory-search"><span aria-hidden="true">⌕</span><input aria-label="Search items" value={search} onChange={(event) => onSearchChange(event.target.value)} placeholder="Search items..." /></label>
            <select aria-label="Filter by type" value={typeFilter} onChange={(event) => setTypeFilter(event.target.value)}><option>All types</option>{ITEM_TYPES.map((type) => <option key={type}>{type}</option>)}</select>
            <select aria-label="Filter by category" value={categoryFilter} onChange={(event) => setCategoryFilter(event.target.value)}><option>All categories</option>{categories.map((category) => <option key={category}>{category}</option>)}</select>
            <select aria-label="Filter by stock status" value={stockFilter} onChange={(event) => setStockFilter(event.target.value)}><option>All stock</option><option>Low stock</option><option>Out of stock</option><option>In stock</option></select>
            <select aria-label="Sort items" value={sortBy} onChange={(event) => setSortBy(event.target.value)}><option value="name">Sort: name</option><option value="sku">Sort: SKU</option><option value="category">Sort: category</option><option value="quantity">Sort: quantity</option><option value="low-stock">Sort: low stock first</option></select>
          </div>
        </div>
        <ItemTable items={filteredItems} onAction={onAction} />
        {!items.length && <div className="business-empty-state"><strong>Your inventory is ready to begin</strong><span>Add your first product to start tracking stock.</span></div>}
        <div className="table-footer">Showing <strong>{filteredItems.length}</strong> of {items.length} items <span>{cloudSession ? 'Records for the selected business' : 'Starting examples and user-entered records'}</span></div>
      </article>
    </section>
  )
}
*/

/*
 * EXAMPLE 2 — Conditional rendering for a category illustration.
 *
 * Original source: src\CategoryBranding.jsx, lines 3-17.
 *
 * Simple explanation: if the category lookup fails, the component renders
 * nothing. If it succeeds, it returns an image configured from the category.
 *
 * Why it is declarative: the return value describes whether an image belongs
 * in the UI for the current props.
 *
 * Viva explanation: "The component conditionally returns null or an image
 * based on its category prop."
 *
 * Copied source:
export function CategoryIllustration({ category, className = '' }) {
  const selected = typeof category === 'string'
    ? BUSINESS_CATEGORIES.find((entry) => entry.id === category)
    : category

  if (!selected) return null

  return (
    <img
      className={`category-illustration ${className}`.trim()}
      src={selected.illustration}
      alt=""
      aria-hidden="true"
    />
  )
}
*/

/*
 * EXAMPLE 3 — Compose category branding from conditional UI.
 *
 * Original source: src\CategoryBranding.jsx, lines 36-55.
 *
 * Simple explanation: the branding panel chooses a category, optionally
 * displays a logo when no custom title is supplied, shows its text, and
 * includes the category illustration.
 *
 * Why it is declarative: the `!title` condition describes when the logo is
 * included, while the component tree describes the panel composition.
 *
 * Viva explanation: "This JSX declares a branding panel. Its logo is rendered
 * only when a custom title is absent."
 *
 * Copied source:
export function CategoryBranding({ category, compact = false, title, subtitle }) {
  const selected = typeof category === 'string'
    ? BUSINESS_CATEGORIES.find((entry) => entry.id === category)
    : category

  if (!selected) return null

  return (
    <div className={`category-branding ${selected.accent}${compact ? ' compact' : ''}`}>
      <div className="category-branding-copy">
        {!title && <CategoryLogo category={selected} />}
        <div>
          <strong>{title || selected.name}</strong>
          <span>{subtitle || selected.subtitle}</span>
        </div>
      </div>
      <CategoryIllustration category={selected} />
    </div>
  )
}
*/

/*
 * EXAMPLE 4 — State selects which page component is rendered.
 *
 * Original source: src\App.jsx, lines 1743-1750.
 *
 * Simple explanation: AppContent checks activePage and renders the matching
 * page component. The component receives the current inventory data and
 * callback props.
 *
 * Why it is declarative: the conditions describe which view belongs on screen
 * for each current activePage value.
 *
 * Viva explanation: "The app renders the page matching activePage. Changing
 * that state makes React render a different page component."
 *
 * Copied source:
{activePage === 'Items' && <ItemsPage key={businessCategory} items={items} search={search} onSearchChange={setSearch} onAction={handleItemAction} onAdd={() => setModal({ type: 'add' })} businessCategory={businessCategory} cloudSession={Boolean(cloudSession)} />}
{activePage === 'Inventory' && <InventoryPage key={businessCategory} items={items} transactions={transactions} reservations={reservations} locations={locations} stockTransfers={stockTransfers} onMovement={recordMovement} onTransfer={transferStock} onSaveLocation={saveLocation} businessCategory={businessCategory} cloudSession={Boolean(cloudSession)} />}
{activePage === 'Sales orders' && <SalesOrdersPage key={businessCategory} orders={salesOrders} items={items} customers={customers} returns={salesReturns} currency={currency} onSave={saveSalesOrder} onDelete={deleteSalesOrder} onSaveCustomer={saveCustomer} onDeleteCustomer={deleteCustomer} onSaveReturn={saveSalesReturn} cloudSession={Boolean(cloudSession)} />}
{activePage === 'Purchases' && <PurchasesPage key={businessCategory} suppliers={suppliers} orders={purchaseOrders} items={items} currency={currency} onSaveSupplier={saveSupplier} onDeleteSupplier={deleteSupplier} onSaveOrder={savePurchaseOrder} onDeleteOrder={deletePurchaseOrder} cloudSession={Boolean(cloudSession)} />}
{activePage === 'Specifications' && <Suspense fallback={<div className="page-content"><p>Loading specifications…</p></div>}><RecipesPage key={businessCategory} items={items} recipes={recipes} onSave={saveRecipe} onDelete={deleteRecipe} /></Suspense>}
{activePage === 'What If? Simulator' && <SimulatorPage key={businessCategory} items={items} recipes={recipes} reservations={reservations} businessCategory={businessCategory} />}
*/

export default function DeclarativeReference() {
  return (
    <main>
      <h1>Declarative programming in Kosthagara</h1>
      <p>The excerpts in the comments show JSX layouts, conditional rendering, lists, and state-selected pages.</p>
      <p>They are reference examples only and are not connected to the deployed app.</p>
    </main>
  )
}
