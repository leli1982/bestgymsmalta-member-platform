# TEST installation checkpoint — 02/12/2026

Scope: TEST project vlvyqdjhzdcxatilbdiv only. Applied and independently inspected five additive migrations using Supabase's migration interface, using the exact SQL blobs from development commit 9a2ab122d9adf51dcb0980775400c4ddfb126840:
- online_onboarding_test_feature_control (00)
- online_onboarding_test_order_ledger (01, blob 10a4acf6583ae56a29bdacfed650afb9f2d0d9aa)
- online_onboarding_test_intake (02, blob 7fab3c1b4f0ff7a386d5dac918b003efb6ac9367)
- online_onboarding_test_preparation (03, blob c6431fc8cae91601f797499cc95123ef9fa6863f)
- online_onboarding_test_print_signature (04, blob a7c638b0f5975ed86e1ca6d88a11f0dc45ff8217)

All five migrations succeeded. All SQL write targets are prefixed bgm_online_; shared foreign keys and reads were reviewed. No ordinary application, payment, member, fingerprint or EOD data/schema changes were made. Eleven online tables and eleven online functions are installed. RLS is on for all eleven tables; anonymous/authenticated roles have no select/insert/update/delete on these tables and cannot execute the eleven functions. Settings are disabled, revision 0, gym allowlist empty. No activation RPC exists. No private preparation bucket exists yet (use Storage API or dashboard; never insert storage.objects/buckets manually).

Database smoke test executed successfully in a BEGIN / SET LOCAL ROLE service_role / DO assertions / ROLLBACK transaction. Fictional applicants and original order fixture; TEST staff/Super Admin actor IDs resolved internally, no IDs/credentials disclosed. Checks: numeric reference canonicalization, default-off refusal, staff settings rejection, Super Admin enable and revision increment, stale settings rejection, intake insertion and canonical reference, wrong-gym reservation rejection, required original-paid attestation, first reservation and idempotent retry, another gym cannot reserve exhausted single entitlement, immutable order prevents quantity expansion, separate Couples entitlement for two applicants, disable refusal. Independent result after rollback: enabled false, revision 0, applications 0, orders 0, entitlements 0. This is sequential functional verification, not simultaneous transaction stress testing.

SQL date checks: 31 Jan 2026 + 1 month = 3 Mar 2026; 29 Feb 2024 + 1 year = 1 Mar 2025, deliberately matching the existing JavaScript BGM duration rollover. Preparation and printing installed but not yet exercised end-to-end because private photo storage not provisioned. Final bridge (05) and EOD integration (06) NOT applied. Shared identity/card concurrency remains an engineering release blocker; do not enable deferred scanner trigger or change ordinary production workflows. Preview remains disabled; no deployment. Existing Phase 2 CI push trigger extended on this isolated branch only to run exact same tests/build/browser fixtures, no production deployment or secrets. CI completion is not yet verified.

Supabase current explicit-grant behavior was checked against https://supabase.com/changelog/45329-breaking-change-tables-not-exposed-to-data-and-graphql-api-automatically and https://supabase.com/docs/guides/api/securing-your-api. Keep grants and RLS explicit.

## First complete feature CI run
Run 46900746303, job 143529300170: 1,035/1,035 unit tests passed; type check failed on seven diagnostics in three new online files (nullable report closure, Set spread at legacy ES5 target, Uint8Array spread). All seven diagnostics addressed in source without altering existing tsconfig or legacy components. Build and browser steps were skipped on that run. Re-run triggered by the correction commit; result pending. No deployment.
