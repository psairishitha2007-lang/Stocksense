/*
 * VIVA REFERENCE ONLY — this file is not imported by the application.
 * The copied components and JSX excerpts are enclosed in comments for study.
 *
 * Paradigm: component-based design.
 * Kosthagara divides the interface into focused React components. Parent
 * components compose children and pass data, callbacks, and configuration as
 * props.
 */

/*
 * EXAMPLE 1 — Reusable modal component.
 *
 * Original source: src\Inventory.jsx, lines 8-22.
 *
 * Simple explanation: Modal owns the common dialog frame, header, close
 * behavior, and child-content slot. Different forms reuse this wrapper.
 *
 * Why it is component-based: dialog structure is separated from the specific
 * content inserted through the children prop.
 *
 * Viva explanation: "Modal is a reusable component. It handles shared dialog
 * behavior and lets each caller provide its own content as children."
 *
 * Dependencies: React renders the JSX; the caller supplies title, description,
 * onClose, wide, and children.
 *
 * Copied source:
function Modal({ title, description, onClose, children, wide = false }) {
  return (
    <div className="modal-backdrop" role="presentation" onMouseDown={(event) => {
      if (event.target === event.currentTarget) onClose()
    }}>
      <section className={`management-modal${wide ? ' wide' : ''}`} role="dialog" aria-modal="true" aria-labelledby="modal-title">
        <header className="modal-heading">
          <div><h2 id="modal-title">{title}</h2>{description && <p>{description}</p>}</div>
          <button className="modal-close" type="button" onClick={onClose} aria-label="Close dialog">×</button>
        </header>
        {children}
      </section>
    </div>
  )
}
*/

/*
 * EXAMPLE 2 — Reusable form-field component.
 *
 * Original source: src\Inventory.jsx, lines 24-32.
 *
 * Simple explanation: Field keeps the label, child input, and optional error
 * message together. The caller chooses which input to pass as children.
 *
 * Why it is component-based: form markup and error display are shared instead
 * of being reimplemented for every field.
 *
 * Viva explanation: "Field is a small reusable component that composes a label
 * with whichever input its parent supplies."
 *
 * Copied source:
function Field({ label, error, children, className = '' }) {
  return (
    <label className={`form-field ${className}`}>
      <span>{label}</span>
      {children}
      {error && <small className="field-error">{error}</small>}
    </label>
  )
}
*/

/*
 * EXAMPLE 3 — A table component receives data and action callbacks as props.
 *
 * Original source: src\Inventory.jsx, lines 434-472.
 *
 * Simple explanation: ItemTable owns the table layout. It receives items and
 * onAction from its parent, maps the items into rows, and calls onAction when
 * the user chooses View, Edit, or Delete.
 *
 * Why it is component-based: the table has one responsibility and communicates
 * with its parent through props rather than owning the whole inventory page.
 *
 * Viva explanation: "ItemTable is a child component. It receives inventory
 * records and a callback, then renders a row for each item."
 *
 * Dependencies: useCurrency, ItemCode, StockStatus, and item data are defined
 * or imported in Inventory.jsx.
 *
 * Copied source:
function ItemTable({ items, onAction }) {
  const { formatMoney, currency, formatNumber } = useCurrency()
  return (
    <div className="table-wrap inventory-table-wrap">
      <table className="inventory-table">
        <thead><tr>
          <th>PRODUCT</th><th>SKU</th><th>BARCODE</th><th>HSN / SAC</th><th>GST</th><th>BATCH / SERIAL</th><th>LOCATION</th><th>CATEGORY</th><th>TYPE</th><th>AVAILABLE</th><th>COST / UNIT</th><th>SELL PRICE</th><th>REORDER</th><th>STATUS</th><th>ACTIONS</th>
        </tr></thead>
        <tbody>
          {items.map((item) => (
            <tr key={item.id}>
              <td><div className="item-cell">{shouldShowItemThumbnail(item) && <span className={`item-thumb ${item.tone}`}>{item.initials}</span>}<span><strong>{item.name}</strong><small>{item.dataSource === 'demo' ? 'Starting example' : 'User-entered'}{item.supplier ? ` · ${item.supplier}` : ''}</small></span></div></td>
              <td><span className="sku-value">{item.sku}</span></td>
              <td><ItemCode value={item.sku} mode="barcode" /></td>
              <td><span className="sku-value">{item.hsnSacCode || '—'}</span></td>
              <td>{item.gstRate == null ? '—' : `${item.gstRate}%`}</td>
              <td><span className="sku-value">{item.batchNumber || item.serialNumber || '—'}</span>{item.batchNumber && item.serialNumber && <small className="table-secondary">{item.serialNumber}</small>}</td>
              <td>{item.location || 'Main store'}</td>
              <td>{item.category}</td>
              <td><span className={`type-badge ${item.type === 'Finished Product' ? 'finished' : ''}`}>{item.type}</span></td>
              <td><strong>{formatNumber(item.quantity, { maximumFractionDigits: 2 })} {item.unit}</strong></td>
              <td title={`Recorded as ${item.currencyCode ?? 'unknown'}; displayed as ${currency} without exchange-rate conversion.`}>{Number.isFinite(item.costPerUnit) ? formatMoney(item.costPerUnit) : 'Not recorded'}{item.currencyCode && item.currencyCode !== currency && <small className="table-secondary">Recorded {item.currencyCode}</small>}</td>
              <td title={item.sellingPrice == null ? undefined : `Recorded as ${item.sellingPriceCurrencyCode ?? item.currencyCode ?? 'USD'}; displayed as ${currency} without exchange-rate conversion.`}>{item.sellingPrice == null ? '—' : formatMoney(item.sellingPrice)}{item.sellingPriceCurrencyCode && item.sellingPriceCurrencyCode !== currency && <small className="table-secondary">Recorded {item.sellingPriceCurrencyCode}</small>}</td>
              <td>{formatNumber(item.reorderLevel, { maximumFractionDigits: 2 })} {item.unit}</td>
              <td><StockStatus item={item} /></td>
              <td>
                <div className="row-actions">
                  <button type="button" onClick={() => onAction('view', item)} aria-label={`View ${item.name}`}>View</button>
                  <button type="button" onClick={() => onAction('edit', item)} aria-label={`Edit ${item.name}`}>Edit</button>
                  <button className="delete-action" type="button" onClick={() => onAction('delete', item)} aria-label={`Delete ${item.name}`}>Delete</button>
                </div>
              </td>
            </tr>
          ))}
          {!items.length && <tr><td className="empty-state" colSpan="15">No items match those search and filter choices.</td></tr>}
        </tbody>
      </table>
    </div>
  )
}
*/

/*
 * EXAMPLE 4 — A small wrapper composes the form and shared modal.
 *
 * Original source: src\Inventory.jsx, lines 708-710.
 *
 * Simple explanation: ItemFormModal forwards the item, list, business
 * category, save callback, and close callback to ItemForm.
 *
 * Why it is component-based: the exported modal boundary is separate from the
 * form implementation and lets AppContent compose it where needed.
 *
 * Viva explanation: "This wrapper composes the ItemForm into the application
 * and passes the data and callbacks it needs through props."
 *
 * Copied source:
export function ItemFormModal({ item, items, businessCategory, onSave, onClose }) {
  return <ItemForm item={item} items={items} businessCategory={businessCategory} onSave={onSave} onClose={onClose} />
}
*/

/*
 * EXAMPLE 5 — Compose a branding component from smaller components.
 *
 * Original source: src\CategoryBranding.jsx, lines 36-55.
 *
 * Simple explanation: CategoryBranding selects the category and assembles
 * CategoryLogo, text, and CategoryIllustration into one panel.
 *
 * Why it is component-based: smaller components own the logo and illustration;
 * CategoryBranding combines them into a larger UI unit.
 *
 * Viva explanation: "The parent branding component is composed from reusable
 * child components, and the category settings are passed as props."
 *
 * Dependencies: BUSINESS_CATEGORIES, CategoryLogo, and CategoryIllustration
 * are declared or imported in CategoryBranding.jsx.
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
 * EXAMPLE 6 — The application composes page and modal components.
 *
 * Original source: src\App.jsx, line 1743.
 * Original source: src\App.jsx, lines 1776-1777.
 *
 * Simple explanation: AppContent selects ItemsPage for the Items route and
 * conditionally mounts ItemFormModal for add/edit. It passes current data and
 * callbacks as props.
 *
 * Why it is component-based: AppContent coordinates the page-level components;
 * ItemsPage and ItemFormModal handle their own focused interface tasks.
 *
 * Viva explanation: "The top-level app composes feature components and passes
 * the state and functions they need, rather than putting the whole interface
 * into one component."
 *
 * Copied source:
{activePage === 'Items' && <ItemsPage key={businessCategory} items={items} search={search} onSearchChange={setSearch} onAction={handleItemAction} onAdd={() => setModal({ type: 'add' })} businessCategory={businessCategory} cloudSession={Boolean(cloudSession)} />}

{modal?.type === 'add' && <ItemFormModal items={items} businessCategory={businessCategory} onSave={saveItem} onClose={() => setModal(null)} />}
{modal?.type === 'edit' && <ItemFormModal item={modal.item} items={items} businessCategory={businessCategory} onSave={saveItem} onClose={() => setModal(null)} />}
*/

export default function ComponentBasedReference() {
  return (
    <main>
      <h1>Component-based design in Kosthagara</h1>
      <p>The excerpts in the comments show reusable controls, props, callbacks, and component composition.</p>
      <p>These are study references only and are not imported into App.jsx.</p>
    </main>
  )
}
