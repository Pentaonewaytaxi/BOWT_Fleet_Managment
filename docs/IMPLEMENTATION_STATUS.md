# BOWT One — implementation status

## Product shape
- One installable responsive PWA for Driver and Vendor roles.
- One responsive Web Admin workspace for office operations.
- Role-specific screens and row-level access are enforced by Supabase Auth, RLS policies and server-side booking RPCs.
- Driver and Vendor are not separate products; the same app routes to the correct workspace after login.

## Implemented backend workflows
- Admin booking creation with generated booking code and customer record.
- Approved Vendor and Driver checks before dispatch.
- Vendor can accept an assigned market booking and assign only an approved driver and the Vendor's own approved vehicle.
- Assignment and Vendor-offer notifications are written to the user's in-app notification table.
- Driver booking status progression, duty attendance RPCs, GPS updates and trip-linked expense/fuel entries.
- Private partner-document and trip-receipt Storage buckets.
- Driver and Vendor pending onboarding screens for required documents.
- Admin document approval; driver activation requires an approved driving licence, vendor activation requires an approved business-registration document, and vendor vehicle activation requires approved RC, insurance and permit documents.
- Driver fuel and general expenses are reviewed in one Admin inbox. Approval posts the expense to the party ledger.
- Booking financial terms distinguish customer fare, BOWT agreed income, collection holder, driver collection instruction, vendor payable/receivable and commission payable.
- Driver-reported customer collections remain pending until Admin verifies the payment. Verified payments update the booking's verified collection total.
- Party ledger posting is idempotent through `ledger_entries.source_key`.
- Booking accruals remain pending until trip completion. Cancellation reverses booking accrual lines only; real payments and actual expenses are not silently erased.
- Admin Accounts & Settlements shows customer, vendor and driver ledger balances, booking terms and payment verification.
- Vendor and Driver workspaces show their own posted ledger balances and transaction history.

## Ledger conventions
- Positive customer balance: customer owes BOWT.
- Positive vendor balance: vendor owes BOWT. Negative vendor balance: BOWT owes vendor.
- Positive driver balance: driver owes BOWT. Negative driver balance: BOWT owes driver.
- Verified customer collection by a Driver credits the customer ledger and debits the Driver ledger (cash held by Driver).
- Driver cash handover credits the Driver ledger and debits Office Cash/Bank.
- Payment to a Vendor or Driver debits that party ledger and credits Office Cash/Bank.
- Vendor receipt credits the Vendor ledger and debits Office Cash/Bank.
- Approved Driver-paid expenses credit the Driver ledger (reimbursement due) and debit the relevant expense account.
- Approved company-paid expenses debit the relevant expense account and credit Office Cash/Bank.

## Verified rollback-only database scenarios
### Scenario A — Driver collects ₹1,800; Vendor payable ₹300
Booking terms: customer fare ₹1,800, BOWT agreed income ₹1,500, Vendor payable ₹300, Driver collection instruction ₹1,800.
On trip completion the ledger posted:
- Customer debit ₹1,800
- Vendor credit ₹300
- BOWT Operating Revenue credit ₹1,500

### Scenario B — Vendor collects from customer and owes BOWT ₹1,500
Booking terms: Vendor collection holder, BOWT agreed income ₹1,500, Vendor receivable ₹1,500.
On trip completion the ledger posted:
- Vendor debit ₹1,500
- BOWT Operating Revenue credit ₹1,500

### Dispatch and notification test
An authenticated-role transaction verified that an approved Vendor can accept an assigned booking and assign only its own approved Driver and Vehicle. The test also verified Vendor-offer and Driver-assignment notification records. Test rows were rolled back.

All scenario tests use transactions that are rolled back. No test customer, booking, payment or ledger rows are intended to remain in the production database.

## Deployment and remaining work
1. The `partner-register` Edge Function source is committed but is not deployed yet. Public Driver/Vendor self-registration and Vendor-created Driver accounts will not create Auth users until deployed. Use:
   ```bash
   supabase functions deploy partner-register --no-verify-jwt --project-ref ljhxfajcgrsdnzvxtdfk
   ```
   Do not put a Supabase service-role/secret key in browser code or commit it to GitHub.
2. Background push when the app is closed still needs VAPID/Web Push credentials and device testing. Current in-app notifications/browser alerts require the app to be open.
3. Supabase Security Advisor reports leaked-password protection is disabled. Enable it in the Supabase Auth security settings before production use.
4. Full Android device QA, real account registration, receipt upload, payment verification, settlement/reversal, attendance and route-rate acceptance tests are still required before calling this production-complete.
5. Payment gateways, Tally export, FASTag/NETC reconciliation, maps routing and production live-location monitoring need separate credentials and acceptance tests.
6. GitHub JavaScript syntax checks and PWA manifest parsing pass. The GitHub Actions workflow is included; no successful Actions run has yet been confirmed for the current branch.
