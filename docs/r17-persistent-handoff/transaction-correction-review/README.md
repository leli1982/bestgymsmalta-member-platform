# R17 independent-review corrections — source-only, release locked

This isolated review branch follows the 18 December external developer review, which Emanuel confirms the developer personally checked with AI assistance. The supplied report is preliminary: in its local PostgreSQL replica the original candidate reported 55 PASS / 3 FAIL / 3 informational results and the receipt-corrected version 57 PASS / 1 FAIL / 3 informational results. Neither the report nor this branch approves actual biometric/attendance operation. The earlier unresolved acceptance proof is not retried. No migration, deployment, runtime enablement, template access, physical capture, or attendance event is part of this change.

## Exact source

- Base evidence commit: ff58fec786c7aa18a83c086ba0760b5a8aeef46d
- Original SQL blob: 1db24137b02538f12ae0a8889a6d2643f7fef875
- Previously reviewed receipt-diff blob: 45a129c4071bbd86c928f59f8bc075f74f01bd83
- The independently reviewed projected candidate matched SHA-256 02606f55a70f654b8fa772325dda0397e29abb659b5d3bc698fcad6c6c490206.
- New complete cumulative **review-only** diff: transaction-correction.review.diff (commit dd43fea63e5ee032e338108e6786a8cdc752df2d; blob e2fb82f87b2b619401ed0cc801873a6c6796f74b).
- Projected candidate SHA-256: 42c70a8be0e6dec82014deaab4efcc884f6c1de07cd798a9c8427411836b0d33 (Git blob b02c6f17ab8b034ed1a835c060f5b3efb49e86cd).
- This is a cumulative diff from the original SQL, **not** a migration or a patch to an installed DB. Do not combine it with the older receipt diff a second time.

## Review changes

1. Incorporate the previously reviewed completion-correlation delta.
2. Propose authoritative, millisecond-aligned start and expiry metadata from the same server clock, limited by the current launch and 60-second window. Persist the issued time alongside the expiry and return the associated terminal and launch identifiers. Fail closed if timing becomes invalid; no local-clock assumption or widened time window.
3. Propose a read-only completion-recovery contract under the existing owner-only, current terminal/launch/epoch authorization boundary and stopped gate. Preserve the committed session reference alongside the event reference so the recovery response can represent the same original completion metadata. No new attendance write, payload retrieval, grant, or executable API integration. Unknown, incomplete, expired or unauthorized operations remain unresolved; there is no automatic resend. Recovery beyond the existing authorized launch window is intentionally not permitted by this routine and remains a manual authorized reconciliation issue.
4. Resolved the reported unknown about the fixture allowlist's presence through a **read-only TEST catalog inspection**, not an employee-data query. The relation already exists, with one non-null UUID employee_id column, a primary key on that column, RLS enabled, zero policies, no SELECT/INSERT/UPDATE/DELETE access for anon or authenticated, and SELECT-only among those operations for service_role. No change was made to the table. The checked-in migration dependency is still missing, so record the actual schema contract for a fresh isolated review environment; do not blindly recreate or apply a fixture table in TEST or LIVE. The earlier replica inferred the shape rather than reading the actual catalog.

## Verification performed in this workspace

Source/metadata-only checks:
- Verified the archive hashes and exact original/diff Git blobs against the pinned GitHub commit.
- Confirmed the old receipt diff reproduces the supplied reviewed candidate byte-for-byte.
- The new cumulative review diff applies cleanly to the exact original bytes; verified the projected hash and committed patch blob.
- Checked that the existing protected authorization/gate helper section and final application-role deny block are unchanged; there is no additional attendance-write call, credential-payload access, privilege grant or security-definer routine in the proposed recovery code.
- Confirmed the fixture dependency exists using TEST catalog metadata only, as described above.

These are checks of source integrity and reviewed scope, **not execution of the encrypted transaction**. No prior successful Windows or database tests were rerun, no reviewer test script was executed, and no DB statement altered state. The original source candidate and prior verified branch remain unchanged.

## Requested targeted independent follow-up

The authorized human developer should inspect the exact new review delta and independently establish evidence for the changed areas only, under the constraints of the previous focused reviewer handover. The conclusions must cover:
- The authoritative timing/identity contract, including an earlier launch deadline, precise timestamp boundaries and invalid clock timing.
- The cumulative completion receipt shape and read-only recovery of an already committed result, including no extra attendance effect, wrong terminal/launch/epoch, closed gate, unknown/incomplete/expired operation, and no sensitive-data disclosure.
- The persistence of the original committed receipt fields and successful representation by the existing receipt validator; no automatic retry and no unsafe interpretation of unresolved completions.
- The now-confirmed TEST fixture schema dependency and any source/reproducibility correction required.

Mark scope limitations explicitly, including the actual receiving API, server vault checks, credential handling, deployed Supabase configuration and production-design review. Local replica results cannot attest those aspects. This source-only proposal does not activate the physical reader, modify application role grants, or satisfy the operational acceptance gate. The runtime entry remains locked, operational TEST remains stopped, actual installed acceptance and LIVE approval remain separate.
