# R17 maintenance code-store review (fixture only)

The future installer must preserve an existing terminal registration when a
software update fails. A prior installation's config, credential vault, and
State must not be overwritten as part of replacing application code.

This candidate stages only the ten explicitly allowed code files in a
content-addressed directory, validates the manifest and every file, and then
publishes a single atomic selector. The previous verified code release is
retained for rollback. Unexpected source files, paths, links, digests,
selector changes, and concurrent writers fail closed. Selecting a release
does not start any process. The test scripts use disposable dummy files only.

## Scope and gaps

- Fixture paths must be immediate children of the Windows temporary directory,
  named as specified in the source, with an explicit marker. Runtime is locked.
- The package digest here is a fixture integrity check, not a publisher
  signature. Future integration requires independent trusted package identity,
  protected ACLs, service quiescence/readiness, crash/power loss testing,
  and migration from the existing flat layout. No current R17 or V11.1
  installation is altered.
- This is not a new installer or physical reader/recognition authorization.
- No production release, fingerprint capture, attendance mutation, or network
  call is part of these tests.
