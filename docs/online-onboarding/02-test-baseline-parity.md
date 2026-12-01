# TEST baseline parity — 01/12/2026
LIVE application commit: 73efaf7553379c52dae50559bf9b64a6c485542a (Vercel READY, production domain checked).
TEST baseline source: 988fe2546865cd01611539a80dbc114a61ba7a53, test/production-baseline-20261126. Zero commits behind LIVE. Compared tree differs only in lib/supabaseAdminConfig.ts and vercel.json: dedicated TEST preview guard and temporarily disabled automatic deployment. Original TEST history remains an ancestor.
Existing TEST deployment was older (d336ea716e74897492ea36603fd415660803b213); the synchronized source has not yet been deployed. Do not treat it as a tested runtime.
Database comparison was read-only against LIVE jsuolemirhivqhjbjetv and TEST vlvyqdjhzdcxatilbdiv. No user/member data copied or modified.
Shared database functions: all observed shared-function definition differences were formatting-only after comparing normalized SQL or tokens; grants matched for compared functions. Shared views and policies matched. Column differences include ordinal order and extra TEST columns. One receipt voucher-percentage constraint has a different name but identical definition. Extra TEST indexes exist. Additional TEST tables/RPCs include HU20, urgent staff alerts, CSV editing and wallet development. Keep all existing fingerprint code branches, TEST data, functions and tables intact.
An active TEST-only trigger bgm_guard_case_safe_card_assignment_trigger on bgm_member_card_credentials affects card assignment. It was not present in LIVE. The separate HU20 test trigger must NOT be disabled. Proposed reversible TEST-only parity adjustment (manual reviewed SQL; do not apply on LIVE):
```sql
begin;
set local lock_timeout = '3s';
alter table public.bgm_member_card_credentials disable trigger bgm_guard_case_safe_card_assignment_trigger;
commit;
```
Restore that particular scanner experiment when explicitly returning to scanner development:
```sql
alter table public.bgm_member_card_credentials enable trigger bgm_guard_case_safe_card_assignment_trigger;
```
Both statements are drafts and not executed. Confirm exact TEST project in dashboard before applying.
Vercel branch-specific Supabase URL variables point to TEST; the service role key's TEST association could not be established from branch-scoped metadata without inspecting secrets. Confirm TEST-only credential binding and inert outbound integrations directly in Vercel before enabling deployment. Never copy production credentials. Verify preview responds using TEST fixtures, no real emails/push or financial actions. Then baseline smoke-test regular new enrollment, renewal, scanner/card assignment, vouchers, bar and End-of-Day; compare business settings/catalog and gym configuration as appropriate without importing customer records, biometrics or production secrets.
Online onboarding release gates: baseline parity and practical regressions first; separate online module, Super Admin feature toggle default OFF and gym-level pilot, no ordinary payment/receipt event; no change to physical reconciliation. No main merge or production rollout without explicit approval.
