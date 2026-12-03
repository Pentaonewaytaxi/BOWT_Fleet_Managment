# BOWT Fleet Management

A fleet and taxi operations platform for the BOWT taxi business.

## Product scope
- Web Admin Panel for bookings, vendors, drivers, vehicles, dispatch, expenses, settlements, receivables, marketplace and reports.
- Driver application for assigned-trip notifications, trip workflow, expense capture (including live-trip entries and photo evidence), and completion.
- Supabase Postgres, Auth, Storage and Realtime as backend.
- Excel export and shareable vendor payment statements.

## Development principles
1. Preserve the existing taxi website and its database. This project uses its own Supabase project.
2. Never store secrets in source control or browser code.
3. Enforce roles and row access in the database, not only in the UI.
4. Keep an audit trail for booking, trip, expense and payment changes.
5. Separate vendor payable, vendor receivable, customer collection and business commission.
6. Verify each module with tests before calling it complete.

## Current status
- Repository initialized with product requirements and business-rule notes.
- Dedicated Supabase project provisioned in Mumbai (ap-south-1).
- Database schema and application code have not yet been deployed.

## Planned modules
See docs/PRODUCT_REQUIREMENTS.md and docs/FINANCIAL_RULES.md.

## Planned delivery sequence
1. Confirm business settlement rules and user roles.
2. Build and test database schema, constraints, indexes, RLS and audit trail.
3. Build Admin Panel authentication and core master data.
4. Build booking intake, vendor assignment and dispatch.
5. Build driver trip workflow and expense evidence.
6. Build ledgers, pending settlements, Excel export and sharing.
7. Build marketplace and own-booking / outsourced-booking commission flows.
8. Run end-to-end, security, mobile and regression testing.
9. Deploy and prepare Android driver app distribution.

No production-ready or error-free claim is made until the corresponding tests pass.
