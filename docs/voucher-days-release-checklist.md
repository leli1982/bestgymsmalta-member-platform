# Voucher day extension release checklist — TEST only until signed off

This feature is isolated from the payment/print workflow. No existing voucher row is to be updated by the migration. New integer columns have default zero, and no existing expiry date is to be recalculated.

## Preflight
- Verify TEST project reference vlvyqdjhzdcxatilbdiv; never run development fixtures on production.
- Verify the branch contains current main and that preview URLs target TEST.
- Capture all current voucher rows and usage counters; compare after migration after excluding only extension_days and bonus_days from each row. Do not copy LIVE member data into TEST.
- Confirm new columns do not exist before migration. Confirm the original constraints and function definitions match the reviewed baseline.
- Treat migration as a single reviewed atomic schema change in the normal migration pipeline, with a restore point and rollback plan. Do not bypass an explicit connector denial.

## Verification
- Run the existing independent timed bonus and timed voucher renewal SQL fixtures on TEST only, plus voucher-days-renewal.test.sql. All are transaction-rolled-back fixtures.
- Test day-only permanent voucher, mixed months and days, inclusive timed boundaries, ordinary voucher, Student Voucher reimbursement, rejected invalid values, one-session exclusion, and unchanged prices.
- Verify exact saved expiry and extension snapshot on both the application and membership records and current member; retry activation and confirm usage is not incremented twice.
- Existing quote JSON must be unchanged when both new day values are zero.
- Compare all existing voucher terms before and after the TEST migration; verify the new columns default to zero on old rows.
- Deploy to production only after the migration and activation checks pass. Preserve LIVE voucher settings and usage counters (allow normal concurrent customer usage, not migration changes). Confirm production build and test an authorised real transaction through staff after release.
