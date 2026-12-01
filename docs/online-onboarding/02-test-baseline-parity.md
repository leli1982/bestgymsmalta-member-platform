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

## Follow-up verification — 01/12/2026
- TEST-only migration `test_baseline_pause_deferred_scanner_trigger` successfully applied through the authorized migration tool. Read-back confirmed scanner trigger D (disabled), HU20 test kiosk trigger O (enabled). No production writes, no customer or fingerprint records changed.
- Vercel Preview environment metadata: branch-specific private/public Supabase URLs both point to TEST; inherited Preview service-role key explicitly labelled TEST; branch-specific mail/Resend placeholders; Wallet disabled. No secret values exported. Deployment protection retained.
- New protected baseline deployment: dpl_7Dg95DnTR63o53Z7RT91eoumJfbS, https://bestgymsmalta-member-platform-5x8yz2ae6-leliapap-2558s-projects.vercel.app , READY at commit 988fe2546865cd01611539a80dbc114a61ba7a53. Production custom domain independently rechecked: unchanged at dpl_CXvDx9VrUsoxiBHFVwVz3GudxA4z / 73efaf7553379c52dae50559bf9b64a6c485542a.
- Published business configuration: all 42 price entries and five published declaration hashes match. All shared gym enrollment settings match; TEST has one extra inactive Naxxar fixture, retained intentionally.
- Runtime read-only verification of public enrollment config: Sliema returns TEST network catalog a664b370-fbf1-4157-8699-55cee4cb13b4 (distinct from LIVE 90641bf5-f97e-4160-8d65-29e1526f0288); Neptunes returns same TEST network catalog and TEST single-gym catalog d6b5cdb1-97cb-4413-829a-5bd3bae432d3. Inactive Naxxar rejected as expected. Thus runtime database isolation is confirmed, not merely inferred from environment metadata.
- Outstanding: authenticated end-to-end staff regression testing against fictional TEST customers (new, renewal, scanner, vouchers, bar, EOD), then online module testing. Extra deferred-development objects intentionally preserved, so this is a functionally aligned baseline, not a byte-for-byte database copy. Do not claim complete practical regression success yet. Preview auto-deploy remains disabled; baseline preview built manually. Online feature branch stays disabled pending its own isolation checks.
