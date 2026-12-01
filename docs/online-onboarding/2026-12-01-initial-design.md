# Online membership onboarding — initial technical design
Date: 01/12/2026. Base: 73efaf7553379c52dae50559bf9b64a6c485542a.

This branch is TEST-only. Git preview deployment disabled until branch-scoped TEST configuration and permissions are verified. No migrations applied, no checkout changes, no production deployment.

## Scope
Reuse current new-member enrollment rules, declarations, staff photo/card review, printing and signature activation. New public /online-enrollment route, dedicated online queue; never modify WooCommerce or Trust Payments. Public submission is unverified, does not create access, trusted entitlement or a receipt. Couples is one entitlement with two participants. Multiple memberships per order supported. Existing renewals excluded.

## Proposed data boundary
Separate canonical order, verified line/item entitlement, application association, and audit history. Canonical unique reference (confirm WooCommerce reference format before normalization). Verified quantities expand into individual stable slots; each slot identifies verified type, duration, access scope, paid value in integer cents and participant count. Do not infer price from current gym catalog or customer input. Store actual verification actor/time and evidence reference; avoid unnecessary copies of confirmation emails. Public submissions cannot read the ledger or other applicants, reserve trusted slots, or mark payment verified.
Staff verification records the purchased items and quantities from trusted order evidence. Lock canonical order when inserting/updating verified slots, prohibit changes that invalidate reserved or redeemed entitlements; conflicting evidence escalates to Super Admin. Reserve matching slot atomically under row lock and unique application association. Activation must consume slot and activate existing membership records in the same transaction. Retries return established result, not a second transaction. Cancellation before activation requires authorized audited release; redeemed slots never become available automatically. Super Admin oversight across gyms, no transfer or refund function without approval.
Application status: submitted (unverified) -> verified/reserved -> printed -> activated, or rejected/cancelled. Reprint idempotent. Exact integration with existing paid_pending_signature state and receipt constraints requires DB schema/RPC review; no bypass of cash/card/other path. Gym permission enforced server-side and in transactional RPCs, including mutation and print; staff can view limited cross-gym redemption history for matching order without unnecessary member data.

## Code findings and implementation sequence
1. Existing public submit route requires tablet photo and writes applicationSource tablet; create separate online submit route using shared validators and server-resolved gym, no customer photo required. Rate limiting, generic confirmation and duplicate detection, no public order enumeration.
2. Existing queue lists submitted/awaiting_payment/paid_pending_signature; isolate online source so normal queue and popups stay unchanged.
3. Existing payment route uses bgm_record_membership_payment / bgm_confirm_paid_membership_print / bgm_activate_paid_membership and enforces card checks. Introduce explicit prepaid verification/print/activate path with same card, declaration, identity and signature invariants. Standard payment endpoint must reject online source. Validate new-member only and activation-date expiry calculation.
4. Existing EOD route reads bgm_end_of_day_paid_applications and calculates physical totals from payment rows. Keep prepaid online records outside physical aggregates and reimbursement logic; snapshot completed redemptions in shift close atomically, uniquely by redemption ID, based on activation timestamp; preserve closed-report history and printing.
5. Verify TEST schema and permissions; draft migration for manual authorized review and application. Use RLS and deny public direct access, least-privilege RPC grants. No production changes.
6. Unit/contract, typecheck/build, browser and TEST concurrency tests. Test all normal cash/card/other, early renewal, voucher, tablet, print/receipt and EOD regression paths.
7. Only after practical approval: production preflight, approved migration, verified schema, matching code deploy, then website administrator adds email CTA.

## Open business decisions
Proposed independent gym selection for each separately purchased entitlement; Couples share one gym. Confirm whether staff verify original confirmation email alone or also check WooCommerce paid/refunded status manually through existing authorized admin workflow (no API). Agree cancellation/reservation release and disputed/refunded order process, and price allocation for order-level discounts. Confirm which online products/access scopes are supported. These decisions must be settled before release.

## Acceptance checks
Single/student/couples/minor; mixed orders and repeated identical quantities; concurrent redemptions across gyms; forged/invalid reference, mismatched type/duration, incorrect gym, duplicate submit; print interrupted/retry; signed activation later or after midnight; EOD exactly once and zero physical contribution; staff and super-admin authorization; no direct public ledger access; existing ordinary payment and voucher behavior unchanged.
