# React + Vite

This template provides a minimal setup to get React working in Vite with HMR and some ESLint rules.

Currently, two official plugins are available:

- [@vitejs/plugin-react](https://github.com/vitejs/vite-plugin-react/blob/main/packages/plugin-react) uses [Oxc](https://oxc.rs)
- [@vitejs/plugin-react-swc](https://github.com/vitejs/vite-plugin-react/blob/main/packages/plugin-react-swc) uses [SWC](https://swc.rs/)

## React Compiler

The React Compiler is not enabled on this template because of its impact on dev & build performances. To add it, see [this documentation](https://react.dev/learn/react-compiler/installation).

## Expanding the ESLint configuration

If you are developing a production application, we recommend using TypeScript with type-aware lint rules enabled. Check out the [TS template](https://github.com/vitejs/vite/tree/main/packages/create-vite/template-react-ts) for information on how to integrate TypeScript and [`typescript-eslint`](https://typescript-eslint.io) in your project.

## Inventory, sales, and purchasing rules

## Optional Supabase accounts and cloud workspaces

Kosthagara can run as a browser-local workspace or use Supabase for email/password accounts and private, per-account workspaces. To enable accounts:

1. Create a disposable Supabase project and apply the workspace and normalized migrations below, in order, using its SQL Editor.
2. Copy `.env.example` to `.env.local` and set `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` using the project URL and its public publishable/anon key. Never put a Supabase service-role key in this frontend.
3. In the Supabase Dashboard, enable the Email provider and email/password sign-in, require email confirmation, and set the Site URL plus Additional Redirect URLs to the local app origin and any disposable hosted test origin. Custom SMTP is not required for the Supabase client; the built-in email service can be used for testing subject to Supabase's recipient and rate limits.
4. The app uses Supabase's default **Confirm signup** email link; custom SMTP and a custom domain are not required for the client flow. Configure a production SMTP provider only if you need custom email templates or production delivery beyond Supabase's built-in testing restrictions. If email confirmation is disabled, Supabase may create an authenticated session immediately; the app rejects that signup and asks you to enable confirmation.
5. From the top-level Stocksense project root, restart the Vite server after changing `.env.local`. The app reports which variable is missing if Supabase cannot be initialized. The cloud account screen appears when both variables are present. Choose **Continue with the browser-only workspace** to use local mode instead.

Signup creates the account with `signUp` and asks the user to click Supabase's confirmation link. The Supabase client detects the redirect session, and only a session whose user has a confirmed email can open the private workspace. Expired or invalid links can request a new signup confirmation email. Password login, session restore/refresh, auth-state changes, and logout use the Supabase client; browser-only mode remains separate and does not authenticate a cloud account.

## Deploying on Netlify

The top-level `netlify.toml` configures `npm run build`, publishes `dist`, selects Node 22, and rewrites SPA routes to `index.html` so nested URLs work on refresh. In Netlify's site environment variables, set `VITE_SUPABASE_URL` to the existing Supabase project URL and `VITE_SUPABASE_ANON_KEY` to its publishable/anon key. These Vite variables are included in browser code; never set a service-role or secret key. Add the Netlify site URL (and any custom domain) to Supabase Auth's allowed redirect URLs and use the deployed origin as its Site URL when appropriate.

Cloud accounts use business-scoped normalized repositories when the migrations below are installed. RLS and repository queries scope records to the signed-in owner and selected business. New businesses accept custom names and start empty; no sample module records are inserted. The original JSON workspace is retained for compatibility and backfill recovery. Browser-only mode continues to use local storage and its existing demo workspaces.

### Normalized backend integration and legacy backfill

The normalized repositories are connected to the business, inventory, commerce, production, specification, and activity UI flows. Inventory, sales, returns, purchases, production, and transfers use transactional RPCs. Stock-in uses one idempotent RPC for the quantity change, movement row, item/location metadata, and activity event. Supporting records such as customers, suppliers, locations, and categories use business-scoped CRUD. The app reloads the selected business after successful writes and does not autosave normalized state over the retained JSON workspace.

For a disposable Supabase project, apply these SQL files in order using the Supabase SQL Editor:

1. `supabase/migrations/202610240001_business_workspaces.sql`
2. `supabase/migrations/202612030001_normalized_business_data.sql`
3. `supabase/migrations/202612030002_transactional_sales.sql`
4. `supabase/migrations/202612030003_transactional_purchases.sql`
5. `supabase/migrations/202612030004_transactional_production.sql`
6. `supabase/migrations/202612030005_legacy_workspace_backfill.sql`
7. `supabase/migrations/202612030006_business_scoped_repositories.sql`
8. `supabase/migrations/202612030007_protect_legacy_business_profiles.sql`

Migration 005 adds an authenticated, owner-scoped backfill from the retained cloud JSON workspace. It reports import failures and is repeatable; it does not delete or replace the source workspace. Planner scenarios and some profile settings remain in JSON/profile data. Migration 006 adds custom-named businesses and selected-business scoping. Creating a business inserts only the business record; it does not seed inventory, categories, specifications, customers, suppliers, orders, purchases, expenses, production, or activity.

Rollback/recovery: switch back to a JSON-only frontend and keep both the original JSON workspace and normalized rows intact. Do not remove normalized data as part of rollback. Take a database backup and review any owner-specific cleanup separately in a disposable project. Never apply migrations to production or modify production data without explicit approval.

### Local PostgreSQL validation

On Windows with PostgreSQL 16 binaries installed, run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\supabase\tests\run-local-postgres-tests.ps1
```

If PostgreSQL is installed elsewhere, pass its `bin` directory with `-PostgreSqlBin`. The runner creates a uniquely named temporary cluster with a random ephemeral SCRAM password bound to loopback, installs a minimal `auth.uid()`/role compatibility shim, applies the workspace migration and normalized migrations 001–007 in order, runs SQL integration assertions, runs two concurrent stock-in transactions against one item, verifies the result from a fresh authenticated connection, then stops and removes only that temporary cluster. It does not connect to the running Windows PostgreSQL service, a Supabase project, or production data.

The repeatable scenarios cover legacy normalized-data preservation during migration, custom business names, empty business initialization, business/user RLS and composite foreign-key isolation, legacy-profile RLS, stock-in rollback/idempotency, stock-out and reservation checks, transfers, sales/returns, purchase receipts, production reservation/consumption/dispatch, partial backfill and retry, and concurrent inventory updates. The local run passes on PostgreSQL 16.16. It found and fixed runtime SQL issues in idempotency lookups and PL/pgSQL name resolution, and added atomic location-allocation updates alongside stock changes.

This is native PostgreSQL validation, not a full Supabase stack: the auth schema and roles are local shims, and Supabase Auth, PostgREST request/JWT handling, dashboard settings, and hosted RLS behavior have not been tested against a Supabase instance. Do not claim the backend is live or deploy based on this test alone; run the suite against a disposable Supabase project before production approval.

### Normalized cloud backup restore design (not enabled)

Normalized-cloud imports remain disabled; the JSON workspace restore path must not write over normalized records. A future restore should target only the explicitly selected `business_id`, with an explicit replacement preview and record counts. It should validate the backup version, every record shape and numeric/date constraint, plus cross-record references (items, customers, suppliers, specifications, and order lines) both in the client and again in PostgreSQL.

The restore should be one authenticated RPC and one database transaction: verify owner/business access, enforce an idempotency key and payload hash, serialize against all mutations for that business, save a durable pre-restore snapshot, replace only that business's normalized rows in dependency-safe order, update its profile, and record the restore result. Any exception must roll the entire import back. Keep the snapshot after commit and provide a separate owner/business-scoped rollback RPC that can restore it atomically; do not make recovery depend on the browser retaining the original file. Normalized exports should likewise come from a consistent database snapshot. This requires all existing write RPCs to use the same per-business serialization mechanism before restore is enabled; a frontend-only preview or a business-row lock alone is insufficient.

---

In browser-only mode, **Return to the existing local workspace** opens the browser's demo workspace with sample inventory marked **Starting example**. Completing first-time organisation setup instead creates a blank local business; it does not preload sample records. Items added in the app are marked **User-entered**. Workspaces, organisation settings, currency settings, sales, purchases, expenses, and inventory movements are saved in browser local storage when the browser allows it. This local session storage is not a secure database, account, or synced backup. Existing saved sessions are preserved. Corrupt application data is left untouched until the user explicitly chooses to replace it.

**Data Backup & Recovery** is available from Business settings. Export creates a versioned JSON file containing supported workspace data, activity history, and currency settings. Import validates the complete backup and presents a summary before the user confirms replacement. Import is limited to 10 MB. Local/demo and legacy JSON cloud workspaces support restore; restore is currently blocked in normalized cloud mode to prevent replacing or desynchronizing normalized records. Normalized cloud export reflects the selected business's loaded data. Supported unknown fields are preserved except credential-like fields, which are excluded from exports and cause imports to be rejected. Currency amounts and inventory quantities are restored as recorded with no conversion. Backups contain private business and organisation information; keep them secure. This manual file export is not cloud storage or a secure backup service. Passwords, authentication secrets, tokens, credentials, and OTP values are not included.

**Activity History** is available in the workspace navigation. Successful supported actions are recorded for the active business. Local history persists in browser storage and supported JSON backups; normalized cloud history is stored in the business-scoped database. CSV exports honor the current search, category, and date filters. This is operational history, not a tamper-proof compliance audit log.

**Business Insights** provides read-only, deterministic metrics from the selected workspace. Inventory value is quantity × recorded unit cost and is grouped by recorded currency without conversion. Sales analysis counts only valid, dated Completed orders; cancelled, pending, and confirmed orders are excluded. Demand averages and no-sales findings require coverage of the selected observation period and at least 28 days of dated completed sales history. Relative fast/slow rankings require at least four products with sales in that period. Gross profit is only available when all valid sales in the period have current item costs recorded in the same currency as the order; it is an estimate, not a historical cost ledger. Excess stock is assessed only when an explicit target or maximum stock field exists; current reorder levels are minimums and are not treated as targets. Reorder recommendations check remaining quantities on matching-unit Draft, Ordered, and Partially Received purchase orders, but never create purchases. Insights never update inventory. CSV export includes summary metrics and recommendation findings.

Workspace setup lets each customer describe their own business type in free text rather than requiring a preset industry. New businesses use a flexible workspace that starts empty; older category workspaces retain their category-specific inventory fields and saved data. Unit cost is optional when unknown, and stock quantity remains separate from all monetary values. Zero stock is reported separately from positive stock at or below its reorder threshold.

- **Sales orders:** Pending and Confirmed orders do not reserve or deduct stock. Marking an order Completed deducts its listed product quantities once. Editing a completed order adjusts stock only by the quantity difference. Changing a completed order to another status restores the deducted quantities; cancelling an order that was never completed does not change stock. Re-completing a cancelled order deducts stock again after checking availability.
- **Sales returns:** Returns can be recorded only for Completed sales orders. Returned quantities restore stock once, are retained in workspace backups, and cannot exceed the remaining quantity sold. A completed order with returns cannot be cancelled or have returned product quantities changed, preventing duplicate stock restoration. Recording a return does not issue a refund or credit note.
- **Purchase orders:** Draft and Ordered records do not change stock. Recording a delivery adds only the increase in cumulative received quantity. Later receipts add only the newly received remainder. Editing received quantities reconciles the difference; cancelling an order removes its received quantities only if doing so does not take inventory below reserved stock or zero.
- **Money and reports:** Prices, costs, and expenses are stored as numeric amounts with their recorded currency. Displays do not apply exchange rates; mixed-currency totals remain separated by currency. Sales revenue counts completed sales only. Purchase cost counts received quantities and is not a payment ledger. Users can separately record other business expenses (for example transport or fees). Estimated profit is shown only when every completed sale has an available item cost in the same currency as the sale; the estimate is sales revenue minus sold quantities at the item's currently recorded unit cost minus recorded other expenses. It is not a historical cost ledger, and received purchase costs are shown separately rather than subtracted again. Missing or mismatched costs make the estimate unavailable.
- **Quick sales:** Recording a quick sale creates a completed sales order for a walk-in customer, so revenue, stock movements, and reports use the same records as regular customer orders. Stock is checked against available inventory and reservations before the sale is saved.
- **Part-Time Business Planner:** Up to three browser-local scenarios can be compared for different products, quantities, materials, prices, packaging, and other planned expenses. Estimated profit is projected revenue minus listed material cost, packaging, and entered expenses; margin is estimated profit divided by projected revenue. Break-even quantity uses entered variable costs per product and other expenses as fixed costs, and is omitted when those values do not support a meaningful result. These are planning estimates, not guaranteed earnings. Optional inventory links only compare quantities and available stock; the planner does not create orders, record sales, or change inventory. Scenario amounts retain their entered currency and are never exchange-converted.
- **Existing production orders:** Specification-based production reservations and material usage remain separate from Sales orders. Confirming a production order reserves materials; recording production deducts actual materials and adds finished goods; dispatch deducts finished products.

## Browser-only account and organisation onboarding

In browser-only mode, the welcome, sign-in, sign-up, and organisation onboarding are frontend setup screens only. There is no authentication provider and no real account is created. Passwords are used briefly for form validation and are discarded; never use a real password in local setup. Profile and organisation details are stored only in this browser when local storage is available and are not synced or backed up. Completing onboarding selects one of the existing category workspaces; separate organisation isolation per organisation is not implemented.
