# BOWT Fleet Management — BOWT One

BOWT One is a taxi/fleet operations platform for the BOWT business. It is a single role-based application:
- **Web Admin:** office booking, dispatch, approvals, accounts, expenses, attendance and reports.
- **One mobile-friendly PWA:** the same app opens a Driver or Vendor workspace according to the signed-in role.
- **One Supabase backend:** shared booking engine, authentication, storage, notifications and party ledgers.

It is purpose-built for passenger taxi operations and does not connect to or modify the existing taxi website database.

## Current development preview

- Preview URL: https://bowt-fleet-management-2iavejkx4-pentaonewaytaxi.vercel.app
- GitHub: https://github.com/Pentaonewaytaxi/BOWT_Fleet_Managment
- Development branch: `feature/unified-role-app`
- Draft pull request: https://github.com/Pentaonewaytaxi/BOWT_Fleet_Managment/pull/1
- Supabase project: `ljhxfajcgrsdnzvxtdfk` (Mumbai region).

The latest preview is a development build. It is not yet approved as a production release.

## Implemented modules

### Admin Web
- Booking form with Local Pickup/Drop, Local Rental, One Way Drop and Return Trip.
- Booking source and vehicle source selection, customer/vendor details, pickup/drop information and automatic booking ID.
- Driver and vehicle masters, booking assignment and dispatch.
- Driver/vendor/vehicle document approval.
- Expense and fuel/FASTag review.
- Accounts, customer/vendor/driver ledgers, payment verification and settlement screens.
- Attendance, salary, route-wise driver rates, outstation bhatthu, location and reports.

### Unified Driver/Vendor PWA
- Mobile/password login without OTP.
- Driver: assigned bookings, trip status, duty start/end, attendance, expense/fuel receipts, customer collection reporting and earnings.
- Vendor: booking offers, accept/reject, assign approved vendor-owned driver/vehicle, register drivers/vehicles, upload required documents and view statements.

### Backend
- Supabase Auth with trusted `app_metadata.role`.
- RLS policies for Admin, Driver and Vendor ownership boundaries.
- Atomic booking creation RPC and database-generated booking codes.
- Vendor assignment validation in PostgreSQL.
- Private Storage for partner documents and trip receipts.
- In-app notification records and browser alerts.
- Party ledger posting for booking accruals, verified payments, approved expenses/fuel and driver settlements.
- Audit log and reversal-safe booking cancellation handling.

## Supabase connection

The Supabase project URL and public publishable key are preconfigured in `app.js`. The publishable key is designed for browser use. **Never place a service-role or secret key in browser code, HTML, GitHub or screenshots.**

## Local development

1. Clone the repository.
2. Serve the project root with a static server (for example, VS Code Live Server or `python -m http.server 8080`).
3. Open `http://localhost:8080`.
4. Sign in using the provisioned Admin email/password, or register a Driver/Vendor using mobile/password and wait for Admin approval.

## Quality and release status

- GitHub Actions checks JavaScript syntax, the PWA manifest and required app entry points.
- Database booking/ledger/driver-collection scenarios are tested in rollback-only transactions.
- See [Implementation Status](docs/IMPLEMENTATION_STATUS.md) and [Financial Rules](docs/FINANCIAL_RULES.md).

## Remaining production gates

Background push when the app is closed requires VAPID/Web Push credentials. Supabase leaked-password protection must be enabled. Real-device and real-account acceptance testing is still required for onboarding, document uploads, dispatch, expenses, settlements and payment verification. Tally export, FASTag/NETC reconciliation, maps routing and payment gateway integrations are separate future modules.

**Do not treat the current preview as production-complete until the remaining release gates have passed.**
