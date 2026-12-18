# Versioned R17 installer layout source integration (review only)

This is the actual R17 **synthetic-only** worker/UI code adapted to a versioned
layout, not a physical or production installer. This new gate-aware candidate
pins seven unchanged R2 entries, three changed entries (worker, vault, UI client)
and two identical copies of the shared admission module. Earlier ten-entry
review evidence remains on its original branch. The worker distinguishes immutable
code from the fixed protected machine identity/State root. The vault explicitly
requires that identity root; it no longer assumes the vault is beside its script.

One selector under the existing UI directory resolves two content-addressed
release directories: private worker files under the protected root, public UI
code under UI. Each half has the same manifest digest, and the worker verifies
both halves. The UI resolver has no private-root argument or credential access.
The stable dispatchers preserve the existing intended worker and UI entrypoint
names. Their execution is unconditionally locked; the changed worker also
has a hard lock. The installer staging helper can write only disposable marked
fixture directories. It does not modify the existing R2 Setup/worker/task,
Windows protocol registration, V11.1, TEST database or LIVE.

The new checks stage and parse the **actual pinned** candidate sources (rather
than dummy payloads), exercise both sides and the single selector, test
incomplete/tampered halves, inspect fixture ACLs, verify stable dispatchers and
dummy identity/state preservation. This is not actual ordinary-user token/ACL
acceptance, an installed migration, interruption proof for the new split store
or execution of the changed worker. Stable dispatcher/package trust must be
verified with signed installer identity; hashes alone are not signing.

## Integration boundary

Fresh install would retain the current protected root/State/UI ACL setup and
replace the flat code copy with split release staging, stable dispatchers and
publication of the complete initial selector, before provisioning or task/URI
activation. Migration from an existing flat install requires authoritative exact
inventory and journaled changes of the two stable entrypoints while the worker
is stopped and no kiosk is active; current R2 remains untouched. The previously
tested lifecycle journal must be connected to the split selector, with ACL
preservation and authentic installed readiness. Do not remove any runtime lock
or create a new installable EXE based solely on these source checks.

The previously blocked encrypted attendance transaction remains unverified.
This work does not retry or bypass it, alter attendance gates or authorize
biometric capture.

## Maintenance admission payload integration (review only)

Both payload halves now contain the same pinned ActivityAdmission.ps1. The direct staged client has an additional unconditional runtime lock, then would acquire a shared activity lease before its UI/pipe work and release it after cleanup. The worker retains its unconditional lock and has lease acquisition around startup verification and each connected operation, not idle listening. The fixture coordinator uses the identical admission implementation. Actual installed-root admission is also unconditionally locked. The original flat installation does not participate and cannot be inferred idle from this design. Future installer integration must initialize the protected gate before any launch, authenticate readiness without reopening admission, and establish recovery/legacy quiescence. No real runtime tested or authorized.
