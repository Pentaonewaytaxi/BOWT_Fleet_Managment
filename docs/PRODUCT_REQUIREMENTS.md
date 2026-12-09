# Product Requirements — BOWT Fleet Management

## 1. Product objective
Build an end-to-end taxi/fleet operations system for the business owner. The owner enters bookings received through WhatsApp, dispatches work to drivers, tracks trips and expenses, and reconciles money owed or received from customers, vendors, drivers and marketplace partners.

## 2. Applications

### 2.1 Admin Panel (web)
- Dashboard with today's bookings, assigned/unassigned trips, active rides, completed rides, expense totals and pending receivables/payables.
- Booking entry/editing with an automatically generated booking reference.
- Customer name/mobile, pickup address, pickup date/time, pickup city, drop city/address, service type and notes.
- Booking source: direct/customer, vendor, marketplace, friend/partner or other.
- Vendor and driver master records; create a vendor from the booking form using name and mobile.
- Driver and vehicle assignment/reassignment with notification.
- Owner's agreed income, customer fare, actual customer collection, collection mode, who collected it, vendor payable/receivable and settlement status.
- Driver, vehicle and trip information.
- Expense review with amount, category, entry time, notes and attached photo.
- Payment and settlement history with audit trail.
- Search/filter by booking ID, date, customer, vendor, driver, route, service type and status.
- Vendor-wise pending statement, Excel export and shareable statement.
- Marketplace booking source and commission tracking.
- Reports for income, costs, expenses, commissions, cash and online collections.

### 2.2 Driver application
- Secure sign-in and profile.
- Notification when a booking is assigned or changed.
- Booking details: customer name/mobile as permitted, pickup location, reporting time, drop location/city, service type, trip instructions and payment collection instruction.
- Accept/acknowledge assignment.
- Trip statuses: assigned, accepted, arrived at pickup, ride started, ride completed.
- Expense entry before, during and after the ride. Each entry includes category, amount, timestamp, note and optional photo.
- Expense entries during an active ride save immediately and link to the trip.
- After drop, submit final expenses and complete the ride.
- Driver must see whether to collect cash from the customer or collect nothing because the vendor/other party will pay.
- Online payment details when applicable; payment remains pending until verified/received by admin.
- Driver cannot mark a ride complete without required trip fields and expense submission or explicit zero-expense confirmation.

## 3. Single-form booking entry requirements
The owner enters each booking from one Dashboard form and submits once. The booking reference is generated automatically by the database. The form includes:
- Booking service type: Local Pickup Drop, Local Rental, One Way Drop, Return Trip.
- Booking ownership: Own or Vendor. Own automatically records vendor as Own; Vendor requires vendor name and mobile.
- Vehicle source: Own or Market/Supplier. Own vehicle selection is shown only for Own; market vehicle details and supplier payable are captured for Market.
- Pickup date/time defaults to today and current local time. Past date/time is blocked by default, with an explicit backdated-entry override.
- Optional pickup address and Google Maps URL, customer name and mobile.
- Service-specific drop address, rental hours/KM, or ordered visit stops.
- Payment mode Cash or Online. Cash captures customer cash to collect, commission payable and booking cost. Online captures amount receivable from the vendor where applicable.
- For supplier/market vehicles, capture supplier payable and estimated business income.
- Optional driver assignment and booking notes.
- The booking, linked customer/vendor and visit stops are saved atomically by one database RPC call.

## 4. Booking service types
The booking form must support these four distinct service types and show relevant fields for the selected type.

### 3.1 Local Pickup Drop
- Pickup point and drop point within the same city.
- Pickup date/time, pickup address and drop address.
- Optional route notes and waiting/extra-stop details.

### 3.2 Local Rental
- City of service and pickup/reporting address.
- Booking date and reporting time.
- Rental duration / package hours and included kilometre limit.
- Actual start/end time and actual kilometres, where recorded.
- Extra hours, extra kilometres, additional stops and notes where applicable.

### 3.3 One Way Drop
- Pickup city/address and destination city/address.
- Pickup date/time.
- Route/distance notes and trip instructions.

### 3.4 Return Trip
- Starting city/address and scheduled pickup date/time.
- One or more intermediate stops, each with city/location and sequence.
- Final drop city/address.
- Return journey details and planned/actual trip dates as applicable.
- Support a return to the original city or a final drop in another city; do not force the final destination to equal the starting city.

All service types must share common customer, source, vendor/partner, vehicle, driver, payment and expense information. The chosen service type determines the additional trip-detail fields.

## 5. Booking and dispatch workflow
1. Admin receives booking details, often through WhatsApp.
2. Admin enters customer, booking source, service type, trip details, time and financial terms.
3. Admin selects or creates the vendor/partner and records the agreed commercial arrangement.
4. Admin records who is expected to collect customer payment and whether the driver must collect anything.
5. Admin assigns a driver and vehicle.
6. Driver receives a notification and reviews the assignment and payment instruction.
7. Driver records trip progress and expenses, including photo evidence where relevant.
8. Driver completes the trip after drop and submits final trip data.
9. Admin reviews trip, expenses, collection and settlement details.
10. Financial entries flow into the appropriate ledgers; pending items remain open until an authorized user records receipt/payment.

## 6. Financial and ledger requirements
Keep separate values for:
- Owner's agreed income / business share.
- Customer fare and amount actually collected from customer.
- Collection mode (cash/online), collection holder and cash handover.
- Amount payable to vendor/partner.
- Amount receivable from vendor/partner.
- Driver expenses and reimbursable expenses.
- Marketplace/referral commission.
- Online payment initiated, received, failed or pending.

The same customer fare may be settled in different ways. For example:
- Customer fare is Rs 1,800; vendor payable is Rs 1,500; BOWT agreed income is Rs 300. If the driver is the collector, the driver is instructed to collect Rs 1,800.
- BOWT agreed income is Rs 1,500; vendor collects directly from the customer and owes BOWT Rs 1,500, pending until received. The driver must collect Rs 0.

Do not treat the above as one universal formula. Each booking must store settlement direction and who collected the customer payment. Do not assume customer fare minus vendor rate is always profit. See `FINANCIAL_RULES.md`.

## 7. Marketplace and booking ownership
A booking may be:
- Generated directly by the business.
- Received from a vendor and assigned to a driver.
- Generated by the business and outsourced to another vendor/partner.
- Received from a marketplace and passed to a friend/partner for commission.
- Received from a friend/partner and fulfilled by the business.

Each booking records source, booking owner, fulfillment party, who owes whom, commission basis and settlement state. This must not be mixed into a single generic vendor balance.

## 8. Driver expenses and attendance
- Drivers can add expenses before, during or after a trip.
- Each expense stores amount, category, note, exact creation time and optional photo.
- Driver must submit expenses after drop or explicitly confirm zero expenses.
- Admin reviews expenses and sees evidence and timestamps.
- Record driver attendance linked to completed work, while allowing multiple bookings per driver on the same day without counting the same attendance day multiple times.

## 9. Vendor statement and Excel
- Vendor ledger shows each booking separately with booking reference, date, route, customer, service type, amount direction (we owe vendor / vendor owes us), amount settled, balance and status.
- Admin can filter all pending entries for a vendor and export full details to Excel.
- Admin can share the statement with the vendor.
- A statement export includes generated-at timestamp and must not silently omit filtered rows.

## 10. Audit, permissions and safety
- Admin-only actions: create/edit master data, assign/reassign drivers, approve expenses, verify online receipts, mark vendor settlement received/paid, export statements.
- Driver access is limited to their own assigned bookings and trip-related records.
- Important changes record actor, timestamp, old value and new value where practical.
- Do not delete financial transactions to correct them; use reversal/adjustment entries.
- Enforce access control in Supabase Row Level Security and application server logic.
- Never put Supabase service-role secrets in the browser or repository.

## 11. Explicitly out of scope until separately approved
- Changing the existing public taxi website or its database.
- Live GPS tracking or Google Maps API integration.
- Automatic payment gateway collection.
- Automatic WhatsApp messaging via an official provider.
