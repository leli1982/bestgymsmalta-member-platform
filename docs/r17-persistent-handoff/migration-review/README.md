# Flat R2 installation to split-layout migration review

The previous source layout was flat. The exact R2 original files are now pinned
in a migration coordinator: unknown (including locally patched) inventory must
be inspected, not silently overwritten. New release code and both stable
resolver files are staged separately. Old entrypoints are backed up and a
durable journal is published before either entrypoint is atomically replaced.
Both new entrypoints remain locked; the old source is never executed in this
test. Recovery validates both backups and every original code hash before the
first rollback write; an uncertain or unknown state retains the journal.

This test uses copies of actual R2 source in disposable roots, with dummy
registration / vault / State sentinel files and existing root/interactive UI
ACL format. It injects interruption before switching, after the first entry,
and after both entries are replaced; rejects stale/unknown inventory and
corrupted backups, verifies restoration and ACL preservation. It neither
starts a worker nor changes any real installed task, URI, database, or reader.

For actual migration, require exact sanitized inventory of the installed
patched source, separate publisher trust, an authenticated stopped-terminal
scope, verified task ownership/quiescence and temporary prevention of UI
launches. Integrate the prior Local Service lifecycle recovery and require
actual fresh authenticated readiness before committing. A successful file
switch is NOT runtime success, so no successful migration commit is possible
here. Existing R17 R1/R2 and V11.1 are unchanged. Staged data and backups
remain inert after fixture rollback; do not silently retry. No fingerprint
capture or secure attendance transaction is authorized by these checks.

Windows ReplaceFile can materialize inherited ACEs as explicit duplicates.
The journal now records the original owner/group and inherited-rule digest
for each entrypoint. Recovery validates both ACLs before writing, rejects
unknown explicit permissions, and removes only exact inherited duplicate
rules. It verifies owner/group, inherited rules and absence of explicit
duplicates, rather than comparing the cosmetic SDDL auto-inherited flag.

The actual Windows R2 executable embeds CRLF script bytes (with original BOM
where present), whereas most repository scripts use LF. Two complete exact
baseline profiles are pinned, source and installer. The latter was extracted
from the R2 executable SHA-256
b5f28015fa896269ff51668dcddc96f3ddd61380548a0eebb0518d83ae51b01d.
The chosen complete profile is journaled for exact rollback; a mixture or
local patch is not automatically trusted. A fixture reconstructs the embedded
bytes and checks every hash before migration. No normalization is done on any
installed inventory.

A third baseline profile now references the exact two CP diagnostic scripts
provided by the user after the read-only hash inventory. Both hashes match
the inventory, and a source diff against the embedded R2 bytes confirms only
bounded trace logging, request-failure status and worker stage labels /
exception type were added; no altered request, authorization or attendance
behavior. The other eight files match the verified R2 embedded payload.
The exact two diagnostic files are stored as code-only test fixture bytes
(base64 to preserve mixed line endings and BOM). They are never dot-sourced
or included in the new runtime release. Complete profile matching and
byte-for-byte restoration are required; a mixture of one diagnostic and one
original script is refused. This is a migration inventory/source acceptance,
not authorization to activate the installed versioned runtime.
