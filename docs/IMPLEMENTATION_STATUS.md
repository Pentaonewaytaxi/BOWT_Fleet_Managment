# BOWT One — implementation status

## Product shape
- One installable responsive PWA for Driver and Vendor roles.
- One responsive Web Admin workspace for office operations.
- Driver and Vendor are not separate products; the same app routes to the correct workspace after login.
- Supabase Auth, row-level security and server-side booking functions enforce access and business rules.

## Implemented application workflows
- Admin booking entry with automatic booking code, customer/vendor linking, service-specific trip details and ordered return-trip stops.
- Admin driver and vehicle masters, dispatch and booking views.
- Driver login using mobile number and password (no OTP); assigned bookings only.
- Vendor login using mobile number and password; vendor-owned driver and vehicle workspaces.
- Vendor registration, vendor-created driver registration and Admin approval workflow.
- Vendor vehicle registration with RC, insurance and permit documents; vehicle activation requires all three documents approved.
- Driver registration with driving-licence document; driver activation requires Admin approval of the licence.
- Vendor can accept an assigned market booking and assign only its own approved driver and approved vehicle.
- Booking assignment and vendor-offer notifications are stored in the in-app notification table.
- Driver trip status progression, Duty Start / Duty End attendance, outstation bhatthu rules, GPS updates and trip-linked expense/fuel entries.
- Private partner-document and trip-receipt Storage buckets; Admin can open documents using short-lived signed URLs.
- Admin expense review inbox for trip expenses and fuel/FASTag entries.
- Driver collection report remains pending until Admin verifies the payment; verification updates the booking's actual collected amount.
- Admin accounts/settlements screen and Driver/Vendor ledger views.
- All Bookings now has an Open Details action. The booking detail page aggregates booking, driver, vehicle, vendor, booking financial terms, trip expenses, fuel/FASTag logs, payments, driver settlements and booking-linked ledger entries, with posted debit/credit balance check.
- Idempotent party-ledger posting for booking accruals, verified payments, driver settlements and approved trip/fuel expenses.
- Booking accruals remain pending until trip completion. Cancellation reverses booking accruals while preserving real payments and expenses for refund/recovery.
- Driver collection RPC's privileged implementation is held in the non-exposed private schema; the public RPC wrapper is SECURITY INVOKER.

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
All scenarios below ran inside transactions that were rolled back. No QA customer, booking, payment or ledger rows were retained.

### Scenario A — Customer fare Rs 1,800; Vendor payable Rs 1,500; BOWT income Rs 300
- Customer debit Rs 1,800.
- Vendor credit Rs 1,500.
- BOWT Operating Revenue credit Rs 300.
- Total debit and credit balanced.

The same vendor-payable scenario was also verified with a manually entered external vendor that has no app login; the settlement ledger does not require a Vendor PWA account.

### Scenario B — Vendor collects from customer and owes BOWT Rs 1,500
- Vendor debit Rs 1,500.
- BOWT Operating Revenue credit Rs 1,500.
- Driver collection is disabled for this booking.

### Scenario C — Driver reports a customer collection
- Driver collection creates a pending payment and increments the reported (not yet verified) amount.
- Admin verification updates the verified customer collection total.
- Completing the trip posts the pending ledger lines; debit and credit totals balance.

### Dispatch and notification
- An authenticated-role transaction verified that a Vendor can accept an assigned booking only by assigning its own approved Driver and Vehicle.
- The transaction also verified the Vendor-offer and Driver-assignment notification records.
- Test rows were rolled back.

## Current deployment
- Latest main commit includes the booking detail module and navigation.
- Latest preview: https://bowt-fleet-management-3b18bpu4b-pentaonewaytaxi.vercel.app
- GitHub repository: https://github.com/Pentaonewaytaxi/BOWT_Fleet_Managment
- Active development branch: `main`.
- Previous Draft PR remains historical; new changes are committed directly to `main` as requested.
- Supabase project ref: `ljhxfajcgrsdnzvxtdfk`, Mumbai region.
- Supabase migrations through `20261209110000` are applied.
- Edge Functions `partner-register`, `admin-create-driver` and `admin-review-partner` are deployed and ACTIVE.
- Latest preview: https://bowt-fleet-management-kfa7jj512-pentaonewaytaxi.vercel.app
- GitHub Actions syntax/PWA checks pass on the latest development commit.

## Remaining before production sign-off
1. The commercial model still needs a second independent supplier party and settlement leg for bookings where both a booking-source Vendor and a different market Supplier participate. The current single vendor-settlement party cannot correctly represent every one of the owner's four collection scenarios yet. Do not sign off these dual-party cases until the second leg is implemented and scenario-tested.
2. The booking form's commission field is currently hidden and defaults to zero; auto-margin is calculated, but commission payable to a named vendor/supplier is not yet fully auto-derived for all four scenarios. This must be completed before real-world accounting sign-off.
3. Background push notifications when the PWA is closed require Web Push/VAPID credentials and real Android/iOS device testing. Current in-app notifications and browser alerts require the app to be open.
4. Enable Supabase Auth leaked-password protection in the Auth security settings.
5. Run real-user acceptance tests for Driver/Vendor registration, document uploads, approval, dispatch, expense receipts, payment verification, settlement and reversal.
6. Test install/update/offline behavior and camera/file upload on supported Android devices; verify iOS PWA limitations separately.
7. Tally export, FASTag/NETC reconciliation, maps routing, payment gateway integrations and production live-location monitoring need separate requirements/credentials and acceptance tests.

The app is a live development preview, not yet declared production-complete. Do not enter real customer trips until the owner completes the acceptance checks and approves production release.
