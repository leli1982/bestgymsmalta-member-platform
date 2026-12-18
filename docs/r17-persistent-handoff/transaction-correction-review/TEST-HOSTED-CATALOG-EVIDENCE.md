# Hosted TEST catalog comparison — 18 December 2026

Emanuel confirmed that his authorized developer personally verified the follow-up report for the exact projected candidate blob b02c6f17ab8b034ed1a835c060f5b3efb49e86cd. The reported local PostgreSQL 16.16 results cover the three corrections and the targeted 19-test regression set. The author recorded limitations; no claim of operational acceptance is made. The follow-up report was supplied in chat; its separate result bundle has not been supplied or rerun.

## Actual TEST catalog observations (read-only)

- Hosted PostgreSQL version: **17.6** (different from the independently reviewed local 16.16 replica).
- The review schema already exists. It has 17 functions, none security-definer, and 6 tables with RLS enabled. This establishes older-shaped schema presence, **not** exact source equality or an accepted deployed transaction.
- The corrected recovery function and the two new recognition metadata columns are absent. Therefore the reviewed fresh-schema candidate cannot simply be treated as an already deployed correction.
- For each of anon, authenticated and service_role, the catalog reports no review-schema USAGE, zero executable functions, and zero accessible tables for the checked select/insert/update/delete operations. This is a privilege catalog observation only, not an API/JWT or functional transaction proof.
- The TEST fixture allowlist exists; its one-column primary-key and restricted-access shape was recorded in the previous review note.

The exact pinned application route app/api/staff-hu20/r17-test/route.ts (blob 7b4211fb1fac94d1fafa07c8122968264220cf19) explicitly remains synthetic TEST only, with physical capture and production release disabled. It is not the receiving API for the corrected owner-only review transaction. Do not solve that integration gap by broadly granting application roles access or repurposing the synthetic route as a physical path.

## Consequences for the next implementation

Preserve the existing TEST schema and its denied access boundary; identify the exact installed source and use an independently reviewed, reversible versioned upgrade design instead of blindly applying a fresh-schema SQL source. A production-ready receiver, vault/authentication boundary and non-fixture design require explicit review; the current local fixture pass is not approval of those components. The version difference must be accounted for in targeted authorized verification of any actual upgrade. Do not rerun accepted Windows tests or the previously blocked proof.

No schema writes, transaction invocation, employee-table reads, fingerprint data access, gate changes, runtime deployments or LIVE modifications were performed. Operational acceptance remains separate and unresolved; the stopped/locked release boundary is preserved.