# Financial Rules — Owner-Confirmed Examples

## 1. Core principle
The agreed business income for a booking, the amount collected from the customer, and the amount payable to or receivable from a vendor are separate values. Never calculate the vendor balance from a single generic "vendor rate" field.

Every booking must record:
- Owner's agreed income / business share.
- Customer fare and amount actually collected from the customer.
- Who physically collected the customer payment (driver, admin/owner, vendor, or other).
- Amount payable to vendor/partner.
- Amount receivable from vendor/partner.
- Payment mode (cash/online) and actual payment status.
- Who is responsible for paying whom, and settlement status.

## 2. Owner-confirmed example A — customer pays cash; part is due to vendor
- Booking source: vendor.
- Service/vehicle: Sedan.
- Owner's agreed income: Rs 1,500.
- Customer cash collection: Rs 1,800.
- Vendor amount payable: Rs 300.
- Owner's income retained: Rs 1,500.

The system must show Rs 300 as payable to the vendor, not as an additional owner income. It must keep the customer collection and vendor payment as separate ledger entries. The person who physically holds the Rs 1,800 must be recorded explicitly so cash handover/reconciliation can be tracked.

## 3. Owner-confirmed example B — vendor collects from customer
- Booking source: vendor.
- Service/vehicle: Sedan.
- Owner's agreed income: Rs 1,500.
- Customer pays the driver: Rs 0.
- Vendor collects/handles the customer payment.
- Vendor owes the owner Rs 1,500.
- The Rs 1,500 remains receivable/pending until the owner/admin actually receives and records it.

The driver must not ask the customer for payment in this arrangement. The booking must clearly show "Customer payment: not to be collected by driver" and "Payer to owner: vendor".

## 4. Ledger separation
Maintain independent ledgers for:
1. Customer collections (cash and online).
2. Vendor/partner payable.
3. Vendor/partner receivable.
4. Driver cash held and cash handovers.
5. Driver expenses and reimbursements.
6. Marketplace/referral commissions.
7. Online payment initiated, received, failed and pending.

Do not net these silently. Do not infer final profit from customer fare minus vendor amount. Record each collection, payment, handover, adjustment and reversal as an auditable transaction.

## 5. Pending and settlement workflow
- Vendor receivables remain Pending until admin confirms money received.
- Vendor payables remain Pending until admin confirms payment made.
- Online payments remain Pending until actually received and verified by admin.
- Vendor statement must show booking-wise amount, direction (we owe vendor / vendor owes us), payments, balance and status.
- Admin can export the full pending vendor statement to Excel and share it.
- Corrections use adjustment/reversal entries; do not silently overwrite or delete financial history.

## 6. Still record separately during booking entry
For every cash booking, record who physically collected the cash (driver, owner/admin, vendor, or other). This is a custody/reconciliation fact and must not change the agreed income or settlement direction by itself.
