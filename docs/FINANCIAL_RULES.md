# Financial Rules — Owner Confirmation Required

This document intentionally records financial questions that must be confirmed before ledger formulas are implemented.

## Separate ledger buckets
1. Customer collection: what the customer owes and what was actually collected.
2. Vendor settlement: what is payable to or receivable from the vendor.
3. Driver cash/expense: cash held by the driver and approved trip expenses.
4. Marketplace/partner commission: commission income or commission payable.
5. Online payment: initiated versus actually received and reconciled.

## Example supplied by the owner
- Route: Ahmedabad to Vadodara.
- Vendor booking rate mentioned: Rs 1,500.
- Customer cash collection mentioned: Rs 1,800.
- Owner described a Rs 300 balance to be paid to the vendor.
- In a different case, if the customer is not required to pay anything at pickup/drop, the owner said Rs 1,500 should be receivable from the vendor.

These two cases imply different settlement directions. The exact party holding the Rs 1,800 and the meaning of the Rs 1,500 vendor rate must be confirmed before calculating payable/receivable automatically.

## Required decision
For a booking with vendor rate Rs 1,500 and customer cash collection Rs 1,800:
- Who physically receives the Rs 1,800 cash: driver, owner/admin, vendor, or another party?
- Is Rs 1,500 the amount the owner must pay the vendor, or the amount the vendor must pay the owner?
- When the owner says the remaining Rs 300 is payable to the vendor, is that an extra vendor commission/expense, or is the stated Rs 1,500 a different amount from the vendor's final entitlement?

## No silent assumptions
Until the owner confirms these rules, store raw amounts and collection holder separately, but do not auto-post a final profit or vendor balance. Use explicit settlement entries and an audit trail.
