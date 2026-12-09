# Financial Rules — Owner-Confirmed Examples

## 1. Core principle
The agreed BOWT income, customer fare, actual customer collection and vendor settlement are separate values. Never calculate the vendor balance from one generic "vendor rate" field.

Every booking records:
- BOWT agreed income / business share.
- Customer fare and actual customer amount collected.
- Who physically collects the customer payment (driver, admin/owner, vendor, or other).
- Amount payable to vendor/partner OR amount receivable from vendor/partner.
- Commission payable, if any.
- Payment mode, payment status and settlement status.
- Who is responsible for paying whom.

## 2. Owner-confirmed example A — BOWT outsources the trip; driver collects customer cash
- Customer fare: Rs 1,800.
- Vendor's agreed trip cost / amount payable: Rs 1,500.
- BOWT agreed income: Rs 300.
- Driver collects Rs 1,800 from the customer when the booking instruction says Driver collects.
- BOWT owes the vendor Rs 1,500 until Admin records the vendor payment.
- BOWT income is Rs 300 before other company expenses.

Expected booking accrual ledger:
- Customer receivable: Debit Rs 1,800.
- Vendor payable: Credit Rs 1,500.
- BOWT operating revenue: Credit Rs 300.

The driver-held cash and its later handover must be tracked separately. A customer collection does not by itself settle the vendor payable.

## 3. Owner-confirmed example B — vendor collects from customer and owes BOWT
- BOWT agreed income: Rs 1,500.
- Vendor collects/handles the customer payment directly.
- Driver must collect Rs 0 from the customer.
- Vendor owes BOWT Rs 1,500.
- The Rs 1,500 remains receivable/pending until Admin confirms that BOWT has actually received it.

Expected booking accrual ledger:
- Vendor receivable: Debit Rs 1,500.
- BOWT operating revenue: Credit Rs 1,500.

The driver app must clearly display: "DO NOT COLLECT FROM CUSTOMER — vendor collects."

## 4. Ledger separation
Maintain independent ledgers for:
1. Customer receivables and collections (cash and online).
2. Vendor/partner payable.
3. Vendor/partner receivable.
4. Driver cash held and cash handovers.
5. Driver expenses and reimbursements.
6. Marketplace/referral commissions.
7. Online payment initiated, received, failed and pending.

Do not net these silently. Do not infer final profit from customer fare minus a vendor amount alone. Record each collection, payment, handover, adjustment and reversal as an auditable transaction.

## 5. Pending and settlement workflow
- Vendor receivables remain pending until Admin confirms money received.
- Vendor payables remain pending until Admin confirms payment made.
- Online payments remain pending until actually received and verified by Admin.
- Vendor statement must show booking-wise amount, direction (BOWT owes vendor / vendor owes BOWT), payments, balance and status.
- Corrections use adjustment/reversal entries; do not silently overwrite or delete financial history.

## 6. Booking-entry custody rules
For every booking, record who physically collects the customer payment (driver, owner/admin, vendor, other, or nobody). This is a custody/reconciliation fact and must not change BOWT agreed income or settlement direction by itself.
